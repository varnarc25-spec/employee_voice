import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import express, { type NextFunction, type Request, type Response } from "express";
import { OAuth2Client } from "google-auth-library";
import { MOBILE_AUTH0_REDIRECT, auth0Configured, beginAuth0, completeAuth0, exchangeAuth0Code } from "./auth0.js";
import { attachCommunityRoutes } from "./community.js";
import { assertPollEligibility, attachPollPlatform } from "./poll-platform.js";
import { attachSignupReferral, createInvite, listMyReferrals } from "./referrals.js";
import { createTaxRule, listAdminReferrals, listTaxRules, publishTaxRule, updateTaxRule } from "./tax_rules.js";
import { attachNewsRoutes, safePublicUrl } from "./news.js";
import { attachTaxServices } from "./tax-services.js";
import { aggregateQuestion, applyLanguage, insertConfiguredPoll, POLL_FORMATS, validateAnswers, type PollAnswer, type PollConfig } from "./poll-engine.js";
import { config } from "./config.js";
import { exec, one, query } from "./db.js";
import { appendMailbox, recentMailbox } from "./mailbox.js";
import {
  ApiError,
  adminRoles,
  camelEnum,
  categories,
  ensurePublishable,
  experienceBands,
  industries,
  legal,
  normalizeEmail,
  normalizeIndiaPhone,
  parseEnum,
  pollResultsVisible,
  randomToken,
  readAccessToken,
  readMagic,
  reportReasons,
  sha256,
  signAccessToken,
  signMagic,
  SUPER_ADMIN_EMAIL,
  hashPassword,
  isSuperAdminEmail,
  verifyPassword,
} from "./security.js";

interface AuthContext { userId: string; sessionId: string }
type AuthedRequest = Request & { auth?: AuthContext };

const phoneCodes = new Map<string, { hash: string; expiresAt: number; attempts: number }>();
const hits = new Map<string, { count: number; resetAt: number }>();

function problem(error: ApiError, res: Response): void {
  res.status(error.status).json({ status: error.status, title: error.title, detail: error.message, code: error.code });
}

function limit(key: string, max: number): void {
  const now = Date.now();
  const current = hits.get(key);
  if (!current || current.resetAt < now) {
    hits.set(key, { count: 1, resetAt: now + 60 * 60 * 1000 });
    return;
  }
  current.count += 1;
  if (current.count > max) throw new ApiError(429, "Too many requests", "Wait before trying again.", "rate_limited");
}

async function issueSession(userId: string, client: string): Promise<Record<string, string>> {
  const refresh = randomToken();
  const sessionId = crypto.randomUUID();
  const access = signAccessToken(userId, sessionId);
  await query(
    `INSERT INTO refresh_sessions (id, user_id, token_hash, client_label, created_at, expires_at)
     VALUES ($1, $2, $3, $4, now(), now() + interval '30 days')`,
    [sessionId, userId, sha256(refresh), client.slice(0, 40)],
  );
  return { accessToken: access.token, refreshToken: refresh, accessTokenExpiresAt: access.expiresAt.toISOString(), sessionId };
}

function publicDisplayName(name: string | null | undefined): string {
  const trimmed = (name ?? "").trim().slice(0, 40);
  if (trimmed.length < 2) return "Member";
  try {
    ensurePublishable(trimmed);
    return trimmed;
  } catch {
    return "Member";
  }
}

async function createMember(input: { email?: string | null; phone?: string | null; google?: string | null; linkedin?: string | null; name?: string | null }, source: string): Promise<string> {
  const id = crypto.randomUUID();
  const nowName = publicDisplayName(input.name);
  await query(
    `INSERT INTO users (id, email, phone_e164, google_subject, linkedin_subject, status, created_at, updated_at)
     VALUES ($1, $2, $3, $4, $5, 'Active', now(), now())`,
    [id, input.email ?? null, input.phone ?? null, input.google ?? null, input.linkedin ?? null],
  );
  await query(
    `INSERT INTO employee_profiles (id, user_id, display_name, experience_band, industry, created_at, updated_at)
     VALUES ($1, $2, $3, 'Unspecified', 'Unspecified', now(), now())`,
    [crypto.randomUUID(), id, nowName],
  );
  await query(`INSERT INTO notification_preferences (user_id, updated_at) VALUES ($1, now())`, [id]);
  for (const purpose of ["CommunityParticipation", "PrivacyNotice"]) {
    await query(
      `INSERT INTO consent_records (id, user_id, purpose, text_version, text_snapshot, text_hash, granted_at, source)
       VALUES ($1, $2, $3, $4, $5, $6, now(), $7)`,
      [crypto.randomUUID(), id, purpose, legal.version, legal.signupCheckbox, sha256(legal.signupCheckbox), source],
    );
  }
  return id;
}

async function grantSuperAdmin(userId: string): Promise<void> {
  for (const role of ["VerificationReviewer", "Moderator", "Administrator"]) {
    await query(
      "INSERT INTO admin_roles (id, user_id, role, granted_at) VALUES ($1, $2, $3, now()) ON CONFLICT DO NOTHING",
      [crypto.randomUUID(), userId, role],
    );
  }
}

async function bootstrapSuperAdmin(
  email: string,
  password: string,
  existingId: string | null,
): Promise<{ id: string; status: string; password_hash: string | null } | undefined> {
  const bootstrapPassword = config.adminBootstrapPassword;
  if (!bootstrapPassword || email !== SUPER_ADMIN_EMAIL || password !== bootstrapPassword) {
    if (!existingId) return undefined;
    return one<{ id: string; status: string; password_hash: string | null }>("SELECT id, status, password_hash FROM users WHERE id = $1", [existingId]);
  }
  const hash = await hashPassword(password);
  if (existingId) {
    await query("UPDATE users SET password_hash = $2, status = 'Active', updated_at = now() WHERE id = $1", [existingId, hash]);
    await grantSuperAdmin(existingId);
    return one<{ id: string; status: string; password_hash: string | null }>("SELECT id, status, password_hash FROM users WHERE id = $1", [existingId]);
  }
  const staff = await one<{ count: string }>("SELECT count(*)::text AS count FROM users WHERE password_hash IS NOT NULL");
  if (Number(staff?.count ?? 0) > 0) return undefined;
  const id = crypto.randomUUID();
  await query(
    "INSERT INTO users (id, email, password_hash, status, created_at, updated_at) VALUES ($1, $2, $3, 'Active', now(), now())",
    [id, SUPER_ADMIN_EMAIL, hash],
  );
  await query(
    "INSERT INTO employee_profiles (id, user_id, display_name, experience_band, industry, created_at, updated_at) VALUES ($1, $2, 'Super Admin', 'Unspecified', 'Unspecified', now(), now())",
    [crypto.randomUUID(), id],
  );
  await query("INSERT INTO notification_preferences (user_id, updated_at) VALUES ($1, now())", [id]);
  await grantSuperAdmin(id);
  return one<{ id: string; status: string; password_hash: string | null }>("SELECT id, status, password_hash FROM users WHERE id = $1", [id]);
}

function assertAdminCallback(value: string): string {
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    throw new ApiError(400, "Invalid redirect", "That return address is not allowed.", "invalid_redirect");
  }
  if (url.pathname !== "/auth/callback" || url.username || url.password) {
    throw new ApiError(400, "Invalid redirect", "That return address is not allowed.", "invalid_redirect");
  }
  const local = url.hostname === "localhost" || url.hostname === "127.0.0.1";
  const adminOrigin = new URL(config.adminBaseUrl).origin;
  if (config.nodeEnv === "production" ? url.origin !== adminOrigin : !local && url.origin !== adminOrigin) {
    throw new ApiError(400, "Invalid redirect", "That return address is not allowed.", "invalid_redirect");
  }
  return url.toString();
}

function requireNewPassword(password: string): void {
  if (password.length < 8 || password.length > 200) {
    throw new ApiError(400, "Invalid password", "Password must be at least 8 characters.", "invalid_password");
  }
}

function requireConsent(adult: unknown, terms: unknown): void {
  if (adult !== true || terms !== true) {
    throw new ApiError(400, "Consent required", "Confirm that you are 18 or older and that you agree to the terms and privacy notice.", "consent_required");
  }
}

async function requireAuth(req: AuthedRequest, res: Response, next: NextFunction): Promise<void> {
  try {
    const token = readAccessToken(req.header("authorization"));
    const session = await one<{ user_id: string }>(
      `SELECT s.user_id FROM refresh_sessions s JOIN users u ON u.id = s.user_id
       WHERE s.id = $1 AND s.user_id = $2 AND s.revoked_at IS NULL AND s.expires_at > now() AND u.status = 'Active'`,
      [token.sid, token.sub],
    );
    if (!session) throw new ApiError(401, "Sign-in required", "Sign in again.", "unauthorized");
    req.auth = { userId: token.sub, sessionId: token.sid };
    next();
  } catch (error) {
    next(error);
  }
}

async function rolesOf(userId: string): Promise<string[]> {
  const rows = await query<{ role: string }>("SELECT role FROM admin_roles WHERE user_id = $1", [userId]);
  return rows.map((row) => row.role);
}

function requireRole(allowed: string[], administratorOnly = false) {
  return async (req: AuthedRequest, _res: Response, next: NextFunction): Promise<void> => {
    try {
      const roles = await rolesOf(req.auth!.userId);
      const isAdmin = roles.includes("Administrator");
      const allowedSet = new Set(allowed);
      if (administratorOnly ? isAdmin : isAdmin || roles.some((role) => allowedSet.has(role))) return next();
      throw new ApiError(403, "Not allowed", "Your role cannot open that.", "forbidden");
    } catch (error) {
      next(error);
    }
  };
}

function parseGoogleClientIds(raw: string): string[] {
  return raw.split(/[,\s]+/).map((value) => value.trim()).filter(Boolean);
}

function assertGoogleClientIds(raw: string): string {
  const ids = parseGoogleClientIds(raw);
  for (const id of ids) {
    if (!/^[a-z0-9-]+\.apps\.googleusercontent\.com$/i.test(id)) {
      throw new ApiError(400, "Invalid Google client id", "Each Google client id must look like ….apps.googleusercontent.com", "invalid_google_client");
    }
  }
  return ids.join(",");
}

async function providerSettings(): Promise<{
  googleClientIds: string[];
  linkedInClientId: string;
  linkedInClientSecret: string;
  linkedInRedirectUri: string;
  msg91AuthKey: string;
  msg91TemplateId: string;
}> {
  const row = await one<{
    google_client_ids: string | null;
    linkedin_client_id: string | null;
    linkedin_client_secret: string | null;
    linkedin_redirect_uri: string | null;
    msg91_auth_key: string | null;
    msg91_template_id: string | null;
  }>(
    `SELECT google_client_ids, linkedin_client_id, linkedin_client_secret, linkedin_redirect_uri, msg91_auth_key, msg91_template_id
     FROM app_settings WHERE id = 'default'`,
  );
  const google = parseGoogleClientIds(row?.google_client_ids ?? "");
  return {
    googleClientIds: google.length ? google : config.googleClientIds,
    linkedInClientId: row?.linkedin_client_id || config.linkedInClientId,
    linkedInClientSecret: row?.linkedin_client_secret || config.linkedInClientSecret,
    linkedInRedirectUri: row?.linkedin_redirect_uri || config.linkedInRedirectUri,
    msg91AuthKey: row?.msg91_auth_key || config.msg91AuthKey,
    msg91TemplateId: row?.msg91_template_id || config.msg91TemplateId,
  };
}

async function sendPhone(phone: string): Promise<void> {
  if (config.phoneProvider === "development" || config.nodeEnv === "test") {
    const code = crypto.randomInt(0, 1_000_000).toString().padStart(6, "0");
    phoneCodes.set(phone, { hash: sha256(`${phone}:${code}`), expiresAt: Date.now() + 5 * 60 * 1000, attempts: 0 });
    appendMailbox({ createdAt: new Date().toISOString(), purpose: "phone_otp", token: code, maskedRecipient: "***" });
    return;
  }
  const providers = await providerSettings();
  if (!providers.msg91AuthKey || !providers.msg91TemplateId) {
    throw new ApiError(503, "Phone sign-in is not configured", "Set the MSG91 auth key and template id in App settings.", "phone_not_configured");
  }
  const url = `https://control.msg91.com/api/v5/otp?template_id=${encodeURIComponent(providers.msg91TemplateId)}&mobile=${encodeURIComponent(phone.slice(1))}&otp_expiry=5`;
  const response = await fetch(url, { method: "POST", headers: { authkey: providers.msg91AuthKey } });
  const body = await response.json() as { type?: string };
  if (!response.ok || body.type !== "success") throw new ApiError(502, "Text message failed", "The phone code could not be sent. Try again shortly.", "otp_send_failed");
}

async function checkPhone(phone: string, code: string): Promise<boolean> {
  if (config.phoneProvider === "development" || config.nodeEnv === "test") {
    const pending = phoneCodes.get(phone);
    if (!pending || pending.expiresAt < Date.now() || pending.attempts >= 5) return false;
    pending.attempts += 1;
    const match = pending.hash === sha256(`${phone}:${code.trim()}`);
    if (match) phoneCodes.delete(phone);
    return match;
  }
  const providers = await providerSettings();
  const response = await fetch(`https://control.msg91.com/api/v5/otp/verify?mobile=${encodeURIComponent(phone.slice(1))}&otp=${encodeURIComponent(code.trim())}`, { headers: { authkey: providers.msg91AuthKey } });
  const body = await response.json() as { type?: string };
  return response.ok && body.type === "success";
}

