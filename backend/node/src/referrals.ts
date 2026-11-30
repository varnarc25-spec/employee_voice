import crypto from "node:crypto";
import { config } from "./config.js";
import { one, query } from "./db.js";
import { ApiError, ensurePublishable, normalizeIndiaPhone } from "./security.js";

const alphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ";

export function normalizeReferralToken(raw: string): string {
  return raw.trim().toUpperCase().replace(/[^A-Z0-9-]/g, "");
}

function randomChars(length: number): string {
  let out = "";
  const bytes = crypto.randomBytes(length);
  for (let i = 0; i < length; i++) out += alphabet[bytes[i]! % alphabet.length];
  return out;
}

export function newMemberCode(): string {
  return randomChars(8);
}

export function newShareId(memberCode: string): string {
  return `${memberCode}-${randomChars(4)}`;
}

export async function ensureMemberCode(userId: string): Promise<string> {
  const existing = await one<{ referral_code: string | null }>("SELECT referral_code FROM users WHERE id = $1", [userId]);
  if (existing?.referral_code) return existing.referral_code;
  for (let attempt = 0; attempt < 8; attempt++) {
    const code = newMemberCode();
    try {
      await query("UPDATE users SET referral_code = $2, updated_at = now() WHERE id = $1 AND referral_code IS NULL", [userId, code]);
      const saved = await one<{ referral_code: string | null }>("SELECT referral_code FROM users WHERE id = $1", [userId]);
      if (saved?.referral_code) return saved.referral_code;
    } catch {
      // unique collision, retry
    }
  }
  throw new ApiError(500, "Unexpected error", "A referral code could not be created.", "internal_error");
}

function shareText(referralId: string): string {
  const join = `${config.publicBaseUrl.replace(/\/$/, "")}/auth/continue?ref=${encodeURIComponent(referralId)}`;
  return `Join me on Employee Voice India, an independent community for IT employees in India.\nReferral ID: ${referralId}\n${join}`;
}

export async function listMyReferrals(userId: string): Promise<{
  code: string;
  shareText: string;
  items: Array<{
    referralId: string;
    inviteeLabel: string;
    status: "invited" | "joined";
    createdAt: Date;
    joinedAt: Date | null;
    memberName: string | null;
  }>;
}> {
  const code = await ensureMemberCode(userId);
  const rows = await query<{
    referral_id: string;
    invitee_label: string;
    created_at: Date;
    joined_at: Date | null;
    referred_user_id: string | null;
    display_name: string | null;
  }>(
    `SELECT r.referral_id, r.invitee_label, r.created_at, r.joined_at, r.referred_user_id, p.display_name
     FROM referrals r
     LEFT JOIN employee_profiles p ON p.user_id = r.referred_user_id
     WHERE r.referrer_id = $1
     ORDER BY r.created_at DESC`,
    [userId],
  );
  return {
    code,
    shareText: shareText(code),
    items: rows.map((row) => ({
      referralId: row.referral_id,
      inviteeLabel: row.invitee_label,
      status: row.referred_user_id ? "joined" : "invited",
      createdAt: row.created_at,
      joinedAt: row.joined_at,
      memberName: row.referred_user_id ? (row.display_name ?? "Member") : null,
    })),
  };
}

export async function createInvite(userId: string, inviteeLabelRaw: unknown, phoneRaw: unknown): Promise<{
  referralId: string;
  shareText: string;
  inviteeLabel: string;
}> {
  const inviteeLabel = String(inviteeLabelRaw ?? "").trim();
  if (inviteeLabel.length < 2 || inviteeLabel.length > 40) {
    throw new ApiError(400, "Invalid name", "Enter 2 to 40 characters for who you are sharing with.", "invalid_invitee");
  }
  ensurePublishable(inviteeLabel);
  const phone = phoneRaw ? normalizeIndiaPhone(String(phoneRaw)) : null;
  const code = await ensureMemberCode(userId);
  for (let attempt = 0; attempt < 8; attempt++) {
    const referralId = newShareId(code);
    try {
      await query(
        `INSERT INTO referrals (id, referrer_id, referral_id, code, invitee_label, invitee_phone, created_at)
         VALUES ($1, $2, $3, $4, $5, $6, now())`,
        [crypto.randomUUID(), userId, referralId, code, inviteeLabel, phone],
      );
      return { referralId, shareText: shareText(referralId), inviteeLabel };
    } catch {
      // unique collision
    }
  }
  throw new ApiError(500, "Unexpected error", "A referral ID could not be created.", "internal_error");
}

export async function attachSignupReferral(newUserId: string, raw: unknown): Promise<void> {
  const token = normalizeReferralToken(String(raw ?? ""));
  if (!token) return;
  const already = await one<{ id: string }>("SELECT id FROM referrals WHERE referred_user_id = $1", [newUserId]);
  if (already) return;
  const byShare = await one<{ id: string; referrer_id: string; referred_user_id: string | null }>(
    "SELECT id, referrer_id, referred_user_id FROM referrals WHERE referral_id = $1",
    [token],
  );
  if (byShare) {
    if (byShare.referrer_id === newUserId) return;
    if (byShare.referred_user_id) return;
    await query("UPDATE referrals SET referred_user_id = $2, joined_at = now() WHERE id = $1 AND referred_user_id IS NULL", [byShare.id, newUserId]);
    return;
  }
  const owner = await one<{ id: string }>("SELECT id FROM users WHERE referral_code = $1 AND status <> 'Deleted'", [token]);
  if (!owner || owner.id === newUserId) return;
  await query(
    `INSERT INTO referrals (id, referrer_id, referral_id, code, invitee_label, referred_user_id, created_at, joined_at)
     VALUES ($1, $2, $3, $4, 'Joined with your code', $5, now(), now())`,
    [crypto.randomUUID(), owner.id, newShareId(token), token, newUserId],
  );
}