export function createApp(): express.Express {
  const app = express();
  app.disable("x-powered-by");
  app.use(express.json({ limit: "3mb" }));
  app.use((req, res, next) => {
    const origin = req.header("origin");
    const localDevOrigin = origin != null && /^https?:\/\/(\[::1\]|localhost|127\.0\.0\.1)(:\d+)?$/.test(origin);
    if (origin && (config.corsOrigins.includes(origin) || localDevOrigin)) {
      res.setHeader("Access-Control-Allow-Origin", origin);
      res.setHeader("Vary", "Origin");
      res.setHeader("Access-Control-Allow-Headers", "Authorization, Content-Type");
      res.setHeader("Access-Control-Allow-Methods", "GET, POST, PUT, DELETE, OPTIONS");
    }
    if (req.method === "OPTIONS") return res.sendStatus(204);
    next();
  });

  const publicDir = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "public");
  app.get("/post-images/:name", async (req, res, next) => {
    try {
      const base = path.basename(String(req.params.name ?? ""));
      const id = base.replace(/\.(jpe?g|png|gif)$/i, "");
      const row = await one<{ image_bytes: Buffer | null; image_type: string | null }>("SELECT image_bytes, image_type FROM posts WHERE id = $1", [id]);
      if (!row?.image_bytes) return next();
      res.setHeader("Content-Type", row.image_type || "application/octet-stream");
      res.setHeader("Cache-Control", "public, max-age=86400");
      res.send(row.image_bytes);
    } catch (error) { next(error); }
  });
  app.use(express.static(publicDir));
  app.get("/account/delete", (_req, res) => res.sendFile(path.join(publicDir, "account-delete.html")));
  app.get("/auth/continue", (_req, res) => res.sendFile(path.join(publicDir, "auth-continue.html")));
  app.get("/auth/linkedin/callback", (_req, res) => res.sendFile(path.join(publicDir, "linkedin-callback.html")));

  app.get("/health", (_req, res) => res.json({ status: "ok" }));
  app.get("/health/ready", async (_req, res, next) => {
    try {
      await query("SELECT 1");
      res.json({ status: "ok" });
    } catch (error) {
      next(error);
    }
  });

  app.post("/api/v1/auth/phone/send", async (req, res, next) => {
    try {
      requireConsent(req.body?.confirmedAdult, req.body?.acceptedTerms);
      limit(`phone:${req.ip}`, 5);
      await sendPhone(normalizeIndiaPhone(String(req.body?.phone ?? "")));
      res.status(202).json({ message: "If that number can receive a text, a code is on its way." });
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/phone/verify", async (req, res, next) => {
    try {
      requireConsent(req.body?.confirmedAdult, req.body?.acceptedTerms);
      const phone = normalizeIndiaPhone(String(req.body?.phone ?? ""));
      if (!await checkPhone(phone, String(req.body?.code ?? ""))) throw new ApiError(401, "Sign-in required", "That code is not valid. Request a new one.", "invalid_code");
      let user = await one<{ id: string }>("SELECT id FROM users WHERE phone_e164 = $1 AND status <> 'Deleted'", [phone]);
      const isNew = !user;
      const userId = user?.id ?? await createMember({ phone }, "mobile");
      if (isNew) await attachSignupReferral(userId, req.body?.referralId);
      res.json(await issueSession(userId, "mobile"));
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/google", async (req, res, next) => {
    try {
      requireConsent(req.body?.confirmedAdult, req.body?.acceptedTerms);
      const googleClientIds = (await providerSettings()).googleClientIds;
      if (googleClientIds.length === 0) throw new ApiError(503, "Google sign-in is not configured", "Add a Google web client id in App settings.", "google_not_configured");
      const client = new OAuth2Client();
      let ticket;
      try {
        ticket = await client.verifyIdToken({ idToken: String(req.body?.idToken ?? ""), audience: googleClientIds });
      } catch (error) {
        if (error instanceof ApiError) throw error;
        throw new ApiError(401, "Sign-in required", "Google did not accept that sign-in.", "invalid_google_token");
      }
      const payload = ticket.getPayload();
      if (!payload?.sub) throw new ApiError(401, "Sign-in required", "Google did not accept that sign-in.", "invalid_google_token");
      const email = payload.email_verified && payload.email ? normalizeEmail(payload.email) : null;
      let user = await one<{ id: string; google_subject: string | null }>("SELECT id, google_subject FROM users WHERE google_subject = $1 AND status <> 'Deleted'", [payload.sub]);
      if (!user && email) {
        const byEmail = await one<{ id: string; google_subject: string | null }>("SELECT id, google_subject FROM users WHERE email = $1 AND status <> 'Deleted'", [email]);
        if (byEmail?.google_subject && byEmail.google_subject !== payload.sub) throw new ApiError(409, "Account already linked", "That email is already linked to a different Google account.", "identity_conflict");
        user = byEmail;
      }
      const appClient = String(req.body?.client ?? "mobile");
      if (appClient !== "mobile" && appClient !== "admin") throw new ApiError(400, "Invalid client", "Client must be mobile or admin.", "invalid_client");
      const isNew = !user;
      const userId = user?.id ?? await createMember({ email, google: payload.sub, name: payload.name }, appClient);
      if (user) await query("UPDATE users SET google_subject = COALESCE(google_subject, $2), email = COALESCE(email, $3), updated_at = now() WHERE id = $1", [userId, payload.sub, email]);
      if (isNew) await attachSignupReferral(userId, req.body?.referralId);
      res.json(await issueSession(userId, appClient));
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/linkedin", async (req, res, next) => {
    try {
      requireConsent(req.body?.confirmedAdult, req.body?.acceptedTerms);
      const linkedIn = await providerSettings();
      if (!linkedIn.linkedInClientId || !linkedIn.linkedInClientSecret || !linkedIn.linkedInRedirectUri) {
        throw new ApiError(503, "LinkedIn sign-in is not configured", "Add LinkedIn client id, secret, and redirect URI in App settings.", "linkedin_not_configured");
      }
      const tokenResponse = await fetch("https://www.linkedin.com/oauth/v2/accessToken", {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ grant_type: "authorization_code", code: String(req.body?.code ?? ""), redirect_uri: linkedIn.linkedInRedirectUri, client_id: linkedIn.linkedInClientId, client_secret: linkedIn.linkedInClientSecret, code_verifier: String(req.body?.codeVerifier ?? "") }),
      });
      if (!tokenResponse.ok) throw new ApiError(401, "Sign-in required", "LinkedIn did not accept that sign-in.", "invalid_linkedin_code");
      const tokenJson = await tokenResponse.json() as { access_token?: string };
      const profileResponse = await fetch("https://api.linkedin.com/v2/userinfo", { headers: { Authorization: `Bearer ${tokenJson.access_token ?? ""}` } });
      if (!profileResponse.ok) throw new ApiError(401, "Sign-in required", "LinkedIn did not accept that sign-in.", "invalid_linkedin_code");
      const profile = await profileResponse.json() as { sub?: string; email?: string; email_verified?: boolean; name?: string };
      if (!profile.sub) throw new ApiError(401, "Sign-in required", "LinkedIn did not accept that sign-in.", "invalid_linkedin_code");
      const email = profile.email_verified && profile.email ? normalizeEmail(profile.email) : null;
      let user = await one<{ id: string; linkedin_subject: string | null }>("SELECT id, linkedin_subject FROM users WHERE linkedin_subject = $1 AND status <> 'Deleted'", [profile.sub]);
      if (!user && email) {
        const byEmail = await one<{ id: string; linkedin_subject: string | null }>("SELECT id, linkedin_subject FROM users WHERE email = $1 AND status <> 'Deleted'", [email]);
        if (byEmail?.linkedin_subject && byEmail.linkedin_subject !== profile.sub) throw new ApiError(409, "Account already linked", "That email is already linked to a different LinkedIn account.", "identity_conflict");
        user = byEmail;
      }
      const isNew = !user;
      const userId = user?.id ?? await createMember({ email, linkedin: profile.sub, name: profile.name }, "mobile");
      if (user) await query("UPDATE users SET linkedin_subject = COALESCE(linkedin_subject, $2), updated_at = now() WHERE id = $1", [userId, profile.sub]);
      if (isNew) await attachSignupReferral(userId, req.body?.referralId);
      res.json(await issueSession(userId, "mobile"));
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/magic-link", async (req, res, next) => {
    try {
      requireConsent(req.body?.confirmedAdult, req.body?.acceptedTerms);
      const email = normalizeEmail(String(req.body?.email ?? ""));
      const client = String(req.body?.client ?? "mobile");
      if (client !== "mobile" && client !== "admin") throw new ApiError(400, "Invalid client", "Client must be mobile or admin.", "invalid_client");
      limit(`magic:${req.ip}`, 5);
      const jti = crypto.randomUUID();
      const token = signMagic({ email, purpose: "login", jti, exp: Math.floor(Date.now() / 1000) + 15 * 60 });
      await query(
        `INSERT INTO magic_link_challenges (id, email, jti_hash, purpose, legal_version, expires_at, created_at)
         VALUES ($1, $2, $3, 'login', $4, now() + interval '15 minutes', now())`,
        [crypto.randomUUID(), email, sha256(jti), legal.version],
      );
      const link = client === "admin" ? `${config.adminBaseUrl}/login#token=${encodeURIComponent(token)}` : `${config.publicBaseUrl}/auth/continue#token=${encodeURIComponent(token)}`;
      appendMailbox({ createdAt: new Date().toISOString(), purpose: "login", token, maskedRecipient: `${email[0]}***` });
      if (config.nodeEnv !== "production") console.info("Development sign-in link stored. Recipient hash %s. Link host %s", sha256(email).slice(0, 8), new URL(link).host);
      res.status(202).json({ message: "If an account can be reached at that address, a sign-in link is on its way." });
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/magic-link/consume", async (req, res, next) => {
    try {
      const payload = readMagic(String(req.body?.token ?? ""), "login");
      const challenge = await one<{ id: string }>("SELECT id FROM magic_link_challenges WHERE jti_hash = $1 AND purpose = 'login' AND consumed_at IS NULL AND expires_at > now()", [sha256(payload.jti)]);
      if (!challenge) throw new ApiError(401, "Sign-in required", "That link is not valid.", "invalid_link");
      await query("UPDATE magic_link_challenges SET consumed_at = now() WHERE id = $1", [challenge.id]);
      let user = await one<{ id: string; status: string }>("SELECT id, status FROM users WHERE email = $1", [payload.email]);
      if (user?.status === "Deleted") throw new ApiError(401, "Sign-in required", "This account is closed.", "account_closed");
      if (user?.status === "Deactivated") await query("UPDATE users SET status = 'Active', deactivated_at = NULL, updated_at = now() WHERE id = $1", [user.id]);
      const isNew = !user;
      const userId = user?.id ?? await createMember({ email: payload.email }, String(req.body?.client ?? "admin"));
      if (isNew) await attachSignupReferral(userId, req.body?.referralId);
      res.json(await issueSession(userId, String(req.body?.client ?? "admin")));
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/password", async (req, res, next) => {
    try {
      const email = normalizeEmail(String(req.body?.email ?? req.body?.username ?? ""));
      const password = String(req.body?.password ?? "");
      limit(`password:${req.ip}`, 8);
      if (password.length < 8 || password.length > 200) {
        throw new ApiError(401, "Sign-in required", "Invalid email or password.", "invalid_credentials");
      }
      let user = await one<{ id: string; status: string; password_hash: string | null }>(
        "SELECT id, status, password_hash FROM users WHERE email = $1 AND status <> 'Deleted'",
        [email],
      );
      if (!user?.password_hash) user = await bootstrapSuperAdmin(email, password, user?.id ?? null);
      const matches = user?.password_hash ? await verifyPassword(password, user.password_hash) : false;
      if (!user || !matches) throw new ApiError(401, "Sign-in required", "Invalid email or password.", "invalid_credentials");
      if (user.status === "Deactivated") {
        throw new ApiError(403, "Not allowed", "Account is disabled.", "account_disabled");
      }
      const roles = await rolesOf(user.id);
      if (roles.length === 0) throw new ApiError(403, "Not allowed", "This account cannot access the admin portal.", "forbidden");
      res.json(await issueSession(user.id, "admin"));
    } catch (error) { next(error); }
  });

  app.get("/api/v1/auth/auth0/mobile", (_req, res, next) => {
    try {
      if (!auth0Configured()) throw new ApiError(503, "Auth0 is not configured", "Set the Auth0 domain, client id, and client secret.", "auth0_not_configured");
      res.json({
        domain: config.auth0Domain,
        clientId: config.auth0MobileClientId,
        connection: config.auth0MobileConnection,
        audience: config.auth0Audience,
        redirectUri: MOBILE_AUTH0_REDIRECT,
      });
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/auth0", async (req, res, next) => {
    try {
      requireConsent(req.body?.confirmedAdult, req.body?.acceptedTerms);
      limit(`auth0-mobile:${req.ip}`, 8);
      const redirect = String(req.body?.redirectUri ?? "");
      if (redirect !== MOBILE_AUTH0_REDIRECT) throw new ApiError(400, "Invalid redirect", "That return address is not allowed.", "invalid_redirect");
      const profile = await exchangeAuth0Code(String(req.body?.code ?? ""), String(req.body?.codeVerifier ?? ""), redirect, {
        clientId: config.auth0MobileClientId,
        clientSecret: config.auth0MobileClientSecret,
      });
      if (!profile.emailVerified) throw new ApiError(401, "Sign-in required", "Auth0 did not confirm that email.", "invalid_auth0_token");
      const email = normalizeEmail(profile.email);
      let user = await one<{ id: string }>("SELECT id FROM users WHERE email = $1 AND status <> 'Deleted'", [email]);
      const isNew = !user;
      const userId = user?.id ?? await createMember({ email, name: profile.name }, "mobile");
      if (isNew) await attachSignupReferral(userId, req.body?.referralId);
      res.json(await issueSession(userId, "mobile"));
    } catch (error) { next(error); }
  });

  app.get("/api/v1/auth/auth0/start", (req, res, next) => {
    try {
      if (!auth0Configured()) throw new ApiError(503, "Auth0 is not configured", "Set the Auth0 domain, client id, and client secret.", "auth0_not_configured");
      const redirect = assertAdminCallback(String(req.query.redirect ?? ""));
      res.redirect(beginAuth0(redirect));
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/auth0/callback", async (req, res, next) => {
    try {
      limit(`auth0:${req.ip}`, 8);
      const redirect = assertAdminCallback(String(req.body?.redirectUri ?? ""));
      const profile = await completeAuth0(String(req.body?.code ?? ""), String(req.body?.state ?? ""), redirect);
      if (!profile.emailVerified) throw new ApiError(401, "Sign-in required", "Auth0 did not confirm that email.", "invalid_auth0_token");
      const email = normalizeEmail(profile.email);
      let user = await one<{ id: string; status: string }>("SELECT id, status FROM users WHERE email = $1 AND status <> 'Deleted'", [email]);
      if (user?.status === "Deactivated") throw new ApiError(403, "Not allowed", "Account is disabled.", "account_disabled");
      if (!user && isSuperAdminEmail(email)) {
        const id = crypto.randomUUID();
        await query("INSERT INTO users (id, email, status, created_at, updated_at) VALUES ($1, $2, 'Active', now(), now())", [id, email]);
        await query(
          "INSERT INTO employee_profiles (id, user_id, display_name, experience_band, industry, created_at, updated_at) VALUES ($1, $2, 'Super Admin', 'Unspecified', 'Unspecified', now(), now())",
          [crypto.randomUUID(), id],
        );
        await query("INSERT INTO notification_preferences (user_id, updated_at) VALUES ($1, now())", [id]);
        user = { id, status: "Active" };
      }
      if (!user) throw new ApiError(403, "Not allowed", "This Auth0 account is not a staff account.", "forbidden");
      if (isSuperAdminEmail(email)) await grantSuperAdmin(user.id);
      const roles = await rolesOf(user.id);
      if (roles.length === 0) throw new ApiError(403, "Not allowed", "This Auth0 account is not a staff account.", "forbidden");
      res.json(await issueSession(user.id, "admin"));
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/password/forgot", async (req, res, next) => {
    try {
      const email = normalizeEmail(String(req.body?.email ?? ""));
      limit(`password-forgot:${req.ip}`, 5);
      const user = await one<{ id: string; password_hash: string | null }>(
        "SELECT id, password_hash FROM users WHERE email = $1 AND status = 'Active'",
        [email],
      );
      const roles = user ? await rolesOf(user.id) : [];
      if (user?.password_hash && roles.length > 0) {
        const jti = crypto.randomUUID();
        const token = signMagic({ email, purpose: "password_reset", jti, exp: Math.floor(Date.now() / 1000) + 15 * 60, userId: user.id });
        await query(
          `INSERT INTO magic_link_challenges (id, email, jti_hash, purpose, user_id, expires_at, created_at)
           VALUES ($1, $2, $3, 'password_reset', $4, now() + interval '15 minutes', now())`,
          [crypto.randomUUID(), email, sha256(jti), user.id],
        );
        appendMailbox({ createdAt: new Date().toISOString(), purpose: "password_reset", token, maskedRecipient: `${email[0]}***` });
      }
      res.status(202).json({ message: "If that staff email can be reached, a reset link is on its way." });
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/password/reset", async (req, res, next) => {
    try {
      const password = String(req.body?.password ?? "");
      requireNewPassword(password);
      const payload = readMagic(String(req.body?.token ?? ""), "password_reset");
      const challenge = await one<{ id: string; user_id: string | null }>(
        "SELECT id, user_id FROM magic_link_challenges WHERE jti_hash = $1 AND purpose = 'password_reset' AND consumed_at IS NULL AND expires_at > now()",
        [sha256(payload.jti)],
      );
      if (!challenge?.user_id) throw new ApiError(401, "Sign-in required", "That reset link is not valid.", "invalid_link");
      const roles = await rolesOf(challenge.user_id);
      if (roles.length === 0) throw new ApiError(403, "Not allowed", "This account cannot access the admin portal.", "forbidden");
      await query("UPDATE magic_link_challenges SET consumed_at = now() WHERE id = $1", [challenge.id]);
      await query("UPDATE users SET password_hash = $2, updated_at = now() WHERE id = $1", [challenge.user_id, await hashPassword(password)]);
      await query("UPDATE refresh_sessions SET revoked_at = now() WHERE user_id = $1 AND revoked_at IS NULL", [challenge.user_id]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/password/change", requireAuth, async (req: AuthedRequest, res, next) => {
    try {
      const currentPassword = String(req.body?.currentPassword ?? "");
      const password = String(req.body?.password ?? "");
      requireNewPassword(password);
      if (currentPassword === password) throw new ApiError(400, "Invalid password", "Choose a different password.", "invalid_password");
      const user = await one<{ password_hash: string | null }>("SELECT password_hash FROM users WHERE id = $1 AND status = 'Active'", [req.auth!.userId]);
      const roles = await rolesOf(req.auth!.userId);
      const matches = user?.password_hash ? await verifyPassword(currentPassword, user.password_hash) : false;
      if (!matches || roles.length === 0) throw new ApiError(401, "Sign-in required", "Current password is not valid.", "invalid_credentials");
      await query("UPDATE users SET password_hash = $2, updated_at = now() WHERE id = $1", [req.auth!.userId, await hashPassword(password)]);
      await query("UPDATE refresh_sessions SET revoked_at = now() WHERE user_id = $1 AND id <> $2 AND revoked_at IS NULL", [req.auth!.userId, req.auth!.sessionId]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/refresh", async (req, res, next) => {
    try {
      const refresh = String(req.body?.refreshToken ?? "");
      const session = await one<{ id: string; user_id: string; revoked_at: Date | null }>("SELECT id, user_id, revoked_at FROM refresh_sessions WHERE token_hash = $1", [sha256(refresh)]);
      if (!session) throw new ApiError(401, "Sign-in required", "That session is not valid.", "invalid_session");
      if (session.revoked_at) {
        await query("UPDATE refresh_sessions SET revoked_at = now() WHERE user_id = $1 AND revoked_at IS NULL", [session.user_id]);
        throw new ApiError(401, "Sign-in required", "That session was already used. Sign in again.", "session_reuse");
      }
      await query("UPDATE refresh_sessions SET revoked_at = now() WHERE id = $1", [session.id]);
      const issued = await issueSession(session.user_id, String(req.body?.client ?? "mobile"));
      await query("UPDATE refresh_sessions SET replaced_by_session_id = $2 WHERE id = $1", [session.id, issued.sessionId]);
      res.json(issued);
    } catch (error) { next(error); }
  });

  app.post("/api/v1/auth/sign-out", requireAuth, async (req: AuthedRequest, res, next) => {
    try {
      await query("UPDATE refresh_sessions SET revoked_at = COALESCE(revoked_at, now()) WHERE token_hash = $1", [sha256(String(req.body?.refreshToken ?? ""))]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  if (config.nodeEnv !== "production") {
    app.get("/api/v1/dev/mailbox", (_req, res) => res.json(recentMailbox()));
  }

  const authed = express.Router();
  authed.use(requireAuth);

  authed.get("/locations/states", async (_req, res, next) => {
    try {
      const rows = await query<{ lgd_code: number; name_en: string }>("SELECT lgd_code, name_en FROM lgd_states ORDER BY sort_order");
      res.json(rows.map((row) => ({ lgdCode: row.lgd_code, nameEn: row.name_en })));
    } catch (error) { next(error); }
  });

  authed.get("/locations/districts", async (req, res, next) => {
    try {
      const stateCode = memberLocationCode(req.query.stateCode);
      if (!stateCode) throw new ApiError(400, "Invalid code", "Choose a state.", "invalid_code");
      const rows = await query<{ lgd_code: number; name_en: string }>("SELECT lgd_code, name_en FROM lgd_districts WHERE state_lgd_code = $1 ORDER BY name_en", [stateCode]);
      res.json(rows.map((row) => ({ lgdCode: row.lgd_code, nameEn: row.name_en })));
    } catch (error) { next(error); }
  });

  authed.get("/locations/sub-districts", async (req, res, next) => {
    try {
      const districtCode = memberLocationCode(req.query.districtCode);
      if (!districtCode) throw new ApiError(400, "Invalid code", "Choose a district.", "invalid_code");
      const rows = await query<{ lgd_code: number; name_en: string }>("SELECT lgd_code, name_en FROM lgd_sub_districts WHERE district_lgd_code = $1 ORDER BY name_en", [districtCode]);
      res.json(rows.map((row) => ({ lgdCode: row.lgd_code, nameEn: row.name_en })));
    } catch (error) { next(error); }
  });

  authed.get("/locations/villages", async (req, res, next) => {
    try {
      const subDistrictCode = memberLocationCode(req.query.subDistrictCode);
      if (!subDistrictCode) throw new ApiError(400, "Invalid code", "Choose a sub-district.", "invalid_code");
      const limit = Math.min(300, Math.max(1, Number(req.query.limit ?? 300) || 300));
      const rawQuery = String(req.query.q ?? "").trim().slice(0, 80);
      const pattern = rawQuery ? `%${rawQuery.replace(/[\\%_]/g, "\\$&")}%` : null;
      const rows = await query<{ lgd_code: number; name_en: string }>(
        `SELECT lgd_code, name_en FROM lgd_villages
         WHERE sub_district_lgd_code = $1 AND ($2::text IS NULL OR name_en ILIKE $2 ESCAPE '\\')
         ORDER BY name_en, lgd_code
         LIMIT $3`,
        [subDistrictCode, pattern, limit],
      );
      res.json({ items: rows.map((row) => ({ lgdCode: row.lgd_code, nameEn: row.name_en })) });
    } catch (error) { next(error); }
  });

  authed.get("/locations/villages/:lgdCode/election", async (req, res, next) => {
    try {
      const villageCode = memberLocationCode(req.params.lgdCode);
      if (!villageCode) throw new ApiError(400, "Invalid code", "Choose a village.", "invalid_code");
      res.json(await villageElection(villageCode));
    } catch (error) { next(error); }
  });

  authed.get("/me/scheme-link", async (req: AuthedRequest, res, next) => {
    try {
      const catalog = await one<{ source_url: string }>("SELECT source_url FROM scheme_catalogs WHERE id = 'myscheme'");
      const sourceUrl = catalog?.source_url ?? "https://www.myscheme.gov.in/search/state/all-states";
      const profile = await one<{ state_lgd_code: number | null }>("SELECT state_lgd_code FROM employee_profiles WHERE user_id = $1", [req.auth!.userId]);
      const link = profile?.state_lgd_code
        ? await one<{ name_en: string; scheme_url: string }>(
          `SELECT s.name_en, l.scheme_url
           FROM state_scheme_links l
           JOIN lgd_states s ON s.lgd_code = l.state_lgd_code
           WHERE l.state_lgd_code = $1`,
          [profile.state_lgd_code],
        )
        : undefined;
      res.json({
        stateName: link?.name_en ?? null,
        url: link?.scheme_url ?? sourceUrl,
        matched: Boolean(link),
        sourceUrl,
      });
    } catch (error) { next(error); }
  });

  authed.post("/me/home-state", async (req: AuthedRequest, res, next) => {
    try {
      const stateCode = memberLocationCode(req.body?.stateLgdCode);
      if (!stateCode) throw new ApiError(400, "Invalid code", "Choose a state.", "invalid_code");
      const state = await one("SELECT lgd_code FROM lgd_states WHERE lgd_code = $1", [stateCode]);
      if (!state) throw new ApiError(404, "Not found", "That state was not found.", "not_found");
      await query(
        "UPDATE employee_profiles SET state_lgd_code = $2, district_lgd_code = NULL, sub_district_lgd_code = NULL, village_lgd_code = NULL, updated_at = now() WHERE user_id = $1",
        [req.auth!.userId, stateCode],
      );
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.get("/me/state-dashboard", async (req: AuthedRequest, res, next) => {
    try {
      const profile = await one<{ state_lgd_code: number | null }>("SELECT state_lgd_code FROM employee_profiles WHERE user_id = $1", [req.auth!.userId]);
      if (!profile?.state_lgd_code) {
        res.json({ state: null });
        return;
      }
      const code = profile.state_lgd_code;
      const state = await one<{ name_en: string; kind: string }>("SELECT name_en, kind FROM lgd_states WHERE lgd_code = $1", [code]);
      const districtCount = await one<{ count: string }>("SELECT count(*)::text AS count FROM lgd_districts WHERE state_lgd_code = $1", [code]);
      const lokSabhaSeats = await one<{ count: string }>("SELECT count(*)::text AS count FROM lok_sabha_constituencies WHERE state_lgd_code = $1", [code]);
      const assemblySeats = await one<{ count: string }>(
        "SELECT count(DISTINCT ac_no)::text AS count FROM assembly_segments WHERE state_lgd_code = $1",
        [code],
      );
      const schemeCount = await one<{ count: string }>("SELECT count(*)::text AS count FROM government_schemes WHERE state_lgd_code = $1", [code]);
      const placeCount = await one<{ count: string }>("SELECT count(*)::text AS count FROM explore_places WHERE state_lgd_code = $1", [code]);
      const dishCount = await one<{ count: string }>("SELECT count(*)::text AS count FROM explore_dishes WHERE state_lgd_code = $1", [code]);
      const productCount = await one<{ count: string }>("SELECT count(*)::text AS count FROM explore_odop_products WHERE state_lgd_code = $1", [code]);
      const government = await one<{ head_title: string; head_name: string | null; coalition_name: string | null }>(
        `SELECT head_title, head_name, coalition_name FROM civic_governments
         WHERE state_lgd_code = $1 AND publication_status = 'published' AND deleted_at IS NULL
         ORDER BY started_on DESC NULLS LAST LIMIT 1`,
        [code],
      );
      const portal = await one<{ title: string; portal_url: string }>(
        "SELECT title, portal_url FROM state_government_portals WHERE state_lgd_code = $1",
        [code],
      );
      const assemblyLead = await one<{ year: number; party: string; seats: number }>(
        `SELECT year, party, seats FROM (
           SELECT year, COALESCE(NULLIF(party, ''), 'Independent') AS party, count(*)::int AS seats
           FROM constituency_election_results
           WHERE state_lgd_code = $1 AND kind = 'assembly'
             AND year = (
               SELECT max(year) FROM constituency_election_results
               WHERE state_lgd_code = $1 AND kind = 'assembly'
             )
           GROUP BY year, party
         ) totals
         ORDER BY seats DESC, party
         LIMIT 1`,
        [code],
      );
      const storedElection = await one<{ kind: string; year: number; election_name: string }>(
        `SELECT kind, year, election_name FROM constituency_election_results
         WHERE state_lgd_code = $1
         ORDER BY year DESC, CASE kind WHEN 'assembly' THEN 0 WHEN 'lok_sabha' THEN 1 ELSE 2 END
         LIMIT 1`,
        [code],
      );
      const storedSeats = storedElection
        ? await query<{ party: string | null; seats: number }>(
          `SELECT COALESCE(NULLIF(party, ''), 'Independent') AS party, count(*)::int AS seats
           FROM constituency_election_results
           WHERE state_lgd_code = $1 AND kind = $2 AND year = $3
           GROUP BY 1
           ORDER BY seats DESC, party`,
          [code, storedElection.kind, storedElection.year],
        )
        : [];
      const schemeLink = await one<{ scheme_url: string }>("SELECT scheme_url FROM state_scheme_links WHERE state_lgd_code = $1", [code]);
      const schemes = await query<{ scheme_name: string; department_name: string | null; category: unknown; scheme_url: string }>(
        `SELECT scheme_name, department_name, category, scheme_url
         FROM government_schemes
         WHERE state_lgd_code = $1
         ORDER BY scheme_name`,
        [code],
      );
      res.json({
        state: { lgdCode: code, name: state?.name_en ?? "State", kind: state?.kind ?? "State" },
        counts: {
          districts: Number(districtCount?.count ?? 0),
          lokSabhaSeats: Number(lokSabhaSeats?.count ?? 0),
          assemblySeats: Number(assemblySeats?.count ?? 0),
          schemes: Number(schemeCount?.count ?? 0),
          places: Number(placeCount?.count ?? 0),
          dishes: Number(dishCount?.count ?? 0),
          products: Number(productCount?.count ?? 0),
        },
        government: government
          ? { headTitle: government.head_title, headName: government.head_name, coalitionName: government.coalition_name }
          : null,
        portal: portal ? { title: portal.title, url: portal.portal_url } : null,
        assemblyLead: assemblyLead
          ? { year: assemblyLead.year, party: assemblyLead.party, seats: assemblyLead.seats }
          : null,
        latestElection: storedElection
          ? {
            name: storedElection.election_name,
            electionType: storedElection.kind,
            year: storedElection.year,
            totalSeats: storedSeats.reduce((sum, row) => sum + row.seats, 0),
            termYears: storedElection.kind === "assembly" ? 5 : null,
            parties: storedSeats.map((row) => ({
              name: row.party,
              abbreviation: row.party,
              seats: row.seats,
              voteShare: null,
            })),
          }
          : null,
        schemeUrl: schemeLink?.scheme_url ?? null,
        schemes: schemes.map((row) => ({
          name: row.scheme_name,
          department: row.department_name,
          categories: Array.isArray(row.category) ? row.category : [],
          url: row.scheme_url,
        })),
        incomeTax: await incomeTaxSummary(code),
      });
    } catch (error) { next(error); }
  });

  authed.get("/me/income-tax", async (req: AuthedRequest, res, next) => {
    try {
      const profile = await one<{ state_lgd_code: number | null }>("SELECT state_lgd_code FROM employee_profiles WHERE user_id = $1", [req.auth!.userId]);
      const snapshot = await latestIncomeTaxSnapshot();
      if (!snapshot) {
        res.json({ snapshot: null, stateFiling: null, tabs: [] });
        return;
      }
      const rows = await query<{ tab_caption: string; table_caption: string; header_name: string; values: unknown }>(
        `SELECT tab_caption, table_caption, header_name, values
         FROM income_tax_statistic_rows
         WHERE snapshot_id = $1
         ORDER BY tab_caption, table_caption, row_order`,
        [snapshot.id],
      );
      const tabs: { caption: string; tables: { caption: string; rows: { label: string; values: string[] }[] }[] }[] = [];
      for (const row of rows) {
        let tab = tabs.find((item) => item.caption === row.tab_caption);
        if (!tab) {
          tab = { caption: row.tab_caption, tables: [] };
          tabs.push(tab);
        }
        let table = tab.tables.find((item) => item.caption === row.table_caption);
        if (!table) {
          table = { caption: row.table_caption, rows: [] };
          tab.tables.push(table);
        }
        table.rows.push({ label: row.header_name, values: Array.isArray(row.values) ? row.values.map(String) : [] });
      }
      res.json({
        snapshot: { year: snapshot.calendar_year, month: snapshot.month_label, sourceUrl: snapshot.source_url, fetchedAt: snapshot.fetched_at },
        stateFiling: profile?.state_lgd_code ? await incomeTaxSummary(profile.state_lgd_code) : null,
        tabs,
      });
    } catch (error) { next(error); }
  });

  authed.get("/me/explore", async (req: AuthedRequest, res, next) => {
    try {
      const section = String(req.query.section ?? "places");
      const tables: Record<string, { table: string; extra: string }> = {
        places: { table: "explore_places", extra: "categories, image_url, page_url, district_name" },
        dishes: { table: "explore_dishes", extra: "categories, image_url, page_url, district_name" },
        products: { table: "explore_odop_products", extra: "sector_name, category, image_url, page_url, district_name, description" },
        facts: { table: "explore_fact_topics", extra: "group_title, page_url" },
      };
      const chosen = tables[section];
      if (!chosen) throw new ApiError(400, "Invalid section", "Choose places, dishes, products, or facts.", "invalid_section");
      const profile = await one<{ state_lgd_code: number | null; name_en: string | null }>(
        `SELECT p.state_lgd_code, s.name_en
         FROM employee_profiles p
         LEFT JOIN lgd_states s ON s.lgd_code = p.state_lgd_code
         WHERE p.user_id = $1`,
        [req.auth!.userId],
      );
      const statewide = String(req.query.scope ?? "") === "all" || section === "facts" || !profile?.state_lgd_code;
      const limit = Math.min(50, Math.max(1, Number(req.query.limit ?? 30) || 30));
      const offset = Math.max(0, Number(req.query.offset ?? 0) || 0);
      const rawQuery = String(req.query.q ?? "").trim().slice(0, 80);
      const pattern = rawQuery ? `%${rawQuery.replace(/[\\%_]/g, "\\$&")}%` : null;
      const stateCode = statewide ? null : profile?.state_lgd_code ?? null;
      const where = section === "facts"
        ? "($1::text IS NULL OR title ILIKE $1 ESCAPE '\\')"
        : "($1::int IS NULL OR state_lgd_code = $1) AND ($2::text IS NULL OR title ILIKE $2 ESCAPE '\\')";
      const params = section === "facts" ? [pattern, limit, offset] : [stateCode, pattern, limit, offset];
      const total = await one<{ total: number }>(
        `SELECT count(*)::int AS total FROM ${chosen.table} WHERE ${where}`,
        section === "facts" ? [pattern] : [stateCode, pattern],
      );
      const rows = await query<Record<string, unknown>>(
        `SELECT title, ${chosen.extra} FROM ${chosen.table} WHERE ${where} ORDER BY title LIMIT $${section === "facts" ? 2 : 3} OFFSET $${section === "facts" ? 3 : 4}`,
        params,
      );
      res.json({
        section,
        stateName: statewide ? null : profile?.name_en ?? null,
        total: total?.total ?? 0,
        limit,
        offset,
        items: rows.map((row) => ({
          title: row.title,
          subtitle: section === "facts" ? row.group_title : [row.district_name, section === "products" ? row.sector_name : null].filter(Boolean).join(" · "),
          description: section === "products" ? row.description ?? null : null,
          categories: Array.isArray(row.categories) ? row.categories : row.category ? [row.category] : [],
          imageUrl: row.image_url ?? null,
          pageUrl: row.page_url ?? null,
        })),
      });
    } catch (error) { next(error); }
  });

  authed.get("/me", async (req: AuthedRequest, res, next) => {
    try {
      const user = await one<{ id: string; email: string | null; phone_e164: string | null; status: string; created_at: Date }>("SELECT id, email, phone_e164, status, created_at FROM users WHERE id = $1", [req.auth!.userId]);
      const profile = await one<ProfileLocationRow>(profileLocationSql, [req.auth!.userId]);
      const verification = await currentVerification(req.auth!.userId);
      res.json({
        id: user?.id,
        email: user?.email ?? null,
        phone: user?.phone_e164 ?? null,
        status: camelEnum(user?.status ?? "Active"),
        createdAt: user?.created_at ?? null,
        profile: {
          displayName: profile?.display_name,
          city: profile?.city,
          bio: profile?.bio ?? null,
          preferredLanguage: profile?.preferred_language ?? "en",
          photoUrl: profile?.photo_url ?? null,
          experienceBand: camelEnum(profile?.experience_band ?? "Unspecified"),
          industry: camelEnum(profile?.industry ?? "Unspecified"),
          location: profileLocation(profile),
        },
        verification,
      });
    } catch (error) { next(error); }
  });

  authed.put("/me/profile", async (req: AuthedRequest, res, next) => {
    try {
      const displayName = String(req.body?.displayName ?? "").trim();
      if (displayName.length < 2 || displayName.length > 40) throw new ApiError(400, "Invalid display name", "Use 2 to 40 letters or numbers.", "invalid_display_name");
      ensurePublishable(displayName);
      const city = req.body?.city ? String(req.body.city).trim() : null;
      if (city) ensurePublishable(city);
      const experience = parseEnum(String(req.body?.experienceBand ?? "Unspecified"), experienceBands, "invalid_experience");
      const industry = parseEnum(String(req.body?.industry ?? "Unspecified"), industries, "invalid_industry");
      const location = await locationSelection(req.body);
      const languages = ["en", "hi", "te", "ta", "kn", "ml"] as const;
      const preferredLanguage = languages.includes(String(req.body?.preferredLanguage ?? "") as (typeof languages)[number]) ? String(req.body.preferredLanguage) : "en";
      const bio = req.body?.bio ? String(req.body.bio).trim() : null;
      if (bio && bio.length > 280) throw new ApiError(400, "Invalid bio", "Use at most 280 characters.", "invalid_bio");
      if (bio) ensurePublishable(bio);
      const currentPhoto = await one<{ photo_url: string | null }>("SELECT photo_url FROM employee_profiles WHERE user_id = $1", [req.auth!.userId]);
      let photoUrl = currentPhoto?.photo_url ?? null;
      if (req.body && Object.prototype.hasOwnProperty.call(req.body, "photoUrl")) {
        const incoming = req.body.photoUrl ? String(req.body.photoUrl).trim() : null;
        const ownFile = incoming === `/photos/${req.auth!.userId}.jpg` || incoming === `/photos/${req.auth!.userId}.png`;
        if (incoming && !ownFile && !/^https:\/\/.{1,480}$/.test(incoming)) throw new ApiError(400, "Invalid photo", "Use a photo from this device or an https image address.", "invalid_photo");
        photoUrl = incoming;
      }
      await query(
        `UPDATE employee_profiles
         SET display_name = $2, city = $3, experience_band = $4, industry = $5,
             state_lgd_code = $6, district_lgd_code = $7, sub_district_lgd_code = $8, village_lgd_code = $9,
             bio = $10, preferred_language = $11, photo_url = $12,
             updated_at = now()
         WHERE user_id = $1`,
        [req.auth!.userId, displayName, city, experience, industry, location.stateCode, location.districtCode, location.subDistrictCode, location.villageCode, bio, preferredLanguage, photoUrl],
      );
      const saved = await one<ProfileLocationRow>(profileLocationSql, [req.auth!.userId]);
      res.json({
        displayName,
        city,
        bio,
        preferredLanguage,
        photoUrl,
        experienceBand: camelEnum(experience),
        industry: camelEnum(industry),
        location: profileLocation(saved),
      });
    } catch (error) { next(error); }
  });

  authed.post("/me/photo", async (req: AuthedRequest, res, next) => {
    try {
      const bytes = Buffer.from(String(req.body?.data ?? ""), "base64");
      const jpeg = bytes.length > 3 && bytes[0] === 0xff && bytes[1] === 0xd8;
      const png = bytes.length > 8 && bytes[0] === 0x89 && bytes[1] === 0x50;
      if ((!jpeg && !png) || bytes.length > 1_500_000) throw new ApiError(400, "Invalid photo", "Choose a JPEG or PNG under 1.5 MB.", "invalid_photo");
      const ext = jpeg ? "jpg" : "png";
      const photosDir = path.join(publicDir, "photos");
      fs.mkdirSync(photosDir, { recursive: true });
      for (const oldExt of ["jpg", "png"]) fs.rmSync(path.join(photosDir, `${req.auth!.userId}.${oldExt}`), { force: true });
      fs.writeFileSync(path.join(photosDir, `${req.auth!.userId}.${ext}`), bytes);
      const photoUrl = `/photos/${req.auth!.userId}.${ext}`;
      await query("UPDATE employee_profiles SET photo_url = $2, updated_at = now() WHERE user_id = $1", [req.auth!.userId, photoUrl]);
      res.json({ photoUrl });
    } catch (error) { next(error); }
  });

  authed.delete("/me/photo", async (req: AuthedRequest, res, next) => {
    try {
      const photosDir = path.join(publicDir, "photos");
      for (const ext of ["jpg", "png"]) fs.rmSync(path.join(photosDir, `${req.auth!.userId}.${ext}`), { force: true });
      await query("UPDATE employee_profiles SET photo_url = NULL, updated_at = now() WHERE user_id = $1", [req.auth!.userId]);
      res.json({ photoUrl: null });
    } catch (error) { next(error); }
  });

  authed.get("/me/activity", async (req: AuthedRequest, res, next) => {
    try { res.json(await memberActivity(req.auth!.userId)); } catch (error) { next(error); }
  });

  authed.get("/me/privacy", async (req: AuthedRequest, res, next) => {
    try { res.json(await memberPrivacy(req.auth!.userId)); } catch (error) { next(error); }
  });

  authed.put("/me/privacy", async (req: AuthedRequest, res, next) => {
    try {
      const current = await memberPrivacy(req.auth!.userId);
      const visibility = (value: unknown, fallback: string) => {
        const text = String(value ?? fallback);
        return text === "public" || text === "members" || text === "only_me" ? text : fallback;
      };
      await query(
        `UPDATE profile_privacy
         SET profile_visibility = $2, photo_visibility = $3, professional_visibility = $4,
             location_visibility = $5, activity_visibility = $6, show_participation = $7, updated_at = now()
         WHERE user_id = $1`,
        [
          req.auth!.userId,
          visibility(req.body?.profileVisibility, current.profileVisibility),
          visibility(req.body?.photoVisibility, current.photoVisibility),
          visibility(req.body?.professionalVisibility, current.professionalVisibility),
          visibility(req.body?.locationVisibility, current.locationVisibility),
          visibility(req.body?.activityVisibility, current.activityVisibility),
          req.body?.showParticipation === undefined ? current.showParticipation : req.body.showParticipation === true,
        ],
      );
      res.json(await memberPrivacy(req.auth!.userId));
    } catch (error) { next(error); }
  });

  authed.get("/me/civic", async (req: AuthedRequest, res, next) => {
    try { res.json(await memberCivic(req.auth!.userId)); } catch (error) { next(error); }
  });

  authed.get("/profiles/:id", async (req: AuthedRequest, res, next) => {
    try {
      const profile = await one<{ id: string; display_name: string; city: string | null; experience_band: string; industry: string; bio: string | null; photo_url: string | null }>(
        `SELECT u.id, p.display_name, p.city, p.experience_band, p.industry, p.bio, p.photo_url FROM users u JOIN employee_profiles p ON p.user_id = u.id WHERE u.id = $1 AND u.status = 'Active'`,
        [req.params.id],
      );
      if (!profile) throw new ApiError(404, "Not found", "That profile was not found.", "not_found");
      const privacy = await memberPrivacy(profile.id);
      const own = profile.id === req.auth!.userId;
      const show = (level: string) => own || level !== "only_me";
      const verification = await currentVerification(profile.id);
      res.json({
        id: profile.id,
        displayName: show(privacy.profileVisibility) ? profile.display_name : "Member",
        city: show(privacy.locationVisibility) ? profile.city : null,
        bio: show(privacy.profileVisibility) ? profile.bio : null,
        photoUrl: show(privacy.photoVisibility) ? profile.photo_url : null,
        experienceBand: show(privacy.professionalVisibility) ? camelEnum(profile.experience_band) : null,
        industry: show(privacy.professionalVisibility) ? camelEnum(profile.industry) : null,
        verificationStatus: verification.status,
        verificationMethod: own ? verification.method : null,
        disclaimer: verification.disclaimer,
        activity: show(privacy.activityVisibility) && (own || privacy.showParticipation) ? await memberActivity(profile.id) : null,
      });
    } catch (error) { next(error); }
  });

  authed.get("/me/verification", async (req: AuthedRequest, res, next) => {
    try { res.json(await currentVerification(req.auth!.userId)); } catch (error) { next(error); }
  });

  authed.post("/me/verification/manual", async (req: AuthedRequest, res, next) => {
    try {
      const latest = await one<{ status: string; expires_at: Date | null }>("SELECT status, expires_at FROM employment_verifications WHERE user_id = $1 ORDER BY created_at DESC LIMIT 1", [req.auth!.userId]);
      if (latest?.status === "Pending") throw new ApiError(409, "Check already in progress", "Finish or wait for the current employment check before starting another.", "verification_pending");
      if (latest?.status === "Verified" && latest.expires_at && latest.expires_at > new Date()) throw new ApiError(409, "Check still current", "Your current employment check has not expired.", "verification_current");
      const employer = String(req.body?.employerName ?? "").trim();
      if (employer.length < 2 || employer.length > 120) throw new ApiError(400, "Invalid employer", "Enter an employer name between 2 and 120 characters.", "invalid_employer");
      ensurePublishable(employer);
      const note = req.body?.note ? String(req.body.note).trim() : null;
      if (note) ensurePublishable(note);
      await query(
        `INSERT INTO employment_verifications (id, user_id, method, status, employer_name, note, submitted_at, evidence_purge_at, created_at)
         VALUES ($1, $2, 'ManualReview', 'Pending', $3, $4, now(), now() + interval '90 days', now())`,
        [crypto.randomUUID(), req.auth!.userId, employer, note],
      );
      res.status(202).json({ message: "The check is waiting for review. No identity document is stored." });
    } catch (error) { next(error); }
  });

  authed.get("/me/referrals", async (req: AuthedRequest, res, next) => {
    try {
      res.json(await listMyReferrals(req.auth!.userId));
    } catch (error) { next(error); }
  });

  authed.post("/me/referrals", async (req: AuthedRequest, res, next) => {
    try {
      res.status(201).json(await createInvite(req.auth!.userId, req.body?.inviteeLabel, req.body?.phone));
    } catch (error) { next(error); }
  });

  authed.get("/me/sessions", async (req: AuthedRequest, res, next) => {
    try {
      const rows = await query<{ id: string; client_label: string; created_at: Date; expires_at: Date; revoked_at: Date | null }>("SELECT id, client_label, created_at, expires_at, revoked_at FROM refresh_sessions WHERE user_id = $1 ORDER BY created_at DESC", [req.auth!.userId]);
      res.json(rows.map((row) => ({ id: row.id, clientLabel: row.client_label, createdAt: row.created_at, expiresAt: row.expires_at, current: row.id === req.auth!.sessionId, revoked: row.revoked_at !== null })));
    } catch (error) { next(error); }
  });

  authed.delete("/me/sessions/:id", async (req: AuthedRequest, res, next) => {
    try {
      await query("UPDATE refresh_sessions SET revoked_at = COALESCE(revoked_at, now()) WHERE id = $1 AND user_id = $2", [req.params.id, req.auth!.userId]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.post("/me/deactivate", async (req: AuthedRequest, res, next) => {
    try {
      await query("UPDATE users SET status = 'Deactivated', deactivated_at = now(), updated_at = now() WHERE id = $1", [req.auth!.userId]);
      await query("UPDATE refresh_sessions SET revoked_at = COALESCE(revoked_at, now()) WHERE user_id = $1", [req.auth!.userId]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.post("/me/privacy-requests", async (req: AuthedRequest, res, next) => {
    try {
      const type = String(req.body?.type ?? "").toLowerCase();
      if (type === "deletion") {
        if (String(req.body?.phrase ?? "").trim() !== legal.deletePhrase) throw new ApiError(400, "Confirmation required", "Type delete my account to confirm.", "confirmation_required");
        await deleteAccount(req.auth!.userId);
        return res.status(202).json({ message: "The account has been deleted." });
      }
      if (type !== "access") throw new ApiError(400, "Invalid request", "Type must be access or deletion.", "invalid_request");
      res.json(await exportAccount(req.auth!.userId));
    } catch (error) { next(error); }
  });

  authed.get("/me/export", async (req: AuthedRequest, res, next) => {
    try { res.json(await exportAccount(req.auth!.userId)); } catch (error) { next(error); }
  });

  authed.get("/me/organizing-interest", async (req: AuthedRequest, res, next) => {
    try { res.json(await interestOf(req.auth!.userId)); } catch (error) { next(error); }
  });

  authed.post("/me/organizing-interest", async (req: AuthedRequest, res, next) => {
    try {
      if (req.body?.textVersion !== legal.organizingVersion) throw new ApiError(409, "Consent text changed", "Reload the form and read the current text before continuing.", "consent_version_mismatch");
      const existing = await one("SELECT id FROM organization_interests WHERE user_id = $1 AND status = 'Active'", [req.auth!.userId]);
      if (existing) throw new ApiError(409, "Already recorded", "You already have an active interest record. You can withdraw it without deleting your account.", "interest_exists");
      const consentId = crypto.randomUUID();
      await query(
        `INSERT INTO consent_records (id, user_id, purpose, text_version, text_snapshot, text_hash, granted_at, source)
         VALUES ($1, $2, 'OrganizingInterest', $3, $4, $5, now(), 'mobile')`,
        [consentId, req.auth!.userId, legal.organizingVersion, legal.organizingCheckbox, sha256(legal.organizingCheckbox)],
      );
      await query(
        `INSERT INTO organization_interests (id, user_id, consent_record_id, purpose, status, created_at)
         VALUES ($1, $2, $3, $4, 'Active', now())`,
        [crypto.randomUUID(), req.auth!.userId, consentId, legal.organizingPurpose],
      );
      res.json(await interestOf(req.auth!.userId));
    } catch (error) { next(error); }
  });

  authed.post("/me/organizing-interest/withdraw", async (req: AuthedRequest, res, next) => {
    try {
      const interest = await one<{ id: string; consent_record_id: string }>("SELECT id, consent_record_id FROM organization_interests WHERE user_id = $1 AND status = 'Active'", [req.auth!.userId]);
      if (!interest) throw new ApiError(404, "Nothing to withdraw", "You do not have an active interest record.", "not_found");
      await query("UPDATE organization_interests SET status = 'Withdrawn', withdrawn_at = now() WHERE id = $1", [interest.id]);
      await query("UPDATE consent_records SET withdrawn_at = now() WHERE id = $1", [interest.consent_record_id]);
      res.json(await interestOf(req.auth!.userId));
    } catch (error) { next(error); }
  });

  authed.get("/me/notification-preferences", async (req: AuthedRequest, res, next) => {
    try { res.json(await preferences(req.auth!.userId)); } catch (error) { next(error); }
  });
  authed.put("/me/notification-preferences", async (req: AuthedRequest, res, next) => {
    try {
      await query(
        `UPDATE notification_preferences SET replies_enabled = $2, announcements_enabled = $3, poll_deadlines_enabled = $4, updated_at = now() WHERE user_id = $1`,
        [req.auth!.userId, req.body?.repliesEnabled === true, req.body?.announcementsEnabled === true, req.body?.pollDeadlinesEnabled === true],
      );
      res.json(await preferences(req.auth!.userId));
    } catch (error) { next(error); }
  });

  authed.get("/notifications", async (req: AuthedRequest, res, next) => {
    try {
      const rows = await query<{ id: string; type: string; title: string; body: string; is_read: boolean; created_at: Date; sequence: string }>(
        "SELECT id, type, title, body, is_read, created_at, sequence::text FROM notifications WHERE user_id = $1 ORDER BY sequence DESC LIMIT 20",
        [req.auth!.userId],
      );
      res.json({ items: rows.map((row) => ({ id: row.id, type: camelEnum(row.type), title: row.title, body: row.body, isRead: row.is_read, createdAt: row.created_at })), nextCursor: null });
    } catch (error) { next(error); }
  });

  authed.get("/posts", async (req: AuthedRequest, res, next) => {
    try {
      const category = req.query.category ? parseEnum(String(req.query.category), categories, "invalid_category") : null;
      const scope = String(req.query.scope ?? "forYou");
      if (!["forYou", "following", "mine", "saved", "myState"].includes(scope)) throw new ApiError(400, "Invalid feed", "Choose a feed you can open.", "invalid_feed");
      const rows = await query<PostRow>(
        `SELECT p.id, p.author_id, pr.display_name, pr.photo_url, p.category, p.title, p.body, p.anonymous, p.audience, p.comments_enabled, p.content_warning, p.image_url, p.link_url, p.link_title, p.link_domain, p.post_kind, p.created_at, p.edited_at,
                (SELECT count(*) FROM reactions r WHERE r.target_type = 'Post' AND r.target_id = p.id) AS support_count,
                (SELECT count(*) FROM comments c WHERE c.post_id = p.id AND c.status = 'Published') AS comment_count,
                EXISTS (SELECT 1 FROM reactions r WHERE r.target_type = 'Post' AND r.target_id = p.id AND r.user_id = $2) AS viewer_supported,
                EXISTS (SELECT 1 FROM saved_posts s WHERE s.post_id = p.id AND s.user_id = $2) AS viewer_saved
         FROM posts p JOIN employee_profiles pr ON pr.user_id = p.author_id
         WHERE p.status = 'Published' AND ($1::text IS NULL OR p.category = $1)
           AND (p.audience = 'members' OR p.author_id = $2 OR EXISTS (SELECT 1 FROM member_follows f WHERE f.follower_id = $2 AND f.followee_id = p.author_id))
           AND ($3::text <> 'myState' OR p.state_lgd_code = (SELECT state_lgd_code FROM employee_profiles WHERE user_id = $2))
           AND p.author_id NOT IN (SELECT blocked_user_id FROM user_blocks WHERE blocker_id = $2)
           AND ($3::text <> 'following' OR p.author_id IN (SELECT followee_id FROM member_follows WHERE follower_id = $2))
           AND ($3::text <> 'mine' OR p.author_id = $2)
           AND ($3::text <> 'saved' OR EXISTS (SELECT 1 FROM saved_posts s WHERE s.post_id = p.id AND s.user_id = $2))
         ORDER BY CASE WHEN EXISTS (SELECT 1 FROM topic_follows tf WHERE tf.user_id = $2 AND tf.category = p.category) THEN 0 ELSE 1 END, p.sequence DESC LIMIT 30`,
        [category, req.auth!.userId, scope],
      );
      res.json({ items: rows.map((row) => toPost(row, req.auth!.userId)), nextCursor: null, scope });
    } catch (error) { next(error); }
  });

  authed.post("/posts", async (req: AuthedRequest, res, next) => {
    try {
      limit(`post:${req.auth!.userId}`, 10);
      const category = parseEnum(String(req.body?.category ?? ""), categories, "invalid_category");
      const body = String(req.body?.body ?? "").trim();
      const title = postHeading(String(req.body?.title ?? ""), body);
      if (body.length < 1 || body.length > 5000) throw new ApiError(400, "Invalid post", "Write the post before publishing.", "invalid_post");
      ensurePublishable(title);
      ensurePublishable(body);
      const id = crypto.randomUUID();
      const anonymous = req.body?.anonymous === true;
      const audience = req.body?.audience === "followers" ? "followers" : "members";
      const commentsEnabled = req.body?.commentsEnabled !== false;
      const warning = String(req.body?.contentWarning ?? "").trim().slice(0, 80) || null;
      const stateCode = Number(req.body?.stateLgdCode);
      const stateLgd = Number.isInteger(stateCode) && stateCode > 0 ? stateCode : null;
      if (stateLgd) {
        const state = await one("SELECT lgd_code FROM lgd_states WHERE lgd_code = $1", [stateLgd]);
        if (!state) throw new ApiError(400, "Invalid state", "Choose a state from the list.", "invalid_state");
      }
      const kind = ["post", "question", "discussion", "news"].includes(String(req.body?.kind)) ? String(req.body.kind) : "post";
      const link = await previewLink(String(req.body?.linkUrl ?? ""));
      const image = readPostImage(id, String(req.body?.imageData ?? ""));
      const scheduled = req.body?.scheduledAt ? new Date(String(req.body.scheduledAt)) : null;
      const status = scheduled && scheduled.getTime() > Date.now() + 60_000 ? "Scheduled" : "Published";
      await query(
        `INSERT INTO posts (id, author_id, category, title, body, anonymous, audience, comments_enabled, content_warning, state_lgd_code, image_url, image_bytes, image_type, link_url, link_title, link_domain, post_kind, status, scheduled_at, created_at, updated_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19, now(), now())`,
        [id, req.auth!.userId, category, title, body, anonymous, audience, commentsEnabled, warning, stateLgd, image?.url ?? null, image?.bytes ?? null, image?.type ?? null, link?.url ?? null, link?.title ?? null, link?.domain ?? null, kind, status, status === "Scheduled" ? scheduled : null],
      );
      await notifyMentions(id, req.auth!.userId, body);
      res.json(await loadPost(id, req.auth!.userId));
    } catch (error) { next(error); }
  });

  authed.get("/posts/:id", async (req: AuthedRequest, res, next) => {
    try { res.json(await loadPost(req.params.id, req.auth!.userId)); } catch (error) { next(error); }
  });

  authed.put("/posts/:id", async (req: AuthedRequest, res, next) => {
    try {
      const body = String(req.body?.body ?? "").trim();
      const title = postHeading(String(req.body?.title ?? ""), body);
      const category = req.body?.category ? parseEnum(String(req.body.category), categories, "invalid_category") : null;
      if (body.length < 1 || body.length > 5000) throw new ApiError(400, "Invalid post", "Write the post before publishing.", "invalid_post");
      ensurePublishable(title);
      ensurePublishable(body);
      const updated = await exec(
        "UPDATE posts SET title = $3, body = $4, category = COALESCE($5, category), edited_at = now(), updated_at = now() WHERE id = $1 AND author_id = $2 AND status = 'Published'",
        [req.params.id, req.auth!.userId, title, body, category],
      );
      if (updated === 0) throw new ApiError(404, "Not found", "That post was not found.", "not_found");
      res.json(await loadPost(req.params.id, req.auth!.userId));
    } catch (error) { next(error); }
  });

  authed.delete("/posts/:id", async (req: AuthedRequest, res, next) => {
    try {
      const updated = await exec("UPDATE posts SET status = 'DeletedByAuthor', title = 'Deleted', body = '[deleted]', deleted_at = now() WHERE id = $1 AND author_id = $2", [req.params.id, req.auth!.userId]);
      if (updated === 0) throw new ApiError(404, "Not found", "That post was not found.", "not_found");
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.get("/posts/:id/comments", async (req: AuthedRequest, res, next) => {
    try {
      const rows = await query<{ id: string; post_id: string; author_id: string; display_name: string; body: string; created_at: Date }>(
        `SELECT c.id, c.post_id, c.author_id, p.display_name, c.body, c.created_at FROM comments c JOIN employee_profiles p ON p.user_id = c.author_id
         WHERE c.post_id = $1 AND c.status = 'Published' ORDER BY c.sequence`,
        [req.params.id],
      );
      res.json({ items: rows.map((row) => ({ id: row.id, postId: row.post_id, authorId: row.author_id, authorDisplayName: row.display_name, body: row.body, createdAt: row.created_at, supportCount: 0, viewerSupported: false, isOwn: row.author_id === req.auth!.userId })), nextCursor: null });
    } catch (error) { next(error); }
  });

  authed.post("/posts/:id/comments", async (req: AuthedRequest, res, next) => {
    try {
      const body = String(req.body?.body ?? "").trim();
      if (!body || body.length > 5000) throw new ApiError(400, "Invalid comment", "Write a comment without personal contact details.", "invalid_comment");
      ensurePublishable(body);
      const post = await one<{ comments_enabled: boolean }>("SELECT comments_enabled FROM posts WHERE id = $1 AND status = 'Published'", [req.params.id]);
      if (!post) throw new ApiError(404, "Not found", "That post was not found.", "not_found");
      if (!post.comments_enabled) throw new ApiError(403, "Replies are closed", "The author turned off replies on this post.", "replies_closed");
      const id = crypto.randomUUID();
      await query("INSERT INTO comments (id, post_id, author_id, body, status, created_at, updated_at) VALUES ($1, $2, $3, $4, 'Published', now(), now())", [id, req.params.id, req.auth!.userId, body]);
      await query("INSERT INTO notifications (id, user_id, type, title, body, created_at) SELECT $1, author_id, 'Reply', 'New reply', 'Someone replied to your post.', now() FROM posts WHERE id = $2 AND author_id <> $3", [crypto.randomUUID(), req.params.id, req.auth!.userId]);
      res.json({ id, postId: req.params.id, body });
    } catch (error) { next(error); }
  });

  authed.post("/posts/:id/support", async (req: AuthedRequest, res, next) => {
    try {
      await query("INSERT INTO reactions (id, user_id, target_type, target_id, created_at) VALUES ($1, $2, 'Post', $3, now()) ON CONFLICT DO NOTHING", [crypto.randomUUID(), req.auth!.userId, req.params.id]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.post("/reports", async (req: AuthedRequest, res, next) => {
    try {
      const targetType = parseEnum(String(req.body?.targetType ?? ""), ["Post", "Comment", "User"], "invalid_target");
      const reason = parseEnum(String(req.body?.reason ?? ""), reportReasons, "invalid_reason");
      const details = req.body?.details ? String(req.body.details) : null;
      if (details) ensurePublishable(details);
      const id = crypto.randomUUID();
      await query(
        `INSERT INTO reports (id, reporter_id, target_type, target_id, reason, details, status, appeal_status, created_at)
         VALUES ($1, $2, $3, $4, $5, $6, 'Open', 'None', now())`,
        [id, req.auth!.userId, targetType, req.body?.targetId, reason, details],
      );
      res.json({ id, targetType: camelEnum(targetType), targetId: req.body?.targetId, reason: camelEnum(reason), status: "open", appealStatus: "none", createdAt: new Date().toISOString() });
    } catch (error) { next(error); }
  });

  authed.post("/blocks", async (req: AuthedRequest, res, next) => {
    try {
      await query("INSERT INTO user_blocks (id, blocker_id, blocked_user_id, created_at) VALUES ($1, $2, $3, now()) ON CONFLICT DO NOTHING", [crypto.randomUUID(), req.auth!.userId, req.body?.userId]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.get("/members/search", async (req: AuthedRequest, res, next) => {
    try {
      const q = String(req.query.q ?? "").trim();
      if (q.length < 2) return res.json({ items: [] });
      const rows = await query<{ user_id: string; display_name: string }>(
        `SELECT user_id, display_name FROM employee_profiles
         WHERE display_name ILIKE $1
           AND user_id NOT IN (SELECT blocked_user_id FROM user_blocks WHERE blocker_id = $2)
         ORDER BY display_name LIMIT 8`,
        [`%${q.replace(/[%_]/g, "")}%`, req.auth!.userId],
      );
      res.json({ items: rows.map((row) => ({ id: row.user_id, displayName: row.display_name })) });
    } catch (error) { next(error); }
  });

  authed.post("/links/preview", async (req: AuthedRequest, res, next) => {
    try { res.json(await previewLink(String(req.body?.url ?? ""))); } catch (error) { next(error); }
  });

  authed.get("/me/drafts", async (req: AuthedRequest, res, next) => {
    try {
      const items = await query("SELECT id, title, body, category, anonymous, updated_at FROM post_drafts WHERE user_id = $1 ORDER BY updated_at DESC LIMIT 20", [req.auth!.userId]);
      res.json({ items });
    } catch (error) { next(error); }
  });

  authed.post("/me/drafts", async (req: AuthedRequest, res, next) => {
    try {
      const id = crypto.randomUUID();
      await query(
        "INSERT INTO post_drafts (id, user_id, title, body, category, anonymous) VALUES ($1,$2,$3,$4,$5,$6)",
        [id, req.auth!.userId, String(req.body?.title ?? "").slice(0, 120), String(req.body?.body ?? "").slice(0, 5000), req.body?.category ?? null, req.body?.anonymous === true],
      );
      res.status(201).json({ id });
    } catch (error) { next(error); }
  });

  authed.delete("/me/drafts/:id", async (req: AuthedRequest, res, next) => {
    try {
      await exec("DELETE FROM post_drafts WHERE id = $1 AND user_id = $2", [req.params.id, req.auth!.userId]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.get("/me/topics", async (req: AuthedRequest, res, next) => {
    try {
      const rows = await query<{ category: string }>("SELECT category FROM topic_follows WHERE user_id = $1 ORDER BY category", [req.auth!.userId]);
      res.json({ items: rows.map((row) => camelEnum(row.category)) });
    } catch (error) { next(error); }
  });

  authed.put("/me/topics/:category", async (req: AuthedRequest, res, next) => {
    try {
      const category = parseEnum(req.params.category, categories, "invalid_category");
      await query("INSERT INTO topic_follows (user_id, category) VALUES ($1, $2) ON CONFLICT DO NOTHING", [req.auth!.userId, category]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.delete("/me/topics/:category", async (req: AuthedRequest, res, next) => {
    try {
      const category = parseEnum(req.params.category, categories, "invalid_category");
      await exec("DELETE FROM topic_follows WHERE user_id = $1 AND category = $2", [req.auth!.userId, category]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.get("/polls/formats", async (_req, res, next) => {
    try { res.json({ items: POLL_FORMATS }); } catch (error) { next(error); }
  });

  authed.get("/polls/flags", async (_req, res, next) => {
    try { res.json({ items: await query<{ key: string; enabled: boolean; note: string | null }>("SELECT key, enabled, note FROM poll_feature_flags ORDER BY key") }); } catch (error) { next(error); }
  });

  authed.get("/polls/categories", async (_req, res, next) => {
    try {
      const rows = await query<{ slug: string; name: string; description: string | null }>("SELECT slug, name, description FROM poll_categories WHERE active = true ORDER BY display_order");
      res.json({ items: rows });
    } catch (error) { next(error); }
  });

  authed.post("/polls", async (req: AuthedRequest, res, next) => {
    try {
      limit(`poll:${req.auth!.userId}`, 5);
      const id = await insertConfiguredPoll(req.auth!.userId, req.body ?? {}, false);
      res.status(201).json({ id });
    } catch (error) { next(error); }
  });

  authed.get("/polls", async (req: AuthedRequest, res, next) => {
    try {
      res.json({ items: await listPolls(req.auth!.userId, {
        language: typeof req.query.lang === "string" ? req.query.lang : undefined,
        q: typeof req.query.q === "string" ? req.query.q : undefined,
        scope: typeof req.query.scope === "string" ? req.query.scope : undefined,
        status: typeof req.query.status === "string" ? req.query.status : undefined,
        category: typeof req.query.category === "string" ? req.query.category : undefined,
      }), nextCursor: null });
    } catch (error) { next(error); }
  });

  authed.post("/polls/:id/votes", async (req: AuthedRequest, res, next) => {
    try {
      const poll = await one<{ id: string; status: string; closes_at: Date }>("SELECT id, status, closes_at FROM polls WHERE id = $1", [req.params.id]);
      if (!poll || poll.status !== "Open" || poll.closes_at <= new Date()) throw new ApiError(409, "Poll closed", "This poll is not open.", "poll_closed");
      await assertPollEligibility(req.auth!.userId, req.params.id);
      const answers = Array.isArray(req.body?.answers) ? req.body.answers as PollAnswer[] : null;
      if (!answers) {
        const option = await one("SELECT id FROM poll_options WHERE id = $1 AND poll_id = $2", [req.body?.optionId, req.params.id]);
        if (!option) throw new ApiError(400, "Invalid option", "Choose one of the poll options.", "invalid_option");
      }
      try {
        await query("INSERT INTO poll_eligibilities (id, poll_id, user_id, voted_at) VALUES ($1, $2, $3, now())", [crypto.randomUUID(), req.params.id, req.auth!.userId]);
      } catch (error) {
        const code = typeof error === "object" && error && "code" in error ? String(error.code) : "";
        if (code === "23505") throw new ApiError(409, "Already voted", "You already voted in this poll.", "duplicate_vote");
        throw error;
      }
      const configured = await one<{ config: PollConfig | null; format: string | null }>("SELECT config, format FROM polls WHERE id = $1", [req.params.id]);
      if (configured?.config && configured.format && configured.format !== "SINGLE_CHOICE" && Object.keys(configured.config).length > 0 && configured.config.schemaVersion === 1) {
        const cleaned = validateAnswers(configured.config, answers ?? []);
        for (const answer of cleaned) {
          await query("INSERT INTO poll_answers (id, poll_id, question_key, payload, cast_on) VALUES ($1, $2, $3, $4::jsonb, CURRENT_DATE)", [crypto.randomUUID(), req.params.id, answer.questionKey, JSON.stringify(answer)]);
        }
      } else if (answers && configured?.config?.schemaVersion === 1) {
        const cleaned = validateAnswers(configured.config, answers);
        for (const answer of cleaned) {
          await query("INSERT INTO poll_answers (id, poll_id, question_key, payload, cast_on) VALUES ($1, $2, $3, $4::jsonb, CURRENT_DATE)", [crypto.randomUUID(), req.params.id, answer.questionKey, JSON.stringify(answer)]);
        }
      } else {
        await query("INSERT INTO poll_ballots (id, poll_id, option_id, cast_on) VALUES ($1, $2, $3, CURRENT_DATE)", [crypto.randomUUID(), req.params.id, req.body?.optionId]);
      }
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  const admin = express.Router();
  admin.use(requireAuth);
  admin.get("/me", async (req: AuthedRequest, res, next) => {
    try {
      const profile = await one<{ display_name: string }>("SELECT display_name FROM employee_profiles WHERE user_id = $1", [req.auth!.userId]);
      const roles = (await rolesOf(req.auth!.userId)).map(camelEnum);
      res.json({ userId: req.auth!.userId, displayName: profile?.display_name ?? "Member", roles });
    } catch (error) { next(error); }
  });
  const memberStaff = requireRole(["Administrator", "VerificationReviewer"]);
  admin.get("/members", memberStaff, async (_req, res, next) => {
    try {
      const rows = await query<{
        id: string;
        email: string | null;
        status: string;
        created_at: Date;
        display_name: string | null;
        city: string | null;
        verification_status: string | null;
        roles: string | null;
      }>(
        `SELECT u.id, u.email, u.status, u.created_at, p.display_name, p.city,
                v.status AS verification_status,
                (SELECT string_agg(role, ', ' ORDER BY role) FROM admin_roles r WHERE r.user_id = u.id) AS roles
         FROM users u
         LEFT JOIN employee_profiles p ON p.user_id = u.id
         LEFT JOIN LATERAL (
           SELECT status FROM employment_verifications WHERE user_id = u.id ORDER BY created_at DESC LIMIT 1
         ) v ON true
         WHERE u.status <> 'Deleted'
         ORDER BY u.created_at DESC`,
      );
      const listed = rows.map((row) => ({
        id: row.id,
        email: row.email,
        displayName: row.display_name ?? "Member",
        city: row.city,
        status: camelEnum(row.status),
        verificationStatus: row.verification_status ? camelEnum(row.verification_status) : "unverified",
        roles: row.roles ? row.roles.split(", ").map(camelEnum) : [],
        createdAt: row.created_at,
      }));
      res.json({
        members: listed.filter((row) => row.roles.length === 0),
        employees: listed.filter((row) => row.roles.length > 0),
      });
    } catch (error) { next(error); }
  });
  admin.get("/members/:id", memberStaff, async (req, res, next) => {
    try {
      const user = await one<{ id: string; email: string | null; status: string; created_at: Date }>(
        "SELECT id, email, status, created_at FROM users WHERE id = $1 AND status <> 'Deleted'",
        [req.params.id],
      );
      if (!user) throw new ApiError(404, "Not found", "That member was not found.", "not_found");
      const profile = await one<ProfileLocationRow>(profileLocationSql, [user.id]);
      const verification = await currentVerification(user.id);
      const roles = (await rolesOf(user.id)).map(camelEnum);
      res.json({
        id: user.id,
        email: user.email,
        status: camelEnum(user.status),
        createdAt: user.created_at,
        roles,
        profile: {
          displayName: profile?.display_name ?? "Member",
          city: profile?.city ?? null,
          experienceBand: camelEnum(profile?.experience_band ?? "Unspecified"),
          industry: camelEnum(profile?.industry ?? "Unspecified"),
          location: profileLocation(profile),
        },
        verification,
      });
    } catch (error) { next(error); }
  });
  admin.post("/members/:id/verification", memberStaff, async (req: AuthedRequest, res, next) => {
    try {
      const decision = String(req.body?.decision ?? "");
      const status = decision === "approve" ? "Verified" : decision === "reject" ? "Rejected" : "";
      if (!status) throw new ApiError(400, "Invalid decision", "Choose approve or reject.", "invalid_decision");
      const member = await one<{ id: string }>("SELECT id FROM users WHERE id = $1 AND status <> 'Deleted'", [req.params.id]);
      if (!member) throw new ApiError(404, "Not found", "That member was not found.", "not_found");
      const staff = await one<{ id: string }>("SELECT user_id AS id FROM admin_roles WHERE user_id = $1 LIMIT 1", [member.id]);
      if (staff) throw new ApiError(400, "Not a member", "Staff accounts are listed under employees.", "staff_account");
      const pending = await one<{ id: string }>(
        "SELECT id FROM employment_verifications WHERE user_id = $1 AND status = 'Pending' ORDER BY created_at DESC LIMIT 1",
        [member.id],
      );
      if (pending) {
        await query(
          "UPDATE employment_verifications SET status = $2, reviewed_at = now(), reviewed_by_id = $3, expires_at = CASE WHEN $2 = 'Verified' THEN now() + interval '12 months' ELSE NULL END, evidence_purge_at = now() + interval '90 days' WHERE id = $1",
          [pending.id, status, req.auth!.userId],
        );
      } else {
        await query(
          `INSERT INTO employment_verifications (id, user_id, method, status, note, submitted_at, reviewed_at, reviewed_by_id, expires_at, evidence_purge_at, created_at)
           VALUES ($1, $2, 'ManualReview', $3, 'Reviewed from the member list.', now(), now(), $4, CASE WHEN $3 = 'Verified' THEN now() + interval '12 months' ELSE NULL END, now() + interval '90 days', now())`,
          [crypto.randomUUID(), member.id, status, req.auth!.userId],
        );
      }
      await query(
        "INSERT INTO audit_logs (id, actor_id, action, entity_type, entity_id, created_at) VALUES ($1, $2, 'member_verification_decided', 'user', $3, now())",
        [crypto.randomUUID(), req.auth!.userId, member.id],
      );
      res.sendStatus(204);
    } catch (error) { next(error); }
  });
  admin.get("/verifications", requireRole(["VerificationReviewer"]), async (req, res, next) => {
    try {
      const status = req.query.status ? parseEnum(String(req.query.status), ["Pending", "Verified", "Rejected", "Expired"], "invalid_status") : "Pending";
      const rows = await query<{ id: string; method: string; status: string; email_domain: string | null; employer_name: string | null; created_at: Date }>("SELECT id, method, status, email_domain, employer_name, created_at FROM employment_verifications WHERE status = $1 ORDER BY created_at", [status]);
      res.json(rows.map((row) => ({ id: row.id, method: camelEnum(row.method), status: camelEnum(row.status), emailDomain: row.email_domain, maskedEvidence: row.employer_name ? "employer on file" : null, createdAt: row.created_at })));
    } catch (error) { next(error); }
  });
  admin.post("/verifications/:id/reveal", requireRole(["VerificationReviewer"]), async (req: AuthedRequest, res, next) => {
    try {
      const row = await one<{ employer_name: string | null; work_email: string | null; note: string | null }>("SELECT employer_name, work_email, note FROM employment_verifications WHERE id = $1", [req.params.id]);
      if (!row) throw new ApiError(404, "Not found", "That check was not found.", "not_found");
      await query("INSERT INTO audit_logs (id, actor_id, action, entity_type, entity_id, created_at) VALUES ($1, $2, 'verification_revealed', 'employment_verification', $3, now())", [crypto.randomUUID(), req.auth!.userId, req.params.id]);
      res.json({ evidence: [row.employer_name, row.work_email, row.note].filter(Boolean).join("\n") || "No evidence stored." });
    } catch (error) { next(error); }
  });
  admin.post("/verifications/:id/decision", requireRole(["VerificationReviewer"]), async (req: AuthedRequest, res, next) => {
    try {
      const decision = String(req.body?.decision ?? "");
      const status = decision === "approve" ? "Verified" : decision === "reject" ? "Rejected" : "";
      if (!status) throw new ApiError(400, "Invalid decision", "Choose approve or reject.", "invalid_decision");
      await query("UPDATE employment_verifications SET status = $2, reviewed_at = now(), reviewed_by_id = $3, evidence_purge_at = now() + interval '90 days' WHERE id = $1", [req.params.id, status, req.auth!.userId]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });
  admin.get("/reports", requireRole(["Moderator"]), async (req, res, next) => {
    try {
      const status = req.query.status ? parseEnum(String(req.query.status), ["Open", "Upheld", "Dismissed", "Escalated"], "invalid_status") : "Open";
      const rows = await query<{ id: string; target_type: string; reason: string; status: string; created_at: Date }>("SELECT id, target_type, reason, status, created_at FROM reports WHERE status = $1 ORDER BY created_at", [status]);
      res.json(rows.map((row) => ({ id: row.id, targetType: camelEnum(row.target_type), reason: camelEnum(row.reason), status: camelEnum(row.status), createdAt: row.created_at })));
    } catch (error) { next(error); }
  });
  admin.get("/reports/:id", requireRole(["Moderator"]), async (req: AuthedRequest, res, next) => {
    try {
      const row = await one<{ id: string; target_type: string; target_id: string; reason: string; status: string; details: string | null; created_at: Date }>("SELECT id, target_type, target_id, reason, status, details, created_at FROM reports WHERE id = $1", [req.params.id]);
      if (!row) throw new ApiError(404, "Not found", "That report was not found.", "not_found");
      const contentRow = row.target_type === "Post"
        ? await one<{ title: string; body: string; status: string }>("SELECT title, body, status FROM posts WHERE id = $1", [row.target_id])
        : row.target_type === "Comment"
          ? await one<{ title: string | null; body: string; status: string }>("SELECT NULL::text AS title, body, status FROM comments WHERE id = $1", [row.target_id])
          : undefined;
      const content = contentRow ? [contentRow.title, contentRow.body].filter(Boolean).join("\n") : null;
      await query("INSERT INTO audit_logs (id, actor_id, action, entity_type, entity_id, created_at) VALUES ($1, $2, 'report_opened', 'report', $3, now())", [crypto.randomUUID(), req.auth!.userId, row.id]);
      res.json({ summary: { id: row.id, targetType: camelEnum(row.target_type), reason: camelEnum(row.reason), status: camelEnum(row.status), createdAt: row.created_at }, details: row.details, content, contentStatus: contentRow ? camelEnum(contentRow.status) : null });
    } catch (error) { next(error); }
  });
  admin.post("/reports/:id/decision", requireRole(["Moderator"]), async (req: AuthedRequest, res, next) => {
    try {
      const decision = String(req.body?.decision ?? "");
      const status = decision === "remove" ? "Upheld" : decision === "dismiss" ? "Dismissed" : decision === "escalate" ? "Escalated" : "";
      if (!status) throw new ApiError(400, "Invalid decision", "Choose remove, dismiss, or escalate.", "invalid_decision");
      const report = await one<{ status: string; target_type: string; target_id: string }>("SELECT status, target_type, target_id FROM reports WHERE id = $1", [req.params.id]);
      if (!report) throw new ApiError(404, "Not found", "That report was not found.", "not_found");
      if ((status === "Escalated" || status === "Upheld") && report.status === "Escalated") {
        const roles = await rolesOf(req.auth!.userId);
        if (!roles.includes("Administrator")) throw new ApiError(403, "Not allowed", "An administrator decides escalated reports.", "forbidden");
      }
      if (status === "Upheld" && report.target_type === "Post") await query("UPDATE posts SET status = 'Removed', updated_at = now() WHERE id = $1 AND status = 'Published'", [report.target_id]);
      if (status === "Upheld" && report.target_type === "Comment") await query("UPDATE comments SET status = 'Removed', updated_at = now() WHERE id = $1 AND status = 'Published'", [report.target_id]);
      await query("UPDATE reports SET status = $2, resolved_at = CASE WHEN $2 = 'Escalated' THEN NULL ELSE now() END, resolved_by_id = $3 WHERE id = $1", [req.params.id, status, req.auth!.userId]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });
  admin.get("/analytics", requireRole(["Administrator"], true), async (_req, res, next) => {
    try {
      const accounts = await one<{ count: string }>("SELECT count(*)::text AS count FROM users WHERE status = 'Active'");
      const interests = await one<{ count: string }>("SELECT count(*)::text AS count FROM organization_interests WHERE status = 'Active'");
      const posts = await query<{ category: string; count: string }>("SELECT category, count(*)::text AS count FROM posts WHERE status = 'Published' GROUP BY category");
      const checks = await query<{ status: string; count: string }>("SELECT status, count(*)::text AS count FROM employment_verifications GROUP BY status");
      const visiblePosts = posts.filter((row) => Number(row.count) >= legal.minPollCohort);
      const visibleChecks = checks.filter((row) => Number(row.count) >= legal.minPollCohort);
      const accountCount = Number(accounts?.count ?? 0);
      const interestCount = Number(interests?.count ?? 0);
      res.json({
        generatedAt: new Date().toISOString(),
        minCohort: legal.minPollCohort,
        activeAccounts: accountCount >= legal.minPollCohort ? accountCount : null,
        activeOrganizingInterests: interestCount >= legal.minPollCohort ? interestCount : null,
        postsByCategory: visiblePosts.map((row) => ({ key: camelEnum(row.category), count: Number(row.count) })),
        verificationsByStatus: visibleChecks.map((row) => ({ key: camelEnum(row.status), count: Number(row.count) })),
        omittedBuckets: (posts.length - visiblePosts.length) + (checks.length - visibleChecks.length),
      });
    } catch (error) { next(error); }
  });
  const locationStaff = requireRole(["Administrator", "Moderator", "VerificationReviewer"]);
  function locationCode(value: unknown): number | undefined {
    if (value === undefined || value === "") return undefined;
    const parsed = Number(value);
    if (!Number.isInteger(parsed) || parsed < 1) throw new ApiError(400, "Invalid code", "Choose a location from the list.", "invalid_code");
    return parsed;
  }

  admin.get("/locations/states", locationStaff, async (_req, res, next) => {
    try {
      const rows = await query<{ lgd_code: number; name_en: string; name_local: string; kind: string; census_2001_code: string | null; census_2011_code: string | null; district_count: number }>(
        `SELECT s.lgd_code, s.name_en, s.name_local, s.kind, s.census_2001_code, s.census_2011_code, count(d.lgd_code)::int AS district_count
         FROM lgd_states s
         LEFT JOIN lgd_districts d ON d.state_lgd_code = s.lgd_code
         GROUP BY s.lgd_code
         ORDER BY s.sort_order`,
      );
      res.json(rows.map((row) => ({
        lgdCode: row.lgd_code,
        nameEn: row.name_en,
        nameLocal: row.name_local,
        kind: row.kind,
        census2001Code: row.census_2001_code,
        census2011Code: row.census_2011_code,
        districtCount: row.district_count,
      })));
    } catch (error) { next(error); }
  });

  admin.get("/locations/districts", locationStaff, async (req, res, next) => {
    try {
      const stateCode = locationCode(req.query.stateCode);
      if (!stateCode) throw new ApiError(400, "Invalid code", "Choose a state.", "invalid_code");
      const rows = await query<{ lgd_code: number; name_en: string; name_local: string | null; short_name: string | null; pesa_status: string | null; sub_district_count: number }>(
        `SELECT d.lgd_code, d.name_en, d.name_local, d.short_name, d.pesa_status, count(sd.lgd_code)::int AS sub_district_count
         FROM lgd_districts d
         LEFT JOIN lgd_sub_districts sd ON sd.district_lgd_code = d.lgd_code
         WHERE d.state_lgd_code = $1
         GROUP BY d.lgd_code
         ORDER BY d.name_en`,
        [stateCode],
      );
      res.json(rows.map((row) => ({
        lgdCode: row.lgd_code,
        nameEn: row.name_en,
        nameLocal: row.name_local,
        shortName: row.short_name,
        pesaStatus: row.pesa_status,
        subDistrictCount: row.sub_district_count,
      })));
    } catch (error) { next(error); }
  });

  admin.get("/locations/sub-districts", locationStaff, async (req, res, next) => {
    try {
      const districtCode = locationCode(req.query.districtCode);
      if (!districtCode) throw new ApiError(400, "Invalid code", "Choose a district.", "invalid_code");
      const rows = await query<{ lgd_code: number; name_en: string; village_count: number }>(
        `SELECT sd.lgd_code, sd.name_en, count(v.lgd_code)::int AS village_count
         FROM lgd_sub_districts sd
         LEFT JOIN lgd_villages v ON v.sub_district_lgd_code = sd.lgd_code
         WHERE sd.district_lgd_code = $1
         GROUP BY sd.lgd_code
         ORDER BY sd.name_en`,
        [districtCode],
      );
      res.json(rows.map((row) => ({ lgdCode: row.lgd_code, nameEn: row.name_en, villageCount: row.village_count })));
    } catch (error) { next(error); }
  });

  admin.get("/locations/villages", locationStaff, async (req, res, next) => {
    try {
      const subDistrictCode = locationCode(req.query.subDistrictCode);
      if (!subDistrictCode) throw new ApiError(400, "Invalid code", "Choose a sub-district.", "invalid_code");
      const limit = Math.min(100, Math.max(1, Number(req.query.limit ?? 50) || 50));
      const offset = Math.max(0, Number(req.query.offset ?? 0) || 0);
      const rawQuery = String(req.query.q ?? "").trim().slice(0, 80);
      const pattern = rawQuery ? `%${rawQuery.replace(/[\\%_]/g, "\\$&")}%` : null;
      const total = await one<{ total: number }>(
        "SELECT count(*)::int AS total FROM lgd_villages WHERE sub_district_lgd_code = $1 AND ($2::text IS NULL OR name_en ILIKE $2 ESCAPE '\\')",
        [subDistrictCode, pattern],
      );
      const rows = await query<{ lgd_code: number; name_en: string }>(
        `SELECT lgd_code, name_en FROM lgd_villages
         WHERE sub_district_lgd_code = $1 AND ($2::text IS NULL OR name_en ILIKE $2 ESCAPE '\\')
         ORDER BY name_en, lgd_code
         LIMIT $3 OFFSET $4`,
        [subDistrictCode, pattern, limit, offset],
      );
      res.json({
        total: total?.total ?? 0,
        limit,
        offset,
        items: rows.map((row) => ({ lgdCode: row.lgd_code, nameEn: row.name_en })),
      });
    } catch (error) { next(error); }
  });

  const electionStaff = requireRole(["Administrator", "Moderator", "VerificationReviewer"]);
  const electionSectionLabels: Record<string, string> = {
    LOK_SABHA: "Lok Sabha",
    STATE_ASSEMBLY: "State assembly",
    BYE_ELECTION: "Bye election",
    FORMER_STATE: "Former state",
    REFERENCE: "Reference",
  };
  function electionSection(value: unknown): string | null {
    const section = String(value ?? "");
    if (!section) return null;
    if (!electionSectionLabels[section]) throw new ApiError(400, "Invalid section", "Choose an election from the list.", "invalid_section");
    return section;
  }

  const logoAdmin = requireRole(["Administrator"], true);

  admin.put("/app-settings", logoAdmin, async (req, res, next) => {
    try {
      const current = await loadAppSettings();
      const appName = String(req.body?.appName ?? current.app_name).trim().slice(0, 80);
      const tagline = String(req.body?.tagline ?? current.tagline).trim().slice(0, 160);
      const supportEmail = String(req.body?.supportEmail ?? current.support_email ?? "").trim().slice(0, 160);
      const websiteUrl = String(req.body?.websiteUrl ?? current.website_url ?? "").trim().slice(0, 300);
      const googleClientIds = assertGoogleClientIds(String(req.body?.googleClientIds ?? current.google_client_ids ?? ""));
      const linkedInClientId = String(req.body?.linkedInClientId ?? current.linkedin_client_id ?? "").trim().slice(0, 120);
      const linkedInRedirectUri = String(req.body?.linkedInRedirectUri ?? current.linkedin_redirect_uri ?? "").trim().slice(0, 300);
      const incomingLinkedInSecret = String(req.body?.linkedInClientSecret ?? "").trim();
      const linkedInClientSecret = incomingLinkedInSecret || current.linkedin_client_secret || "";
      const incomingMsg91Key = String(req.body?.msg91AuthKey ?? "").trim();
      const msg91AuthKey = incomingMsg91Key || current.msg91_auth_key || "";
      const msg91TemplateId = String(req.body?.msg91TemplateId ?? current.msg91_template_id ?? "").trim().slice(0, 80);
      if (appName.length < 2) throw new ApiError(400, "Invalid name", "Enter an application name.", "invalid_name");
      if (supportEmail && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(supportEmail)) throw new ApiError(400, "Invalid email", "Enter a valid support email.", "invalid_email");
      if (websiteUrl && !/^https?:\/\//.test(websiteUrl)) throw new ApiError(400, "Invalid website", "Website must start with http:// or https://.", "invalid_website");
      const logoUpload = saveBrandingImage(req.body?.logoDataBase64, req.body?.logoContentType, "logo");
      const iconUpload = saveBrandingImage(req.body?.iconDataBase64, req.body?.iconContentType, "icon");
      const logoUrl = logoUpload ?? (String(req.body?.logoUrl ?? current.logo_url ?? "").trim() || null);
      const iconUrl = iconUpload ?? (String(req.body?.iconUrl ?? current.icon_url ?? "").trim() || null);
      const colors = req.body?.colors ?? {};
      const saved = {
        appName,
        tagline,
        logoUrl,
        iconUrl,
        primary: hexColor(colors.primary ?? current.primary_color, "Primary"),
        accent: hexColor(colors.accent ?? current.accent_color, "Accent"),
        background: hexColor(colors.background ?? current.background_color, "Background"),
        surface: hexColor(colors.surface ?? current.surface_color, "Surface"),
        text: hexColor(colors.text ?? current.text_color, "Text"),
        subtle: hexColor(colors.subtle ?? current.subtle_color, "Muted text"),
        muted: hexColor(colors.muted ?? current.muted_color, "Muted surface"),
        border: hexColor(colors.border ?? current.border_color, "Border"),
        supportEmail,
        websiteUrl,
        googleClientIds,
        linkedInClientId,
        linkedInClientSecret,
        linkedInRedirectUri,
        msg91AuthKey,
        msg91TemplateId,
      };
      await query(
        `INSERT INTO app_settings (
           id, app_name, tagline, logo_url, icon_url, primary_color, accent_color, background_color, surface_color, text_color,
           support_email, website_url, subtle_color, muted_color, border_color,
           google_client_ids, linkedin_client_id, linkedin_client_secret, linkedin_redirect_uri, msg91_auth_key, msg91_template_id, updated_at
         ) VALUES ('default', $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17, $18, $19, $20, now())
         ON CONFLICT (id) DO UPDATE SET
           app_name = EXCLUDED.app_name,
           tagline = EXCLUDED.tagline,
           logo_url = EXCLUDED.logo_url,
           icon_url = EXCLUDED.icon_url,
           primary_color = EXCLUDED.primary_color,
           accent_color = EXCLUDED.accent_color,
           background_color = EXCLUDED.background_color,
           surface_color = EXCLUDED.surface_color,
           text_color = EXCLUDED.text_color,
           support_email = EXCLUDED.support_email,
           website_url = EXCLUDED.website_url,
           subtle_color = EXCLUDED.subtle_color,
           muted_color = EXCLUDED.muted_color,
           border_color = EXCLUDED.border_color,
           google_client_ids = EXCLUDED.google_client_ids,
           linkedin_client_id = EXCLUDED.linkedin_client_id,
           linkedin_client_secret = EXCLUDED.linkedin_client_secret,
           linkedin_redirect_uri = EXCLUDED.linkedin_redirect_uri,
           msg91_auth_key = EXCLUDED.msg91_auth_key,
           msg91_template_id = EXCLUDED.msg91_template_id,
           updated_at = now()`,
        [saved.appName, saved.tagline, saved.logoUrl, saved.iconUrl, saved.primary, saved.accent, saved.background, saved.surface, saved.text, saved.supportEmail, saved.websiteUrl, saved.subtle, saved.muted, saved.border, saved.googleClientIds, saved.linkedInClientId, saved.linkedInClientSecret, saved.linkedInRedirectUri, saved.msg91AuthKey, saved.msg91TemplateId],
      );
      res.json(presentSettings(await loadAppSettings()));
    } catch (error) { next(error); }
  });

  admin.get("/referrals", logoAdmin, async (_req, res, next) => {
    try {
      res.json({ items: await listAdminReferrals() });
    } catch (error) { next(error); }
  });

  admin.get("/tax-rules", logoAdmin, async (_req, res, next) => {
    try {
      res.json({ items: await listTaxRules(false) });
    } catch (error) { next(error); }
  });

  admin.post("/tax-rules", logoAdmin, async (req, res, next) => {
    try {
      res.status(201).json(await createTaxRule(req.body ?? {}));
    } catch (error) { next(error); }
  });

  admin.put("/tax-rules/:id", logoAdmin, async (req, res, next) => {
    try {
      res.json(await updateTaxRule(req.params.id, req.body ?? {}));
    } catch (error) { next(error); }
  });

  admin.post("/tax-rules/:id/publish", logoAdmin, async (req, res, next) => {
    try {
      res.json(await publishTaxRule(req.params.id));
    } catch (error) { next(error); }
  });

  admin.get("/portal-logos", logoAdmin, async (_req, res, next) => {
    try {
      const rows = await query<{ id: string; title: string; alt_text: string; link_url: string; stored_name: string; sort_order: number }>(
        "SELECT id, title, alt_text, link_url, stored_name, sort_order FROM portal_logos ORDER BY sort_order, created_at",
      );
      res.json({
        items: rows.map((row) => ({
          id: row.id,
          title: row.title,
          altText: row.alt_text,
          linkUrl: row.link_url,
          imageUrl: `/portal-logos/${row.stored_name}`,
          sortOrder: row.sort_order,
        })),
      });
    } catch (error) { next(error); }
  });

  admin.post("/portal-logos", logoAdmin, async (req, res, next) => {
    try {
      const title = String(req.body?.title ?? "").trim().slice(0, 80);
      const altText = String(req.body?.altText ?? "").trim().slice(0, 160);
      const linkUrl = String(req.body?.linkUrl ?? "").trim();
      const contentType = String(req.body?.contentType ?? "");
      const raw = String(req.body?.dataBase64 ?? "");
      if (title.length < 2) throw new ApiError(400, "Invalid title", "Enter a title for the logo.", "invalid_title");
      if (!altText) throw new ApiError(400, "Invalid description", "Enter the text a screen reader should use.", "invalid_alt");
      let parsed: URL;
      try {
        parsed = new URL(linkUrl);
      } catch {
        throw new ApiError(400, "Invalid link", "Enter a full https link.", "invalid_link");
      }
      if (parsed.protocol !== "https:" && parsed.protocol !== "http:") throw new ApiError(400, "Invalid link", "Enter a full https link.", "invalid_link");
      const allowed = new Map([["image/png", "png"], ["image/jpeg", "jpg"], ["image/webp", "webp"], ["image/gif", "gif"]]);
      const extension = allowed.get(contentType);
      if (!extension) throw new ApiError(400, "Invalid image", "Upload a PNG, JPEG, WebP, or GIF.", "invalid_image");
      const bytes = Buffer.from(raw, "base64");
      if (bytes.length < 32 || bytes.length > 1_500_000) throw new ApiError(400, "Invalid image", "Use an image under 1.5 MB.", "invalid_image");
      const id = crypto.randomUUID();
      const storedName = `${id}.${extension}`;
      fs.writeFileSync(path.join(logoDir, storedName), bytes);
      const checked = logoImage(storedName);
      if (!checked || checked.contentType !== contentType) {
        fs.rmSync(path.join(logoDir, storedName), { force: true });
        throw new ApiError(400, "Invalid image", "That file is not a PNG, JPEG, WebP, or GIF.", "invalid_image");
      }
      const nextOrder = await one<{ sort_order: number }>("SELECT coalesce(max(sort_order), 0) + 1 AS sort_order FROM portal_logos");
      await query(
        `INSERT INTO portal_logos (id, title, alt_text, link_url, stored_name, content_type, sort_order)
         VALUES ($1, $2, $3, $4, $5, $6, $7)`,
        [id, title, altText, parsed.toString(), storedName, contentType, nextOrder?.sort_order ?? 1],
      );
      res.status(201).json({ id, title, altText, linkUrl: parsed.toString(), imageUrl: `/portal-logos/${storedName}` });
    } catch (error) { next(error); }
  });

  admin.delete("/portal-logos/:id", logoAdmin, async (req, res, next) => {
    try {
      const row = await one<{ stored_name: string }>("DELETE FROM portal_logos WHERE id = $1 RETURNING stored_name", [req.params.id]);
      if (!row) throw new ApiError(404, "Not found", "That logo is no longer listed.", "not_found");
      fs.rmSync(path.join(logoDir, path.basename(row.stored_name)), { force: true });
      res.status(204).end();
    } catch (error) { next(error); }
  });

  admin.get("/income-tax/snapshots", electionStaff, async (_req, res, next) => {
    try {
      const rows = await query<{ calendar_year: number; month_label: string; fetched_at: string; statistic_rows: number; state_filings: number }>(
        `SELECT s.calendar_year, s.month_label, s.fetched_at,
                (SELECT count(*)::int FROM income_tax_statistic_rows r WHERE r.snapshot_id = s.id) AS statistic_rows,
                (SELECT count(*)::int FROM income_tax_state_filings f WHERE f.snapshot_id = s.id) AS state_filings
         FROM income_tax_snapshots s
         ORDER BY s.calendar_year DESC,
           array_position(ARRAY['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'], s.month_label) DESC`,
      );
      res.json({
        items: rows.map((row) => ({
          year: row.calendar_year,
          month: row.month_label,
          fetchedAt: row.fetched_at,
          statisticRows: row.statistic_rows,
          stateFilings: row.state_filings,
        })),
      });
    } catch (error) { next(error); }
  });

  admin.get("/income-tax/snapshots/:year/:month", electionStaff, async (req, res, next) => {
    try {
      const year = Number(req.params.year);
      const month = String(req.params.month ?? "");
      const snapshot = await one<{ id: string; source_url: string; fetched_at: string }>(
        `SELECT id, source_url, fetched_at FROM income_tax_snapshots WHERE calendar_year = $1 AND month_label = $2 AND is_history = false`,
        [year, month],
      );
      if (!snapshot) throw new ApiError(404, "Not found", "That month is not stored.", "not_found");
      const rows = await query<{ tab_caption: string; table_caption: string; header_name: string; values: unknown }>(
        `SELECT tab_caption, table_caption, header_name, values
         FROM income_tax_statistic_rows
         WHERE snapshot_id = $1
         ORDER BY tab_caption, table_caption, row_order`,
        [snapshot.id],
      );
      const tabs: { caption: string; tables: { caption: string; rows: { label: string; values: string[] }[] }[] }[] = [];
      for (const row of rows) {
        let tab = tabs.find((item) => item.caption === row.tab_caption);
        if (!tab) {
          tab = { caption: row.tab_caption, tables: [] };
          tabs.push(tab);
        }
        let table = tab.tables.find((item) => item.caption === row.table_caption);
        if (!table) {
          table = { caption: row.table_caption, rows: [] };
          tab.tables.push(table);
        }
        table.rows.push({ label: row.header_name, values: Array.isArray(row.values) ? row.values.map(String) : [] });
      }
      res.json({ year, month, sourceUrl: snapshot.source_url, fetchedAt: snapshot.fetched_at, tabs });
    } catch (error) { next(error); }
  });

  admin.get("/scheme-links", electionStaff, async (_req, res, next) => {
    try {
      const catalog = await one<{ source_url: string }>("SELECT source_url FROM scheme_catalogs WHERE id = 'myscheme'");
      const rows = await query<{
        lgd_code: number;
        name_en: string;
        kind: string;
        source_name: string | null;
        scheme_kind: string | null;
        scheme_url: string | null;
        schemes: unknown;
      }>(
        `SELECT s.lgd_code, s.name_en, s.kind, l.source_name, l.kind AS scheme_kind, l.scheme_url, l.schemes
         FROM lgd_states s
         LEFT JOIN state_scheme_links l ON l.state_lgd_code = s.lgd_code
         ORDER BY s.sort_order`,
      );
      res.json({
        sourceUrl: catalog?.source_url ?? "https://www.myscheme.gov.in/search/state/all-states",
        items: rows.map((row) => ({
          lgdCode: row.lgd_code,
          stateName: row.name_en,
          stateKind: row.kind,
          sourceName: row.source_name,
          schemeKind: row.scheme_kind,
          schemeUrl: row.scheme_url,
          schemes: Array.isArray(row.schemes) ? row.schemes : [],
        })),
      });
    } catch (error) { next(error); }
  });

  admin.get("/affidavits/summary", electionStaff, async (_req, res, next) => {
    try {
      const row = await one<{
        nominations: number;
        accepted: number;
        rejected: number;
        withdrawn: number;
        elections: number;
      }>(
        `SELECT count(*)::int AS nominations,
                count(*) FILTER (WHERE n.status = 'Accepted')::int AS accepted,
                count(*) FILTER (WHERE n.status = 'Rejected')::int AS rejected,
                count(*) FILTER (WHERE n.status = 'Withdrawn')::int AS withdrawn,
                count(DISTINCT e.id)::int AS elections
         FROM eci.nominations n
         JOIN eci.election_segments es ON es.id = n.segment_id
         JOIN eci.elections e ON e.id = es.election_id`,
      );
      res.json(row ?? { nominations: 0, accepted: 0, rejected: 0, withdrawn: 0, elections: 0 });
    } catch (error) { next(error); }
  });

  admin.get("/affidavits/filters", electionStaff, async (_req, res, next) => {
    try {
      const elections = await query<{ id: number; name: string; year: number }>(
        "SELECT id, name, year FROM eci.elections ORDER BY year DESC, name",
      );
      const states = await query<{ name: string }>("SELECT name FROM eci.states ORDER BY name");
      res.json({ elections, states: states.map((row) => row.name) });
    } catch (error) { next(error); }
  });

  admin.get("/affidavits", electionStaff, async (req, res, next) => {
    try {
      const electionId = Number(req.query.electionId);
      const state = String(req.query.state ?? "").trim() || null;
      const status = ["Accepted", "Rejected", "Withdrawn"].includes(String(req.query.status))
        ? String(req.query.status)
        : null;
      const rawSearch = String(req.query.q ?? "").trim().slice(0, 120);
      const search = rawSearch ? `%${rawSearch.replace(/[\\%_]/g, "\\$&")}%` : null;
      const pageSize = Math.min(100, Math.max(1, Number(req.query.pageSize ?? 25) || 25));
      const page = Math.max(1, Number(req.query.page ?? 1) || 1);
      const filters = [Number.isInteger(electionId) && electionId > 0 ? electionId : null, state, status, search];
      const where = `($1::int IS NULL OR e.id = $1)
        AND ($2::text IS NULL OR s.name = $2)
        AND ($3::text IS NULL OR n.status = $3)
        AND ($4::text IS NULL OR n.name ILIKE $4)`;
      const from = `FROM eci.nominations n
        JOIN eci.election_segments es ON es.id = n.segment_id
        JOIN eci.elections e ON e.id = es.election_id
        JOIN eci.parties p ON p.id = n.party_id
        JOIN eci.constituencies c ON c.id = n.constituency_id
        JOIN eci.states s ON s.id = c.state_id`;
      const total = await one<{ n: number }>(`SELECT count(*)::int AS n ${from} WHERE ${where}`, filters);
      const items = await query<{
        id: string;
        name: string;
        party: string;
        status: string;
        state: string;
        constituency: string;
        election: string;
        house: string;
        poll_kind: string;
        year: number;
        photo_url: string | null;
        profile_url: string;
      }>(
        `SELECT n.id::text AS id, n.name, p.name AS party, n.status, s.name AS state, c.name AS constituency,
                e.name AS election, es.house, es.poll_kind, e.year, n.photo_url, n.profile_url
         ${from}
         WHERE ${where}
         ORDER BY e.year DESC, e.name, s.name, c.name, n.name
         LIMIT ${pageSize} OFFSET ${(page - 1) * pageSize}`,
        filters,
      );
      const count = total?.n ?? 0;
      res.json({
        items: items.map((row) => ({
          id: row.id,
          name: row.name,
          party: row.party,
          status: row.status,
          state: row.state,
          constituency: row.constituency,
          election: row.election,
          house: row.house,
          pollKind: row.poll_kind,
          year: row.year,
          photoUrl: row.photo_url,
          profileUrl: row.profile_url,
        })),
        total: count,
        page,
        pageCount: Math.max(1, Math.ceil(count / pageSize)),
      });
    } catch (error) { next(error); }
  });

  admin.get("/election-reports", electionStaff, async (req, res, next) => {
    try {
      const section = electionSection(req.query.section);
      const jurisdiction = String(req.query.jurisdiction ?? "").trim() || null;
      const rawSearch = String(req.query.search ?? "").trim().slice(0, 80);
      const search = rawSearch ? `%${rawSearch.replace(/[\\%_]/g, "\\$&")}%` : null;
      const pageSize = Math.min(100, Math.max(1, Number(req.query.pageSize ?? 50) || 50));
      const page = Math.max(1, Number(req.query.page ?? 1) || 1);
      const filters = [section, jurisdiction, search];
      const where = `r.deleted_at IS NULL
        AND ($1::text IS NULL OR r.section = $1)
        AND ($2::text IS NULL OR r.jurisdiction = $2 OR s.name = $2)
        AND ($3::text IS NULL OR r.label ILIKE $3 ESCAPE '\\' OR r.jurisdiction ILIKE $3 ESCAPE '\\' OR r.page_heading ILIKE $3 ESCAPE '\\')`;
      const total = await one<{ total: number }>(
        `SELECT count(*)::int AS total
         FROM election_statistical_reports r
         LEFT JOIN election_states s ON s.id = r.state_id AND s.deleted_at IS NULL
         WHERE ${where}`,
        filters,
      );
      const rows = await query<{
        id: string;
        section: string;
        jurisdiction: string | null;
        state_name: string | null;
        label: string;
        url: string | null;
        source_url: string;
        page_heading: string | null;
        file_count: number;
      }>(
        `SELECT r.id, r.section, r.jurisdiction, s.name AS state_name, r.label, r.url, r.source_url, r.page_heading,
                (SELECT count(*)::int FROM election_statistical_report_files f WHERE f.report_id = r.id AND f.deleted_at IS NULL) AS file_count
         FROM election_statistical_reports r
         LEFT JOIN election_states s ON s.id = r.state_id AND s.deleted_at IS NULL
         WHERE ${where}
         ORDER BY r.section, r.sort_order
         LIMIT $4 OFFSET $5`,
        [...filters, pageSize, (page - 1) * pageSize],
      );
      const sections = await query<{ section: string; count: number }>(
        "SELECT section, count(*)::int AS count FROM election_statistical_reports WHERE deleted_at IS NULL GROUP BY section",
      );
      const jurisdictions = await query<{ jurisdiction: string }>(
        "SELECT DISTINCT jurisdiction FROM election_statistical_reports WHERE deleted_at IS NULL AND jurisdiction IS NOT NULL ORDER BY jurisdiction",
      );
      const countBySection = new Map(sections.map((row) => [row.section, row.count]));
      const totalCount = total?.total ?? 0;
      res.json({
        items: rows.map((row) => ({
          id: row.id,
          section: row.section,
          sectionLabel: electionSectionLabels[row.section] ?? row.section,
          jurisdiction: row.jurisdiction,
          stateName: row.state_name ?? row.jurisdiction,
          label: row.label,
          url: row.url,
          sourceUrl: row.source_url,
          pageHeading: row.page_heading,
          fileCount: row.file_count,
        })),
        total: totalCount,
        page,
        pageSize,
        pageCount: Math.max(1, Math.ceil(totalCount / pageSize)),
        sections: Object.keys(electionSectionLabels).map((key) => ({
          section: key,
          label: electionSectionLabels[key],
          count: countBySection.get(key) ?? 0,
        })),
        jurisdictions: jurisdictions.map((row) => row.jurisdiction),
      });
    } catch (error) { next(error); }
  });

  admin.get("/election-reports/states", electionStaff, async (_req, res, next) => {
    try {
      const rows = await query<{ id: string; name: string; slug: string; report_count: number; file_count: number }>(
        `SELECT s.id, s.name, s.slug,
                count(DISTINCT r.id)::int AS report_count,
                count(DISTINCT f.id)::int AS file_count
         FROM election_states s
         LEFT JOIN election_statistical_reports r ON r.state_id = s.id AND r.deleted_at IS NULL
         LEFT JOIN election_statistical_report_files f ON f.state_id = s.id AND f.deleted_at IS NULL
         WHERE s.deleted_at IS NULL
         GROUP BY s.id
         ORDER BY s.name`,
      );
      res.json(rows.map((row) => ({
        id: row.id,
        name: row.name,
        slug: row.slug,
        reportCount: row.report_count,
        fileCount: row.file_count,
      })));
    } catch (error) { next(error); }
  });

  admin.get("/election-reports/:id", electionStaff, async (req, res, next) => {
    try {
      if (!/^[0-9a-f-]{36}$/i.test(req.params.id)) throw new ApiError(404, "Not found", "That report was not found.", "not_found");
      const row = await one<{
        id: string;
        section: string;
        jurisdiction: string | null;
        state_name: string | null;
        page_heading: string | null;
        label: string;
        url: string | null;
        source_url: string;
      }>(
        `SELECT r.id, r.section, r.jurisdiction, s.name AS state_name, r.page_heading, r.label, r.url, r.source_url
         FROM election_statistical_reports r
         LEFT JOIN election_states s ON s.id = r.state_id AND s.deleted_at IS NULL
         WHERE r.id = $1 AND r.deleted_at IS NULL`,
        [req.params.id],
      );
      if (!row) throw new ApiError(404, "Not found", "That report was not found.", "not_found");
      const files = await query<{
        id: string;
        title: string;
        page_heading: string;
        state_name: string | null;
        pdf_url: string | null;
        pdf_size: string | null;
        xlsx_url: string | null;
        xlsx_size: string | null;
        sheet_count: number;
        row_count: number;
      }>(
        `SELECT f.id, f.title, f.page_heading, s.name AS state_name, f.pdf_url, f.pdf_size, f.xlsx_url, f.xlsx_size,
                (SELECT count(*)::int FROM election_workbook_sheets w WHERE w.report_file_id = f.id) AS sheet_count,
                (SELECT coalesce(sum(w.row_count), 0)::int FROM election_workbook_sheets w WHERE w.report_file_id = f.id) AS row_count
         FROM election_statistical_report_files f
         LEFT JOIN election_states s ON s.id = f.state_id AND s.deleted_at IS NULL
         WHERE f.report_id = $1 AND f.deleted_at IS NULL
         ORDER BY f.sort_order`,
        [row.id],
      );
      res.json({
        id: row.id,
        section: row.section,
        sectionLabel: electionSectionLabels[row.section] ?? row.section,
        jurisdiction: row.jurisdiction,
        stateName: row.state_name ?? row.jurisdiction,
        pageHeading: row.page_heading,
        label: row.label,
        url: row.url,
        sourceUrl: row.source_url,
        files: files.map((file) => ({
          id: file.id,
          title: file.title,
          pageHeading: file.page_heading,
          stateName: file.state_name,
          pdfUrl: file.pdf_url,
          pdfSize: file.pdf_size,
          xlsxUrl: file.xlsx_url,
          xlsxSize: file.xlsx_size,
          sheetCount: file.sheet_count,
          rowCount: file.row_count,
        })),
      });
    } catch (error) { next(error); }
  });

  function electionIds(...values: string[]): boolean {
    return values.every((value) => /^[0-9a-f-]{36}$/i.test(value));
  }

  admin.get("/election-reports/:id/files/:fileId", electionStaff, async (req, res, next) => {
    try {
      if (!electionIds(req.params.id, req.params.fileId)) throw new ApiError(404, "Not found", "That spreadsheet was not found.", "not_found");
      const file = await one<{
        id: string;
        title: string;
        state_name: string | null;
        report_label: string;
        section: string;
        page_heading: string | null;
      }>(
        `SELECT f.id, f.title, s.name AS state_name, r.label AS report_label, r.section, r.page_heading
         FROM election_statistical_report_files f
         JOIN election_statistical_reports r ON r.id = f.report_id AND r.deleted_at IS NULL
         LEFT JOIN election_states s ON s.id = f.state_id AND s.deleted_at IS NULL
         WHERE f.id = $1 AND f.report_id = $2 AND f.deleted_at IS NULL`,
        [req.params.fileId, req.params.id],
      );
      if (!file) throw new ApiError(404, "Not found", "That spreadsheet was not found.", "not_found");
      const sheets = await query<{ id: string; sheet_name: string; sheet_title: string | null; row_count: number }>(
        `SELECT id, sheet_name, sheet_title, row_count
         FROM election_workbook_sheets
         WHERE report_file_id = $1
         ORDER BY sheet_name`,
        [file.id],
      );
      res.json({
        id: file.id,
        title: file.title,
        stateName: file.state_name,
        reportLabel: file.report_label,
        sectionLabel: electionSectionLabels[file.section] ?? file.section,
        pageHeading: file.page_heading,
        sheets: sheets.map((sheet) => ({
          id: sheet.id,
          name: sheet.sheet_name,
          title: sheet.sheet_title,
          rowCount: sheet.row_count,
        })),
      });
    } catch (error) { next(error); }
  });

  admin.get("/election-reports/:id/files/:fileId/sheets/:sheetId", electionStaff, async (req, res, next) => {
    try {
      if (!electionIds(req.params.id, req.params.fileId, req.params.sheetId)) throw new ApiError(404, "Not found", "That sheet was not found.", "not_found");
      const sheet = await one<{ id: string; sheet_name: string; sheet_title: string | null; columns: string[]; row_count: number }>(
        `SELECT w.id, w.sheet_name, w.sheet_title, w.columns, w.row_count
         FROM election_workbook_sheets w
         JOIN election_statistical_report_files f ON f.id = w.report_file_id AND f.deleted_at IS NULL
         WHERE w.id = $1 AND f.id = $2 AND f.report_id = $3`,
        [req.params.sheetId, req.params.fileId, req.params.id],
      );
      if (!sheet) throw new ApiError(404, "Not found", "That sheet was not found.", "not_found");
      const pageSize = Math.min(100, Math.max(1, Number(req.query.pageSize ?? 50) || 50));
      const page = Math.max(1, Number(req.query.page ?? 1) || 1);
      const rawSearch = String(req.query.search ?? "").trim().slice(0, 80);
      const search = rawSearch ? `%${rawSearch.replace(/[\\%_]/g, "\\$&")}%` : null;
      const total = await one<{ total: number }>(
        `SELECT count(*)::int AS total
         FROM election_workbook_rows
         WHERE sheet_id = $1 AND ($2::text IS NULL OR cells::text ILIKE $2 ESCAPE '\\')`,
        [sheet.id, search],
      );
      const rows = await query<{ cells: Record<string, string> }>(
        `SELECT cells
         FROM election_workbook_rows
         WHERE sheet_id = $1 AND ($2::text IS NULL OR cells::text ILIKE $2 ESCAPE '\\')
         ORDER BY row_number
         LIMIT $3 OFFSET $4`,
        [sheet.id, search, pageSize, (page - 1) * pageSize],
      );
      const columns = Array.isArray(sheet.columns) ? sheet.columns : [];
      const totalCount = total?.total ?? 0;
      res.json({
        id: sheet.id,
        name: sheet.sheet_name,
        title: sheet.sheet_title,
        columns,
        total: totalCount,
        page,
        pageSize,
        pageCount: Math.max(1, Math.ceil(totalCount / pageSize)),
        rows: rows.map((row) => columns.map((column) => row.cells?.[column] ?? "")),
      });
    } catch (error) { next(error); }
  });

  admin.get("/audit-logs", requireRole(["Administrator"], true), async (_req, res, next) => {
    try {
      const rows = await query<{ id: string; action: string; entity_type: string; created_at: Date }>("SELECT id, action, entity_type, created_at FROM audit_logs ORDER BY sequence DESC LIMIT 50");
      res.json(rows.map((row) => ({ id: row.id, action: row.action, entityType: row.entity_type, createdAt: row.created_at })));
    } catch (error) { next(error); }
  });
  admin.get("/organizing-interests", requireRole(["Administrator"], true), async (_req, res, next) => {
    try {
      const rows = await query<{ id: string; status: string; created_at: Date }>("SELECT id, status, created_at FROM organization_interests ORDER BY created_at DESC LIMIT 50");
      res.json(rows.map((row) => ({ id: row.id, status: camelEnum(row.status), createdAt: row.created_at })));
    } catch (error) { next(error); }
  });
  admin.get("/privacy-requests", requireRole(["Administrator"], true), async (_req, res, next) => {
    try {
      const rows = await query<{ id: string; type: string; status: string; requested_at: Date }>("SELECT id, type, status, requested_at FROM privacy_requests ORDER BY requested_at DESC LIMIT 50");
      res.json(rows.map((row) => ({ id: row.id, type: camelEnum(row.type), status: camelEnum(row.status), requestedAt: row.requested_at, maskedEmail: null })));
    } catch (error) { next(error); }
  });
  admin.post("/organizations", requireRole(["Administrator"], true), async (req: AuthedRequest, res, next) => {
    try {
      const id = crypto.randomUUID();
      const domain = String(req.body?.emailDomain ?? "").trim().toLowerCase();
      await query("INSERT INTO organizations (id, name, email_domain, allowlisted, created_at) VALUES ($1, $2, $3, true, now())", [id, String(req.body?.name ?? "").trim(), domain]);
      res.json({ id, name: req.body?.name, emailDomain: domain });
    } catch (error) { next(error); }
  });
  admin.post("/announcements", requireRole(["Administrator"], true), async (req: AuthedRequest, res, next) => {
    try {
      const title = String(req.body?.title ?? "").trim();
      const body = String(req.body?.body ?? "").trim();
      ensurePublishable(title);
      ensurePublishable(body);
      const id = crypto.randomUUID();
      await query("INSERT INTO announcements (id, author_id, title, body, created_at) VALUES ($1, $2, $3, $4, now())", [id, req.auth!.userId, title, body]);
      res.json({ id, title, body });
    } catch (error) { next(error); }
  });
  admin.post("/roles", requireRole(["Administrator"], true), async (req: AuthedRequest, res, next) => {
    try {
      const email = normalizeEmail(String(req.body?.email ?? ""));
      const role = parseEnum(String(req.body?.role ?? ""), adminRoles, "invalid_role");
      const password = String(req.body?.password ?? "");
      if (isSuperAdminEmail(email) || role === "Administrator") {
        throw new ApiError(409, "Conflict", `Super admin is reserved for ${SUPER_ADMIN_EMAIL}.`, "conflict");
      }
      if (password.length < 8 || password.length > 200) {
        throw new ApiError(400, "Invalid password", "Password must be at least 8 characters.", "invalid_password");
      }
      const existing = await one<{ id: string }>("SELECT id FROM users WHERE email = $1 AND status <> 'Deleted'", [email]);
      if (existing) throw new ApiError(409, "Conflict", "A user with that email already exists.", "conflict");
      const id = crypto.randomUUID();
      await query(
        "INSERT INTO users (id, email, password_hash, status, created_at, updated_at) VALUES ($1, $2, $3, 'Active', now(), now())",
        [id, email, await hashPassword(password)],
      );
      await query(
        "INSERT INTO employee_profiles (id, user_id, display_name, experience_band, industry, created_at, updated_at) VALUES ($1, $2, $3, 'Unspecified', 'Unspecified', now(), now())",
        [crypto.randomUUID(), id, publicDisplayName(String(req.body?.displayName ?? "").trim() || "Staff")],
      );
      await query("INSERT INTO notification_preferences (user_id, updated_at) VALUES ($1, now())", [id]);
      await query(
        "INSERT INTO admin_roles (id, user_id, role, granted_at, granted_by_id) VALUES ($1, $2, $3, now(), $4)",
        [crypto.randomUUID(), id, role, req.auth!.userId],
      );
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  app.post("/api/v1/account/deletion-requests", async (req, res, next) => {
    try {
      const email = normalizeEmail(String(req.body?.email ?? ""));
      const user = await one<{ id: string }>("SELECT id FROM users WHERE email = $1 AND status <> 'Deleted'", [email]);
      if (user) {
        await query("INSERT INTO privacy_requests (id, user_id, contact_email, type, status, requested_at) VALUES ($1, $2, $3, 'Deletion', 'Pending', now())", [crypto.randomUUID(), user.id, email]);
        const jti = crypto.randomUUID();
        const token = signMagic({ email, purpose: "deletion", jti, exp: Math.floor(Date.now() / 1000) + 15 * 60, userId: user.id });
        await query(
          `INSERT INTO magic_link_challenges (id, email, jti_hash, purpose, user_id, expires_at, created_at)
           VALUES ($1, $2, $3, 'deletion', $4, now() + interval '15 minutes', now())`,
          [crypto.randomUUID(), email, sha256(jti), user.id],
        );
        appendMailbox({ createdAt: new Date().toISOString(), purpose: "deletion", token, maskedRecipient: `${email[0]}***` });
      }
      res.status(202).json({ message: "If an account exists for that address, a confirmation link is on its way." });
    } catch (error) { next(error); }
  });

  app.post("/api/v1/account/deletion-requests/confirm", async (req, res, next) => {
    try {
      const payload = readMagic(String(req.body?.token ?? ""), "deletion");
      const challenge = payload.userId
        ? await one<{ id: string }>("SELECT id FROM magic_link_challenges WHERE jti_hash = $1 AND purpose = 'deletion' AND consumed_at IS NULL AND expires_at > now()", [sha256(payload.jti)])
        : undefined;
      if (challenge && payload.userId) {
        await query("UPDATE magic_link_challenges SET consumed_at = now() WHERE id = $1", [challenge.id]);
        const user = await one("SELECT id FROM users WHERE id = $1 AND status <> 'Deleted'", [payload.userId]);
        if (user) await deleteAccount(payload.userId);
      }
      res.json({ message: "If the link was valid, the account has been deleted." });
    } catch (error) {
      if (error instanceof ApiError) return res.json({ message: "If the link was valid, the account has been deleted." });
      next(error);
    }
  });

  attachCommunityRoutes(app, authed, admin);
  attachPollPlatform(authed, admin, requireRole(["Moderator"]));
  admin.use("/news", requireRole(["Administrator"]));
  attachNewsRoutes(admin);

  const legalDir = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "legal");
  const legalFiles: Record<string, string> = {
    privacy: "privacy-notice.md",
    terms: "terms.md",
    guidelines: "community-guidelines.md",
    appeals: "report-appeal.md",
  };

  app.get("/api/v1/legal/organizing-consent", (_req, res) => res.json({ version: legal.organizingVersion, checkbox: legal.organizingCheckbox, counselNotice: legal.counselNotice }));
  app.get("/api/v1/legal/signup-consent", (_req, res) => res.json({ version: legal.version, checkbox: legal.signupCheckbox, counselNotice: legal.counselNotice }));
  app.get("/api/v1/legal/:name", (req, res) => {
    const names = new Set(["privacy", "terms", "guidelines", "appeals"]);
    if (!names.has(req.params.name)) return res.sendStatus(404);
    const fileName = legalFiles[req.params.name];
    const filePath = fileName ? path.join(legalDir, fileName) : "";
    const body = filePath && fs.existsSync(filePath) ? fs.readFileSync(filePath, "utf8") : `${req.params.name} draft ${legal.version}. ${legal.counselNotice}`;
    res.json({ name: req.params.name, version: legal.version, draft: true, counselNotice: legal.counselNotice, body });
  });

  const logoDir = path.join(publicDir, "portal-logos");
  fs.mkdirSync(logoDir, { recursive: true });

  function logoImage(storedName: string): { contentType: string; bytes: Buffer } | undefined {
    const filePath = path.join(logoDir, path.basename(storedName));
    if (!fs.existsSync(filePath)) return undefined;
    const bytes = fs.readFileSync(filePath);
    const png = bytes.length > 8 && bytes[0] === 0x89 && bytes[1] === 0x50;
    const jpeg = bytes.length > 3 && bytes[0] === 0xff && bytes[1] === 0xd8;
    const webp = bytes.length > 12 && bytes.subarray(0, 4).toString() === "RIFF" && bytes.subarray(8, 12).toString() === "WEBP";
    const gif = bytes.length > 6 && (bytes.subarray(0, 6).toString() === "GIF89a" || bytes.subarray(0, 6).toString() === "GIF87a");
    if (png) return { contentType: "image/png", bytes };
    if (jpeg) return { contentType: "image/jpeg", bytes };
    if (webp) return { contentType: "image/webp", bytes };
    if (gif) return { contentType: "image/gif", bytes };
    return undefined;
  }

  const brandingDir = path.join(publicDir, "app-branding");
  const brandingDefaults = path.join(publicDir, "app-branding-defaults");
  fs.mkdirSync(brandingDir, { recursive: true });
  if (fs.existsSync(brandingDefaults)) {
    for (const name of fs.readdirSync(brandingDefaults)) {
      const target = path.join(brandingDir, name);
      if (!fs.existsSync(target)) fs.copyFileSync(path.join(brandingDefaults, name), target);
    }
  }

  type AppSettingsRow = {
    app_name: string;
    tagline: string;
    logo_url: string | null;
    icon_url: string | null;
    primary_color: string;
    accent_color: string;
    background_color: string;
    surface_color: string;
    text_color: string;
    support_email: string;
    website_url: string;
    subtle_color: string;
    muted_color: string;
    border_color: string;
    google_client_ids: string;
    linkedin_client_id: string;
    linkedin_client_secret: string;
    linkedin_redirect_uri: string;
    msg91_auth_key: string;
    msg91_template_id: string;
  };

  function brandingPublicUrl(url: string | null): string | null {
    if (!url) return null;
    if (url.startsWith("/app-branding/")) return `/api/v1${url}`;
    return url;
  }

  function presentSettings(row: AppSettingsRow) {
    const googleIds = parseGoogleClientIds(row.google_client_ids || config.googleClientIds.join(","));
    return {
      appName: row.app_name,
      tagline: row.tagline,
      supportEmail: row.support_email,
      websiteUrl: row.website_url,
      logoUrl: brandingPublicUrl(row.logo_url),
      iconUrl: brandingPublicUrl(row.icon_url),
      colors: {
        primary: row.primary_color,
        accent: row.accent_color,
        background: row.background_color,
        surface: row.surface_color,
        text: row.text_color,
        subtle: row.subtle_color,
        muted: row.muted_color,
        border: row.border_color,
      },
      googleClientIds: googleIds.join(","),
      googleServerClientId: googleIds[0] ?? "",
      googleSignInEnabled: googleIds.length > 0,
      linkedInClientId: row.linkedin_client_id || config.linkedInClientId,
      linkedInRedirectUri: row.linkedin_redirect_uri || config.linkedInRedirectUri,
      linkedInSecretSet: Boolean(row.linkedin_client_secret || config.linkedInClientSecret),
      msg91TemplateId: row.msg91_template_id || config.msg91TemplateId,
      msg91KeySet: Boolean(row.msg91_auth_key || config.msg91AuthKey),
    };
  }

  async function loadAppSettings(): Promise<AppSettingsRow> {
    const row = await one<AppSettingsRow>(
      `SELECT app_name, tagline, logo_url, icon_url, primary_color, accent_color, background_color, surface_color, text_color,
              support_email, website_url, subtle_color, muted_color, border_color,
              google_client_ids, linkedin_client_id, linkedin_client_secret, linkedin_redirect_uri, msg91_auth_key, msg91_template_id
       FROM app_settings WHERE id = 'default'`,
    );
    return row ?? {
      app_name: "Employee Voice India",
      tagline: "Workplace voice for India",
      logo_url: null,
      icon_url: null,
      primary_color: "#0b3d5c",
      accent_color: "#c45c26",
      background_color: "#f7f9fb",
      surface_color: "#ffffff",
      text_color: "#142033",
      support_email: "",
      website_url: "",
      subtle_color: "#5b677a",
      muted_color: "#eef3f7",
      border_color: "#d8dee9",
      google_client_ids: "",
      linkedin_client_id: "",
      linkedin_client_secret: "",
      linkedin_redirect_uri: "",
      msg91_auth_key: "",
      msg91_template_id: "",
    };
  }

  function hexColor(value: unknown, label: string): string {
    const color = String(value ?? "").trim();
    if (!/^#[0-9a-fA-F]{6}$/.test(color)) throw new ApiError(400, "Invalid color", `${label} must be a hex color like #0b3d5c.`, "invalid_color");
    return color.toLowerCase();
  }

  function saveBrandingImage(field: unknown, contentTypeField: unknown, name: string): string | undefined {
    const raw = String(field ?? "");
    if (!raw) return undefined;
    const contentType = String(contentTypeField ?? "");
    const allowed = new Map([["image/png", "png"], ["image/jpeg", "jpg"], ["image/webp", "webp"], ["image/gif", "gif"], ["image/svg+xml", "svg"]]);
    const extension = allowed.get(contentType);
    if (!extension) throw new ApiError(400, "Invalid image", "Upload a PNG, JPEG, WebP, GIF, or SVG.", "invalid_image");
    const bytes = Buffer.from(raw, "base64");
    if (bytes.length < 16 || bytes.length > 1_500_000) throw new ApiError(400, "Invalid image", "Use an image under 1.5 MB.", "invalid_image");
    const storedName = `${name}.${extension}`;
    fs.writeFileSync(path.join(brandingDir, storedName), bytes);
    return `/app-branding/${storedName}`;
  }

  app.get("/api/v1/app-branding/:name", (req, res) => {
    const storedName = path.basename(String(req.params.name ?? ""));
    const filePath = path.join(brandingDir, storedName);
    if (!storedName || storedName !== req.params.name || !fs.existsSync(filePath)) {
      res.status(404).json({ title: "Not found", detail: "That branding image is not on the server." });
      return;
    }
    res.sendFile(filePath);
  });

  app.get("/api/v1/app-settings", async (_req, res, next) => {
    try {
      res.json(presentSettings(await loadAppSettings()));
    } catch (error) { next(error); }
  });

  app.get("/api/v1/tax-rules", async (_req, res, next) => {
    try {
      res.json({ items: await listTaxRules(true) });
    } catch (error) { next(error); }
  });

  app.get("/api/v1/portal-logos", async (_req, res, next) => {
    try {
      const rows = await query<{ id: string; title: string; alt_text: string; link_url: string; stored_name: string }>(
        "SELECT id, title, alt_text, link_url, stored_name FROM portal_logos ORDER BY sort_order, created_at",
      );
      res.json({
        items: rows
          .filter((row) => logoImage(row.stored_name))
          .map((row) => ({
            id: row.id,
            title: row.title,
            altText: row.alt_text,
            linkUrl: row.link_url,
            imageUrl: `/portal-logos/${row.stored_name}`,
          })),
      });
    } catch (error) { next(error); }
  });

  app.get("/api/v1/public/polls/:id", async (req, res, next) => {
    try {
      const poll = await one<{ id: string; question: string; format: string; status: string; min_cohort: number; closes_at: Date }>("SELECT id, question, format, status, min_cohort, closes_at FROM polls WHERE id = $1 AND status <> 'Archived'", [req.params.id]);
      if (!poll) throw new ApiError(404, "Not found", "That poll was not found.", "not_found");
      const answers = await one<{ count: string }>("SELECT count(*)::text AS count FROM poll_answers WHERE poll_id = $1 AND question_key = 'q1'", [poll.id]);
      const count = Number(answers?.count ?? 0);
      const visible = poll.status === "Closed" && count >= poll.min_cohort;
      res.json({
        id: poll.id,
        question: poll.question,
        format: poll.format,
        status: poll.status,
        closesAt: poll.closes_at,
        responses: visible ? count : null,
        disclaimer: "These results reflect participation on Employee Voice India and do not necessarily represent the opinions of the general population. They are not official election results.",
      });
    } catch (error) { next(error); }
  });

  app.get("/api/v1/public/polls", async (_req, res, next) => {
    try {
      const rows = await query<{ id: string; question: string; format: string; status: string; closes_at: Date }>(
        "SELECT id, question, format, status, closes_at FROM polls WHERE status = 'Open' ORDER BY sequence DESC LIMIT 20",
      );
      res.json({
        disclaimer: "These results reflect participation on Employee Voice India and do not necessarily represent the opinions of the general population. They are not official election results.",
        items: rows.map((row) => ({ id: row.id, question: row.question, format: row.format, status: row.status, closesAt: row.closes_at })),
      });
    } catch (error) { next(error); }
  });

  attachTaxServices(authed, admin, requireRole);
  app.use("/api/v1", authed);
  const databaseAdmin = requireRole(["Administrator"], true);

  admin.get("/database/tables", databaseAdmin, async (_req, res, next) => {
    try {
      const rows = await query<{ name: string; estimated_rows: string }>(
        `SELECT c.relname AS name, c.reltuples::bigint::text AS estimated_rows
         FROM pg_class c
         JOIN pg_namespace n ON n.oid = c.relnamespace
         WHERE n.nspname = 'public' AND c.relkind = 'r'
         ORDER BY c.relname`,
      );
      res.json({ items: rows.map((row) => ({ name: row.name, estimatedRows: Number(row.estimated_rows) })) });
    } catch (error) { next(error); }
  });

  admin.get("/database/tables/:name", databaseAdmin, async (req, res, next) => {
    try {
      const name = String(req.params.name ?? "");
      if (!/^[a-z_][a-z0-9_]*$/.test(name)) throw new ApiError(400, "Invalid table", "Choose a table from the list.", "invalid_table");
      const exists = await one("SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = $1", [name]);
      if (!exists) throw new ApiError(404, "Not found", "That table is not in this database.", "not_found");
      const columns = await query<{ column_name: string; data_type: string }>(
        `SELECT column_name, data_type
         FROM information_schema.columns
         WHERE table_schema = 'public' AND table_name = $1
         ORDER BY ordinal_position`,
        [name],
      );
      const limit = Math.min(50, Math.max(1, Number(req.query.limit ?? 50) || 50));
      const offset = Math.max(0, Number(req.query.offset ?? 0) || 0);
      const rawQuery = String(req.query.q ?? "").trim().slice(0, 80);
      const textColumns = columns
        .filter((column) => /character|text|uuid/i.test(column.data_type))
        .map((column) => column.column_name);
      const params: unknown[] = [];
      let where = "";
      if (rawQuery && textColumns.length) {
        params.push(`%${rawQuery.replace(/[\\%_]/g, "\\$&")}%`);
        where = ` WHERE ${textColumns.map((column) => `"${column}"::text ILIKE $1 ESCAPE '\\'`).join(" OR ")}`;
      }
      params.push(limit, offset);
      const rows = await query<Record<string, unknown>>(
        `SELECT * FROM "${name}"${where} LIMIT $${params.length - 1} OFFSET $${params.length}`,
        params,
      );
      const items = rows.map((row) => Object.fromEntries(Object.entries(row).map(([key, value]) => {
        if (value instanceof Date) return [key, value.toISOString()];
        if (typeof value === "string" && value.length > 240) return [key, `${value.slice(0, 240)}…`];
        return [key, value];
      })));
      res.json({
        name,
        columns: columns.map((column) => ({ name: column.column_name, type: column.data_type })),
        limit,
        offset,
        items,
      });
    } catch (error) { next(error); }
  });

  app.use("/api/v1/admin", admin);
  app.use((error: unknown, _req: Request, res: Response, _next: NextFunction) => {
    if (error instanceof ApiError) return problem(error, res);
    console.error("request failed");
    res.status(500).json({ status: 500, title: "Unexpected error", detail: "The server could not complete that request.", code: "internal_error" });
  });
  return app;
}

function readPostImage(postId: string, data: string): { url: string; bytes: Buffer; type: string } | null {
  if (!data) return null;
  const bytes = Buffer.from(data, "base64");
  const jpeg = bytes.length > 3 && bytes[0] === 0xff && bytes[1] === 0xd8;
  const png = bytes.length > 8 && bytes[0] === 0x89 && bytes[1] === 0x50;
  const signature = bytes.length > 6 ? bytes.subarray(0, 6).toString() : "";
  const gif = signature === "GIF89a" || signature === "GIF87a";
  if ((!jpeg && !png && !gif) || bytes.length > 1_500_000) throw new ApiError(400, "Invalid image", "Choose a JPEG, PNG, or GIF under 1.5 MB.", "invalid_image");
  const ext = jpeg ? "jpg" : png ? "png" : "gif";
  const type = jpeg ? "image/jpeg" : png ? "image/png" : "image/gif";
  const dir = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "public", "post-images");
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, `${postId}.${ext}`), bytes);
  return { url: `/post-images/${postId}.${ext}`, bytes, type };
}

async function previewLink(value: string): Promise<{ url: string; title: string; domain: string } | null> {
  const trimmed = value.trim();
  if (!trimmed) return null;
  const url = safePublicUrl(trimmed);
  const response = await fetch(url, { signal: AbortSignal.timeout(8000), redirect: "follow", headers: { Accept: "text/html" } });
  if (!response.ok) throw new ApiError(400, "Link preview failed", "That page could not be read.", "link_preview_failed");
  const html = (await response.text()).slice(0, 200_000);
  const title = html.match(/<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']/i)?.[1]
    ?? html.match(/<title>([^<]+)<\/title>/i)?.[1]
    ?? url.hostname;
  return { url: url.toString(), title: title.replace(/\s+/g, " ").trim().slice(0, 180), domain: url.hostname };
}

async function notifyMentions(postId: string, authorId: string, body: string): Promise<void> {
  const names = [...body.matchAll(/@([A-Za-z][A-Za-z0-9 .]{1,40})/g)].map((match) => match[1].trim()).slice(0, 20);
  for (const name of names) {
    const person = await one<{ user_id: string }>(
      `SELECT user_id FROM employee_profiles
       WHERE lower(display_name) = lower($1)
         AND user_id <> $2
         AND user_id NOT IN (SELECT blocked_user_id FROM user_blocks WHERE blocker_id = $2)
       LIMIT 1`,
      [name, authorId],
    );
    if (!person) continue;
    await query(
      "INSERT INTO notifications (id, user_id, type, title, body, created_at) VALUES ($1, $2, 'Mention', 'You were mentioned', 'Someone mentioned you in a post.', now())",
      [crypto.randomUUID(), person.user_id],
    );
  }
}

export async function publishScheduledPosts(): Promise<number> {
  return exec("UPDATE posts SET status = 'Published', updated_at = now() WHERE status = 'Scheduled' AND scheduled_at <= now()");
}

function postHeading(title: string, body: string): string {
  const explicit = title.trim();
  if (explicit.length >= 3) return explicit.slice(0, 120);
  const line = body.trim().split(/\n/).find((part) => part.trim().length >= 3) ?? "";
  const derived = line.trim().slice(0, 80);
  if (derived.length < 3) throw new ApiError(400, "Invalid post", "Write at least a short post.", "invalid_post");
  return derived;
}

interface PostRow { id: string; author_id: string; display_name: string; photo_url?: string | null; category: string; title: string; body: string; anonymous?: boolean; audience?: string; comments_enabled?: boolean; content_warning?: string | null; image_url?: string | null; link_url?: string | null; link_title?: string | null; link_domain?: string | null; post_kind?: string; created_at: Date; edited_at: Date | null; support_count: string; comment_count: string; viewer_supported?: boolean; viewer_saved?: boolean }

function toPost(row: PostRow, viewerId?: string) {
  const anonymous = row.anonymous === true;
  const own = viewerId ? row.author_id === viewerId : false;
  return {
    id: row.id,
    authorId: anonymous ? null : row.author_id,
    authorDisplayName: anonymous ? "Anonymous employee" : row.display_name,
    authorPhotoUrl: anonymous ? null : row.photo_url ?? null,
    anonymous,
    audience: row.audience ?? "members",
    commentsEnabled: row.comments_enabled !== false,
    contentWarning: row.content_warning ?? null,
    imageUrl: row.image_url ?? null,
    linkUrl: row.link_url ?? null,
    linkTitle: row.link_title ?? null,
    linkDomain: row.link_domain ?? null,
    kind: row.post_kind ?? "post",
    category: camelEnum(row.category),
    title: row.title,
    body: row.body,
    createdAt: row.created_at,
    editedAt: row.edited_at,
    supportCount: Number(row.support_count),
    commentCount: Number(row.comment_count),
    viewerSupported: row.viewer_supported === true,
    viewerSaved: row.viewer_saved === true,
    isOwn: own,
  };
}

async function loadPost(id: string, viewerId: string) {
  const row = await one<PostRow>(
    `SELECT p.id, p.author_id, pr.display_name, pr.photo_url, p.category, p.title, p.body, p.anonymous, p.audience, p.comments_enabled, p.content_warning, p.image_url, p.link_url, p.link_title, p.link_domain, p.post_kind, p.created_at, p.edited_at,
            (SELECT count(*) FROM reactions r WHERE r.target_type = 'Post' AND r.target_id = p.id) AS support_count,
            (SELECT count(*) FROM comments c WHERE c.post_id = p.id AND c.status = 'Published') AS comment_count,
            EXISTS (SELECT 1 FROM reactions r WHERE r.target_type = 'Post' AND r.target_id = p.id AND r.user_id = $2) AS viewer_supported,
            EXISTS (SELECT 1 FROM saved_posts s WHERE s.post_id = p.id AND s.user_id = $2) AS viewer_saved
     FROM posts p JOIN employee_profiles pr ON pr.user_id = p.author_id WHERE p.id = $1 AND p.status = 'Published'`,
    [id, viewerId],
  );
  if (!row) throw new ApiError(404, "Not found", "That post was not found.", "not_found");
  return toPost(row, viewerId);
}

async function currentVerification(userId: string) {
  const row = await one<{ status: string; method: string; email_domain: string | null; expires_at: Date | null }>(
    "SELECT status, method, email_domain, expires_at FROM employment_verifications WHERE user_id = $1 ORDER BY created_at DESC LIMIT 1",
    [userId],
  );
  if (!row) return { status: "unverified", method: null, emailDomain: null, expiresAt: null, disclaimer: "This member has not completed an employment check." };
  return { status: camelEnum(row.status), method: camelEnum(row.method), emailDomain: row.email_domain, expiresAt: row.expires_at, disclaimer: "A work-email or manual check does not prove current employment." };
}

async function interestOf(userId: string) {
  const row = await one<{ status: string; created_at: Date; withdrawn_at: Date | null }>("SELECT status, created_at, withdrawn_at FROM organization_interests WHERE user_id = $1 ORDER BY created_at DESC LIMIT 1", [userId]);
  if (!row) return { status: "none", purpose: legal.organizingPurpose, textVersion: legal.organizingVersion, recordedAt: null, withdrawnAt: null, explanation: "You have not recorded organizing interest." };
  return { status: camelEnum(row.status), purpose: legal.organizingPurpose, textVersion: legal.organizingVersion, recordedAt: row.created_at, withdrawnAt: row.withdrawn_at, explanation: "This records interest in exploring a future employee organization. It is not trade-union membership." };
}

async function preferences(userId: string) {
  const row = await one<{ replies_enabled: boolean; announcements_enabled: boolean; poll_deadlines_enabled: boolean }>("SELECT replies_enabled, announcements_enabled, poll_deadlines_enabled FROM notification_preferences WHERE user_id = $1", [userId]);
  return { repliesEnabled: row?.replies_enabled === true, announcementsEnabled: row?.announcements_enabled === true, pollDeadlinesEnabled: row?.poll_deadlines_enabled === true };
}

async function listPolls(userId: string, filter: { language?: string; q?: string; scope?: string; status?: string; category?: string } = {}) {
  const language = filter.language;
  const clauses = ["p.status <> 'Archived'"];
  const params: unknown[] = [];
  if (filter.q) {
    params.push(`%${filter.q.slice(0, 80)}%`);
    clauses.push(`p.question ILIKE $${params.length}`);
  }
  if (filter.status) {
    params.push(filter.status);
    clauses.push(`p.status = $${params.length}`);
  }
  if (filter.scope === "employees") clauses.push(`p.audience = 'verified'`);
  if (filter.scope === "state") {
    params.push(userId);
    clauses.push(`p.state_lgd_code = (SELECT state_lgd_code FROM employee_profiles WHERE user_id = $${params.length})`);
  }
  if (filter.category) {
    params.push(filter.category);
    clauses.push(`p.category_slug = $${params.length}`);
  }
  const polls = await query<{
    id: string; question: string; status: string; closes_at: Date; min_cohort: number;
    format: string; config: PollConfig; category_slug: string | null; audience: string; result_visibility: string; result_cache: unknown;
    created_at: Date; featured: boolean; author_name: string | null;
  }>(`SELECT p.id, p.question, p.status, p.closes_at, p.min_cohort, p.format, p.config, p.category_slug, p.audience, p.result_visibility, p.result_cache, p.created_at, p.featured,
             (SELECT display_name FROM employee_profiles WHERE user_id = p.author_id) AS author_name
      FROM polls p WHERE ${clauses.join(" AND ")}
      ORDER BY p.featured DESC, p.sequence DESC LIMIT 30`, params);
  const items = [];
  for (const poll of polls) {
    const options = await query<{ id: string; label: string }>("SELECT id, label FROM poll_options WHERE poll_id = $1 ORDER BY sort_order", [poll.id]);
    const ballots = await one<{ count: string }>("SELECT count(*)::text AS count FROM poll_ballots WHERE poll_id = $1", [poll.id]);
    const answers = await one<{ count: string }>("SELECT count(*)::text AS count FROM poll_answers WHERE poll_id = $1 AND question_key = 'q1'", [poll.id]);
    const answerRows = await query<{ payload: PollAnswer }>("SELECT payload FROM poll_answers WHERE poll_id = $1", [poll.id]);
    const count = Math.max(Number(ballots?.count ?? 0), Number(answers?.count ?? 0));
    const voted = await one("SELECT id FROM poll_eligibilities WHERE poll_id = $1 AND user_id = $2", [poll.id, userId]);
    const closedRule = pollResultsVisible(poll.status, count, poll.min_cohort);
    const visible = poll.result_visibility === "admin_only" ? false : poll.result_visibility === "after_vote" ? Boolean(voted) || closedRule : closedRule;
    const configured = poll.config?.schemaVersion === 1 ? applyLanguage(poll.config, language) : null;
    items.push({
      id: poll.id,
      question: poll.question,
      status: camelEnum(poll.status),
      closesAt: poll.closes_at,
      format: poll.format ?? "SINGLE_CHOICE",
      categorySlug: poll.category_slug,
      audience: poll.audience ?? "members",
      featured: poll.featured === true,
      authorName: poll.author_name ?? "Member",
      createdAt: poll.created_at,
      participants: visible ? count : null,
      config: configured,
      viewerHasVoted: Boolean(voted),
      resultsVisible: visible,
      resultsNote: visible ? "Aggregated counts only. This is not cryptographic anonymity." : "Results stay hidden until the poll closes and at least 5 people have voted.",
      results: visible && configured ? configured.questions.map((question) => ({ questionId: question.id, ...aggregateQuestion(question, answerRows.map((row) => row.payload)) })) : null,
      options: await Promise.all(options.map(async (option) => {
        const votes = visible ? await one<{ count: string }>("SELECT count(*)::text AS count FROM poll_ballots WHERE option_id = $1", [option.id]) : null;
        return { id: option.id, label: option.label, votes: votes ? Number(votes.count) : null };
      })),
    });
  }
  return items;
}

function compactPlaceKeys(value: string): string[] {
  const key = placeKey(value).replace(/ /g, "");
  if (key.length < 4) return [];
  const keys = new Set([key]);
  for (const vowel of ["a", "e", "i", "o", "u"]) {
    for (let index = 1; index < key.length; index += 1) keys.add(`${key.slice(0, index)}${vowel}${key.slice(index)}`);
  }
  return [...keys];
}

function placeKey(value: string): string {
  return value.toLowerCase().replace(/&/g, " and ").replace(/\([^)]*\)/g, " ").replace(/[^a-z0-9]+/g, " ").trim();
}

function samePlaceSpelling(left: string, right: string): boolean {
  if (left === right) return true;
  const [longer, shorter] = left.length >= right.length ? [left, right] : [right, left];
  if (longer.length < 6 || longer.length !== shorter.length + 1) return false;
  for (let index = 1; index < longer.length - 1; index += 1) {
    if (!"aeiou".includes(longer[index] ?? "")) continue;
    if (`${longer.slice(0, index)}${longer.slice(index + 1)}` === shorter) return true;
  }
  return false;
}

function onePlaceEdit(left: string, right: string): boolean {
  if (left === right) return true;
  const gap = Math.abs(left.length - right.length);
  if (gap > 1 || Math.min(left.length, right.length) < 6) return false;
  let i = 0;
  let j = 0;
  let edits = 0;
  while (i < left.length && j < right.length) {
    if (left[i] === right[j]) {
      i += 1;
      j += 1;
      continue;
    }
    edits += 1;
    if (edits > 1) return false;
    if (left.length > right.length) i += 1;
    else if (right.length > left.length) j += 1;
    else {
      i += 1;
      j += 1;
    }
  }
  return edits + (left.length - i) + (right.length - j) <= 1;
}

function pickConstituencies(segments: { ac_no: number; ac_name: string }[], names: string[]): { ac_no: number; ac_name: string }[] {
  const byNumber = new Map<number, string>();
  for (const segment of segments) {
    if (!byNumber.has(segment.ac_no)) byNumber.set(segment.ac_no, segment.ac_name);
  }
  const ranked: { ac_no: number; ac_name: string; score: number }[] = [];
  for (const name of names) {
    const key = placeKey(name);
    if (key.length < 4) continue;
    for (const [acNo, acName] of byNumber) {
      const other = placeKey(acName);
      let score = 99;
      if (other === key) score = 0;
      else if (samePlaceSpelling(other, key) || onePlaceEdit(other, key)) score = 1;
      if (score < 99) ranked.push({ ac_no: acNo, ac_name: acName, score });
    }
  }
  if (ranked.length === 0) return [];
  const best = Math.min(...ranked.map((row) => row.score));
  const winners = new Map<number, { ac_no: number; ac_name: string }>();
  for (const row of ranked) {
    if (row.score === best) winners.set(row.ac_no, row);
  }
  const chosen = [...winners.values()];
  const keys = new Set(chosen.map((row) => placeKey(row.ac_name)));
  if (chosen.length !== 1 && keys.size !== 1) return [];
  return chosen;
}

interface ElectionNominee {
  name: string;
  party: string | null;
  votes: number | null;
}

function nomineeVotes(value: string | null | undefined): number | null {
  if (!value) return null;
  const parsed = Number(value.replace(/,/g, ""));
  return Number.isFinite(parsed) ? parsed : null;
}

function nomineeName(value: string): string {
  return value.replace(/^\d+\s+/, "").trim();
}

function byeAcNumber(fileName: string): number | null {
  const patterns = [
    /[A-Za-z]\s*-\s*(\d{1,3})\s*-/,
    /,\s*(\d{1,3})\s*-/,
    /(?:^|[\s/])(\d{1,3})\s*-\s*[A-Za-z]/,
  ];
  for (const pattern of patterns) {
    const match = fileName.match(pattern);
    if (match?.[1]) return Number(match[1]);
  }
  return null;
}

const stateNameSql = (column: string): string =>
  `trim(regexp_replace(lower(replace(regexp_replace(${column}, '\\([^)]*\\)', ' ', 'g'), '&', ' and ')), '[^a-z0-9]+', ' ', 'g'))`;

async function electionNominees(input: {
  kind: string;
  year: number;
  stateLgdCode: number;
  stateName: string;
  acNo: number;
}): Promise<ElectionNominee[]> {
  const stateKey = placeKey(input.stateName);
  if (input.kind === "lok_sabha") {
    const rows = await query<{ name: string; party: string | null; votes: string | null }>(
      `SELECT c.candidate_name AS name, c.party, c.total_votes::text AS votes
       FROM lok_sabha_candidates c
       JOIN assembly_segments a ON a.state_lgd_code = c.state_lgd_code AND a.pc_no = c.pc_no
       WHERE a.state_lgd_code = $1 AND a.ac_no = $2
         AND c.candidate_name IS NOT NULL
         AND c.candidate_name !~* '^nota$'
       ORDER BY c.total_votes DESC NULLS LAST, c.sl_no`,
      [input.stateLgdCode, input.acNo],
    );
    return rows.map((row) => ({ name: row.name.trim(), party: row.party, votes: nomineeVotes(row.votes) }));
  }
  if (input.kind === "bye") {
    const rows = await query<{ relative_path: string; name: string; party: string | null; votes: string | null }>(
      `SELECT s.relative_path,
              r.cells->>'CANDIDATES' AS name,
              r.cells->>'TOTAL' AS party,
              r.cells->>'Column 10' AS votes
       FROM election_workbook_rows r
       JOIN election_workbook_sheets s ON s.id = r.sheet_id
       WHERE s.section = 'Bye election'
         AND ${stateNameSql("split_part(s.relative_path, '/', 2)")} = $1
         AND split_part(s.relative_path, '/', 3) ~ ('\\m' || $2::text || '\\M')
         AND r.cells->>'CANDIDATES' ~ '^[A-Za-z]'
         AND length(r.cells->>'CANDIDATES') >= 4
         AND r.cells->>'Column 10' ~ '^[0-9,]+$'
       ORDER BY r.row_number`,
      [stateKey, input.year],
    );
    return rows
      .filter((row) => byeAcNumber(row.relative_path.split("/").pop() ?? "") === input.acNo)
      .map((row) => ({
        name: row.name.trim(),
        party: row.party && !/^\d[\d,]*$/.test(row.party) ? row.party : null,
        votes: nomineeVotes(row.votes),
      }))
      .sort((left, right) => (right.votes ?? -1) - (left.votes ?? -1));
  }
  const rows = await query<{ name: string; party: string | null; votes: string | null; report_label: string }>(
    `SELECT r.cells->>'CANDIDATE NAME' AS name,
            r.cells->>'PARTY' AS party,
            r.cells->>'TOTAL VALID VOTES POLLED + NOTA / TOTAL' AS votes,
            s.report_label
     FROM election_workbook_rows r
     JOIN election_workbook_sheets s ON s.id = r.sheet_id
     WHERE s.section = 'State assembly'
       AND s.source_title ILIKE '%Detailed Results%'
       AND ${stateNameSql("s.state_name")} = $1
       AND s.report_label ~ ('\\m' || $2::text || '\\M')
       AND ltrim(regexp_replace(coalesce(r.cells->>'AC NO.', ''), '[^0-9]', '', 'g'), '0') = ltrim($3::text, '0')
       AND r.cells->>'CANDIDATE NAME' IS NOT NULL
     ORDER BY NULLIF(regexp_replace(r.cells->>'TOTAL VALID VOTES POLLED + NOTA / TOTAL', '[^0-9]', '', 'g'), '')::bigint DESC NULLS LAST,
              r.row_number`,
    [stateKey, input.year, input.acNo],
  );
  const including = rows.filter((row) => /including/i.test(row.report_label));
  const chosen = including.length ? including : rows;
  const seen = new Set<string>();
  const nominees: ElectionNominee[] = [];
  for (const row of chosen) {
    const name = nomineeName(row.name);
    if (!name || /^nota$/i.test(name) || seen.has(name.toLowerCase())) continue;
    seen.add(name.toLowerCase());
    nominees.push({ name, party: row.party, votes: nomineeVotes(row.votes) });
  }
  return nominees;
}

async function villageElection(villageCode: number): Promise<{
  matched: boolean;
  message: string;
  election: string | null;
  year: number | null;
  constituencyName: string | null;
  constituencyNumber: number | null;
  winner: string | null;
  party: string | null;
  nominees: ElectionNominee[];
}> {
  const empty = {
    matched: false,
    message: "This village is not linked to one assembly constituency.",
    election: null,
    year: null,
    constituencyName: null,
    constituencyNumber: null,
    winner: null,
    party: null,
    nominees: [] as ElectionNominee[],
  };
  const place = await one<{ state_lgd_code: number; state_name: string; sub_name: string; village_name: string }>(
    `SELECT d.state_lgd_code, st.name_en AS state_name, sd.name_en AS sub_name, v.name_en AS village_name
     FROM lgd_villages v
     JOIN lgd_sub_districts sd ON sd.lgd_code = v.sub_district_lgd_code
     JOIN lgd_districts d ON d.lgd_code = sd.district_lgd_code
     JOIN lgd_states st ON st.lgd_code = d.state_lgd_code
     WHERE v.lgd_code = $1`,
    [villageCode],
  );
  if (!place) return { ...empty, message: "That village was not found." };
  const segments = await query<{ ac_no: number; ac_name: string }>(
    `SELECT ac_no, ac_name FROM assembly_segments WHERE state_lgd_code = $1
     UNION
     SELECT ac_no, constituency_name AS ac_name FROM constituency_election_results WHERE state_lgd_code = $1 AND constituency_name IS NOT NULL`,
    [place.state_lgd_code],
  );
  const names = [place.sub_name, place.village_name];
  const stored = await query<{
    state_lgd_code: number;
    ac_no: number;
    kind: string;
    year: number;
    election_name: string;
    constituency_name: string;
    winner_name: string;
    party: string | null;
  }>(
    `SELECT DISTINCT ON (state_lgd_code, ac_no)
            state_lgd_code, ac_no, kind, year, election_name, constituency_name, winner_name, party
     FROM constituency_election_results
     WHERE constituency_name IS NOT NULL
       AND regexp_replace(lower(constituency_name), '[^a-z0-9]+', '', 'g') LIKE ANY(
         SELECT '%' || key || '%' FROM unnest($1::text[]) AS key WHERE length(key) >= 6
       )
     ORDER BY state_lgd_code, ac_no, year DESC`,
    [names.flatMap((name) => compactPlaceKeys(name))],
  );
  const result = stored.find((row) => row.state_lgd_code === place.state_lgd_code) ?? stored[0];
  if (!result) {
    const candidates = pickConstituencies(segments, names);
    if (candidates.length === 0) return empty;
    return { ...empty, message: "No election result is stored for this constituency.", constituencyName: candidates[0].ac_name, constituencyNumber: candidates[0].ac_no };
  }
  const nominees = await electionNominees({
    kind: result.kind,
    year: result.year,
    stateLgdCode: result.state_lgd_code,
    stateName: place.state_name,
    acNo: result.ac_no,
  });
  return {
    matched: true,
    message: "",
    election: result.election_name,
    year: result.year,
    constituencyName: result.constituency_name,
    constituencyNumber: result.ac_no,
    winner: result.winner_name,
    party: result.party,
    nominees,
  };
}

async function latestIncomeTaxSnapshot(): Promise<{ id: string; calendar_year: number; month_label: string; source_url: string; fetched_at: string } | undefined> {
  return one(
    `SELECT id, calendar_year, month_label, source_url, fetched_at
     FROM income_tax_snapshots
     ORDER BY calendar_year DESC, fetched_at DESC
     LIMIT 1`,
  );
}

async function incomeTaxSummary(stateLgdCode: number): Promise<{
  period: string;
  sourceUrl: string;
  filingCount: number | null;
  note: string | null;
} | null> {
  const snapshot = await latestIncomeTaxSnapshot();
  if (!snapshot) return null;
  const matched = await one<{ total: string; names: string }>(
    `SELECT COALESCE(sum(filing_count), 0)::text AS total, string_agg(source_name, ' + ' ORDER BY source_name) AS names
     FROM income_tax_state_filings
     WHERE snapshot_id = $1 AND state_lgd_code = $2`,
    [snapshot.id, stateLgdCode],
  );
  let filingCount = Number(matched?.total ?? 0);
  let note: string | null = null;
  if (!filingCount && stateLgdCode === 38) {
    const split = await one<{ total: string; names: string }>(
      `SELECT COALESCE(sum(filing_count), 0)::text AS total, string_agg(source_name, ' + ' ORDER BY source_name) AS names
       FROM income_tax_state_filings
       WHERE snapshot_id = $1 AND state_lgd_code IS NULL AND (source_name ILIKE '%DADRA%' OR source_name ILIKE '%DAMAN%')`,
      [snapshot.id],
    );
    filingCount = Number(split?.total ?? 0);
    note = split?.names ? `Income Tax portal lists ${split.names} separately.` : null;
  }
  return {
    period: `${snapshot.month_label} ${snapshot.calendar_year}`,
    sourceUrl: snapshot.source_url,
    filingCount: filingCount > 0 ? filingCount : null,
    note,
  };
}

function memberLocationCode(value: unknown): number | undefined {
  if (value === undefined || value === null || value === "") return undefined;
  const parsed = Number(value);
  if (!Number.isInteger(parsed) || parsed < 1) throw new ApiError(400, "Invalid code", "Choose a location from the list.", "invalid_code");
  return parsed;
}

async function memberPrivacy(userId: string) {
  await query(
    `INSERT INTO profile_privacy (user_id) VALUES ($1) ON CONFLICT (user_id) DO NOTHING`,
    [userId],
  );
  const row = await one<{
    profile_visibility: string;
    photo_visibility: string;
    professional_visibility: string;
    location_visibility: string;
    activity_visibility: string;
    show_participation: boolean;
  }>("SELECT profile_visibility, photo_visibility, professional_visibility, location_visibility, activity_visibility, show_participation FROM profile_privacy WHERE user_id = $1", [userId]);
  return {
    profileVisibility: row?.profile_visibility ?? "members",
    photoVisibility: row?.photo_visibility ?? "members",
    professionalVisibility: row?.professional_visibility ?? "members",
    locationVisibility: row?.location_visibility ?? "only_me",
    activityVisibility: row?.activity_visibility ?? "only_me",
    showParticipation: row?.show_participation === true,
    note: "Public and registered members see the same fields in this app, because every signed-in person is a member. Only me hides a field from other members. Poll choices stay separate from the voter record. This setting does not add cryptographic anonymity.",
  };
}

async function memberActivity(userId: string) {
  const row = await one<{ posts: number; comments: number; polls: number; saved: number; followers: number; following: number }>(
    `SELECT
       (SELECT count(*)::int FROM posts WHERE author_id = $1 AND status = 'Published') AS posts,
       (SELECT count(*)::int FROM comments WHERE author_id = $1 AND status = 'Published') AS comments,
       (SELECT count(*)::int FROM poll_eligibilities WHERE user_id = $1) AS polls,
       (SELECT count(*)::int FROM saved_posts WHERE user_id = $1) AS saved,
       (SELECT count(*)::int FROM member_follows WHERE followee_id = $1) AS followers,
       (SELECT count(*)::int FROM member_follows WHERE follower_id = $1) AS following`,
    [userId],
  );
  return {
    discussions: row?.posts ?? 0,
    comments: row?.comments ?? 0,
    pollsParticipated: row?.polls ?? 0,
    savedPosts: row?.saved ?? 0,
    followers: row?.followers ?? 0,
    following: row?.following ?? 0,
  };
}

async function memberCivic(userId: string) {
  const profile = await one<{ state_lgd_code: number | null; village_lgd_code: number | null }>(
    "SELECT state_lgd_code, village_lgd_code FROM employee_profiles WHERE user_id = $1",
    [userId],
  );
  const empty = { assembly: null as unknown, parliament: null as unknown, schemes: [] as unknown[], manifestos: [] as unknown[], promises: null as unknown, polls: [] as unknown[] };
  if (!profile?.state_lgd_code) return empty;
  const assembly = profile.village_lgd_code ? await villageElection(profile.village_lgd_code) : null;
  let parliament: Record<string, unknown> | null = null;
  if (assembly?.matched && assembly.constituencyNumber) {
    const segment = await one<{ pc_no: number; pc_name: string }>(
      `SELECT s.pc_no, c.name AS pc_name
       FROM assembly_segments s
       JOIN lok_sabha_constituencies c ON c.state_lgd_code = s.state_lgd_code AND c.pc_no = s.pc_no
       WHERE s.state_lgd_code = $1 AND s.ac_no = $2
       LIMIT 1`,
      [profile.state_lgd_code, assembly.constituencyNumber],
    );
    if (segment) {
      const result = await one<{ winning_candidate: string; winning_party: string; runner_up_candidate: string | null; margin_votes: number | null }>(
        "SELECT winning_candidate, winning_party, runner_up_candidate, margin_votes FROM lok_sabha_results WHERE state_lgd_code = $1 AND pc_no = $2",
        [profile.state_lgd_code, segment.pc_no],
      );
      parliament = {
        constituency: segment.pc_name,
        number: segment.pc_no,
        year: 2024,
        winner: result?.winning_candidate ?? null,
        party: result?.winning_party ?? null,
        runnerUp: result?.runner_up_candidate ?? null,
        margin: result?.margin_votes ?? null,
        note: "Latest stored Lok Sabha result for the parliamentary constituency linked to this assembly segment. Not labelled as the current MP.",
      };
    }
  }
  const schemes = await query<{ scheme_name: string; level: string; description: string | null; scheme_url: string }>(
    `SELECT scheme_name, level, description, scheme_url FROM government_schemes
     WHERE state_lgd_code = $1 OR state_lgd_code IS NULL
     ORDER BY scheme_name LIMIT 8`,
    [profile.state_lgd_code],
  );
  const manifestos = await query<{ title: string; language: string; document_url: string | null; party: string | null; source_url: string | null }>(
    `SELECT m.title, m.language, m.document_url, p.abbreviation AS party, s.source_url
     FROM civic_manifestos m
     LEFT JOIN civic_parties p ON p.id = m.party_id
     LEFT JOIN civic_sources s ON s.id = m.source_id
     WHERE m.publication_status = 'published' AND m.deleted_at IS NULL AND (m.state_lgd_code = $1 OR m.state_lgd_code IS NULL)
     ORDER BY m.updated_at DESC LIMIT 8`,
    [profile.state_lgd_code],
  );
  const promiseRows = await query<{ status: string; count: number }>(
    `SELECT pr.status, count(*)::int AS count
     FROM civic_promises pr
     JOIN civic_manifestos m ON m.id = pr.manifesto_id
     WHERE pr.publication_status = 'published' AND m.publication_status = 'published'
       AND (m.state_lgd_code = $1 OR m.state_lgd_code IS NULL)
     GROUP BY pr.status`,
    [profile.state_lgd_code],
  );
  const polls = await query<{ id: string; question: string; status: string }>(
    "SELECT id, question, status FROM polls ORDER BY sequence DESC LIMIT 5",
  );
  return {
    assembly,
    parliament,
    schemes: schemes.map((row) => ({ name: row.scheme_name, level: row.level, summary: row.description, url: row.scheme_url })),
    manifestos: manifestos.map((row) => ({ title: row.title, language: row.language, party: row.party, url: row.document_url, source: row.source_url })),
    promises: promiseRows.length === 0 ? null : Object.fromEntries(promiseRows.map((row) => [row.status, row.count])),
    polls: polls.map((row) => ({ id: row.id, title: row.question, status: row.status })),
  };
}

interface ProfileLocationRow {
  display_name: string;
  city: string | null;
  experience_band: string;
  industry: string;
  bio: string | null;
  preferred_language: string;
  photo_url: string | null;
  state_lgd_code: number | null;
  state_name: string | null;
  district_lgd_code: number | null;
  district_name: string | null;
  sub_district_lgd_code: number | null;
  sub_district_name: string | null;
  village_lgd_code: number | null;
  village_name: string | null;
}

const profileLocationSql = `SELECT p.display_name, p.city, p.experience_band, p.industry, p.bio, p.preferred_language, p.photo_url,
  p.state_lgd_code, s.name_en AS state_name,
  p.district_lgd_code, d.name_en AS district_name,
  p.sub_district_lgd_code, sd.name_en AS sub_district_name,
  p.village_lgd_code, v.name_en AS village_name
  FROM employee_profiles p
  LEFT JOIN lgd_states s ON s.lgd_code = p.state_lgd_code
  LEFT JOIN lgd_districts d ON d.lgd_code = p.district_lgd_code
  LEFT JOIN lgd_sub_districts sd ON sd.lgd_code = p.sub_district_lgd_code
  LEFT JOIN lgd_villages v ON v.lgd_code = p.village_lgd_code
  WHERE p.user_id = $1`;

function profileLocation(row: ProfileLocationRow | undefined) {
  return {
    stateCode: row?.state_lgd_code ?? null,
    stateName: row?.state_name ?? null,
    districtCode: row?.district_lgd_code ?? null,
    districtName: row?.district_name ?? null,
    subDistrictCode: row?.sub_district_lgd_code ?? null,
    subDistrictName: row?.sub_district_name ?? null,
    villageCode: row?.village_lgd_code ?? null,
    villageName: row?.village_name ?? null,
  };
}

async function locationSelection(body: unknown): Promise<{ stateCode: number | null; districtCode: number | null; subDistrictCode: number | null; villageCode: number | null }> {
  const record = body && typeof body === "object" ? body as Record<string, unknown> : {};
  const stateCode = memberLocationCode(record.stateCode) ?? null;
  const districtCode = memberLocationCode(record.districtCode) ?? null;
  const subDistrictCode = memberLocationCode(record.subDistrictCode) ?? null;
  const villageCode = memberLocationCode(record.villageCode) ?? null;
  const chosen = [stateCode, districtCode, subDistrictCode, villageCode];
  if (chosen.some((code) => code !== null) && chosen.some((code) => code === null)) {
    throw new ApiError(400, "Incomplete location", "Choose a state, district, sub-district, and village.", "invalid_location");
  }
  if (stateCode && districtCode && subDistrictCode && villageCode) {
    const match = await one(
      `SELECT v.lgd_code FROM lgd_villages v
       JOIN lgd_sub_districts sd ON sd.lgd_code = v.sub_district_lgd_code
       JOIN lgd_districts d ON d.lgd_code = sd.district_lgd_code
       WHERE v.lgd_code = $1 AND sd.lgd_code = $2 AND d.lgd_code = $3 AND d.state_lgd_code = $4`,
      [villageCode, subDistrictCode, districtCode, stateCode],
    );
    if (!match) throw new ApiError(400, "Invalid location", "That village is not in the selected place.", "invalid_location");
  }
  return { stateCode, districtCode, subDistrictCode, villageCode };
}

async function exportAccount(userId: string) {
  const user = await one<{ id: string; email: string | null; phone_e164: string | null; status: string; created_at: Date }>("SELECT id, email, phone_e164, status, created_at FROM users WHERE id = $1", [userId]);
  const posts = await query("SELECT id, title, body, status, created_at FROM posts WHERE author_id = $1", [userId]);
  await query("INSERT INTO privacy_requests (id, user_id, type, status, requested_at, completed_at, completed_by_id) VALUES ($1, $2, 'Access', 'Completed', now(), now(), $2)", [crypto.randomUUID(), userId]);
  const location = await one<ProfileLocationRow>(profileLocationSql, [userId]);
  return { account: { id: user?.id, email: user?.email, phone: user?.phone_e164, status: camelEnum(user?.status ?? "Active"), createdAt: user?.created_at, location: profileLocation(location) }, posts };
}

async function deleteAccount(userId: string): Promise<void> {
  const client = await (await import("./db.js")).pool.connect();
  try {
    await client.query("BEGIN");
    await client.query("UPDATE refresh_sessions SET revoked_at = COALESCE(revoked_at, now()) WHERE user_id = $1", [userId]);
    await client.query("UPDATE posts SET status = 'DeletedByAuthor', title = 'Deleted', body = '[deleted]', deleted_at = now() WHERE author_id = $1", [userId]);
    await client.query("UPDATE comments SET status = 'DeletedByAuthor', body = '[deleted]' WHERE author_id = $1", [userId]);
    await client.query("DELETE FROM poll_eligibilities WHERE user_id = $1", [userId]);
    await client.query("DELETE FROM organization_interests WHERE user_id = $1", [userId]);
    await client.query("DELETE FROM consent_records WHERE user_id = $1", [userId]);
    await client.query("DELETE FROM employment_verifications WHERE user_id = $1", [userId]);
    await client.query("UPDATE users SET email = $2, phone_e164 = NULL, google_subject = NULL, linkedin_subject = NULL, status = 'Deleted', deleted_at = now(), updated_at = now() WHERE id = $1", [userId, `deleted-${userId.replace(/-/g, "")}@users.invalid`]);
    await client.query("COMMIT");
  } catch (error) {
    await client.query("ROLLBACK");
    throw error;
  } finally {
    client.release();
  }
}
