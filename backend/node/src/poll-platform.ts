import crypto from "node:crypto";
import express, { type RequestHandler, type Router } from "express";
import { one, query } from "./db.js";
import { ApiError, ensurePublishable } from "./security.js";
import { insertConfiguredPoll } from "./poll-engine.js";

interface AuthedRequest {
  auth?: { userId: string };
  params: Record<string, string>;
  body?: Record<string, unknown>;
  query: Record<string, unknown>;
}

const transitions: Record<string, string[]> = {
  Draft: ["UnderReview", "Open", "Archived"],
  UnderReview: ["Open", "Rejected", "Draft"],
  Rejected: ["Draft", "Archived"],
  Scheduled: ["Open", "Archived"],
  Open: ["Paused", "Closed", "Archived"],
  Paused: ["Open", "Closed", "Archived"],
  Closed: ["Archived"],
  Archived: [],
};

async function move(pollId: string, actorId: string, to: string, note?: string): Promise<void> {
  const poll = await one<{ status: string }>("SELECT status FROM polls WHERE id = $1", [pollId]);
  if (!poll) throw new ApiError(404, "Not found", "That poll was not found.", "not_found");
  const allowed = transitions[poll.status] ?? [];
  if (!allowed.includes(to)) throw new ApiError(409, "Invalid status", `A ${poll.status} poll cannot move to ${to}.`, "invalid_status");
  await query("UPDATE polls SET status = $2, review_note = COALESCE($3, review_note), closed_at = CASE WHEN $2 = 'Closed' THEN now() ELSE closed_at END WHERE id = $1", [pollId, to, note ?? null]);
  await query("INSERT INTO poll_status_history (id, poll_id, actor_id, from_status, to_status, note) VALUES ($1, $2, $3, $4, $5, $6)", [crypto.randomUUID(), pollId, actorId, poll.status, to, note ?? null]);
}

export function attachPollPlatform(authed: Router, admin: Router, moderator: RequestHandler): void {
  const desk = express.Router();
  desk.use(moderator);
  admin.use(desk);
  authed.get("/polls/flags", async (_req, res, next) => {
    try { res.json({ items: await query("SELECT key, enabled, note FROM poll_feature_flags ORDER BY key") }); } catch (error) { next(error); }
  });

  authed.get("/me/poll-bookmarks", async (req, res, next) => {
    try {
      const userId = (req as AuthedRequest).auth!.userId;
      res.json({ items: await query("SELECT p.id, p.question, p.status FROM poll_bookmarks b JOIN polls p ON p.id = b.poll_id WHERE b.user_id = $1 ORDER BY b.created_at DESC", [userId]) });
    } catch (error) { next(error); }
  });

  authed.post("/polls/:id/bookmark", async (req, res, next) => {
    try {
      await query("INSERT INTO poll_bookmarks (user_id, poll_id) VALUES ($1, $2) ON CONFLICT DO NOTHING", [(req as AuthedRequest).auth!.userId, req.params.id]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.delete("/polls/:id/bookmark", async (req, res, next) => {
    try {
      await query("DELETE FROM poll_bookmarks WHERE user_id = $1 AND poll_id = $2", [(req as AuthedRequest).auth!.userId, req.params.id]);
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.get("/me/poll-participation", async (req, res, next) => {
    try {
      const userId = (req as AuthedRequest).auth!.userId;
      const items = await query("SELECT p.id, p.question, p.status, e.voted_at FROM poll_eligibilities e JOIN polls p ON p.id = e.poll_id WHERE e.user_id = $1 ORDER BY e.voted_at DESC", [userId]);
      res.json({ items, note: "This list shows that you took part. The selected answer is stored without your account id, so it cannot be shown back to you." });
    } catch (error) { next(error); }
  });

  authed.get("/me/polls", async (req, res, next) => {
    try {
      const userId = (req as AuthedRequest).auth!.userId;
      res.json({ items: await query("SELECT id, question, status, format, closes_at FROM polls WHERE author_id = $1 ORDER BY created_at DESC LIMIT 50", [userId]) });
    } catch (error) { next(error); }
  });

  authed.get("/polls/:id/comments", async (req, res, next) => {
    try {
      const items = await query(
        `SELECT c.id, c.body, c.created_at, p.display_name
         FROM poll_comments c JOIN employee_profiles p ON p.user_id = c.user_id
         WHERE c.poll_id = $1 ORDER BY c.created_at`,
        [req.params.id],
      );
      res.json({ items });
    } catch (error) { next(error); }
  });

  authed.post("/polls/:id/comments", async (req, res, next) => {
    try {
      const body = String((req as AuthedRequest).body?.body ?? "").trim();
      if (body.length < 1 || body.length > 500) throw new ApiError(400, "Invalid comment", "Write a comment of up to 500 characters.", "invalid_comment");
      ensurePublishable(body);
      await query("INSERT INTO poll_comments (id, poll_id, user_id, body) VALUES ($1, $2, $3, $4)", [crypto.randomUUID(), req.params.id, (req as AuthedRequest).auth!.userId, body]);
      res.sendStatus(201);
    } catch (error) { next(error); }
  });

  authed.put("/polls/:id/draft", async (req, res, next) => {
    try {
      const userId = (req as AuthedRequest).auth!.userId;
      await query(
        `INSERT INTO poll_response_drafts (user_id, poll_id, payload, updated_at) VALUES ($1, $2, $3::jsonb, now())
         ON CONFLICT (user_id, poll_id) DO UPDATE SET payload = EXCLUDED.payload, updated_at = now()`,
        [userId, req.params.id, JSON.stringify((req as AuthedRequest).body?.answers ?? [])],
      );
      res.sendStatus(204);
    } catch (error) { next(error); }
  });

  authed.get("/polls/:id/draft", async (req, res, next) => {
    try {
      const row = await one("SELECT payload, updated_at FROM poll_response_drafts WHERE user_id = $1 AND poll_id = $2", [(req as AuthedRequest).auth!.userId, req.params.id]);
      res.json(row ?? { payload: [], updated_at: null });
    } catch (error) { next(error); }
  });

  desk.get("/polls/dashboard", async (_req, res, next) => {
    try {
      const counts = await query<{ status: string; count: string }>("SELECT status, count(*)::text AS count FROM polls GROUP BY status");
      const responses = await one<{ count: string }>("SELECT count(*)::text AS count FROM poll_answers");
      const people = await one<{ count: string }>("SELECT count(DISTINCT user_id)::text AS count FROM poll_eligibilities");
      res.json({
        byStatus: Object.fromEntries(counts.map((row) => [row.status, Number(row.count)])),
        answerRows: Number(responses?.count ?? 0),
        participatingAccounts: Number(people?.count ?? 0),
        note: "Counts come from the database. Sample polls are included until they are archived. This is not a public-opinion estimate.",
      });
    } catch (error) { next(error); }
  });

  desk.get("/polls/:id/history", async (req, res, next) => {
    try { res.json({ items: await query("SELECT from_status, to_status, note, created_at FROM poll_status_history WHERE poll_id = $1 ORDER BY created_at", [req.params.id]) }); } catch (error) { next(error); }
  });

  desk.get("/polls/:id/report.json", async (req, res, next) => {
    try {
      const poll = await one("SELECT id, question, status, format, result_cache FROM polls WHERE id = $1", [req.params.id]);
      if (!poll) throw new ApiError(404, "Not found", "That poll was not found.", "not_found");
      res.json({ ...poll, methodology: "Aggregates only. No member identity. Groups under 5 are omitted from geography. Not an official survey." });
    } catch (error) { next(error); }
  });

  desk.post("/polls/:id/pause", async (req, res, next) => {
    try { await move(req.params.id, (req as AuthedRequest).auth!.userId, "Paused", String((req as AuthedRequest).body?.note ?? "")); res.sendStatus(204); } catch (error) { next(error); }
  });
  desk.post("/polls/:id/resume", async (req, res, next) => {
    try { await move(req.params.id, (req as AuthedRequest).auth!.userId, "Open", String((req as AuthedRequest).body?.note ?? "")); res.sendStatus(204); } catch (error) { next(error); }
  });
  desk.post("/polls/:id/archive", async (req, res, next) => {
    try { await move(req.params.id, (req as AuthedRequest).auth!.userId, "Archived", String((req as AuthedRequest).body?.note ?? "")); res.sendStatus(204); } catch (error) { next(error); }
  });
  desk.post("/polls/:id/reject", async (req, res, next) => {
    try { await move(req.params.id, (req as AuthedRequest).auth!.userId, "Rejected", String((req as AuthedRequest).body?.note ?? "")); res.sendStatus(204); } catch (error) { next(error); }
  });

  desk.post("/polls/:id/approve", async (req, res, next) => {
    try { await move(req.params.id, (req as AuthedRequest).auth!.userId, "Open", String((req as AuthedRequest).body?.note ?? "")); res.sendStatus(204); } catch (error) { next(error); }
  });

  desk.post("/polls/:id/duplicate", async (req, res, next) => {
    try {
      const poll = await one<{ question: string; format: string; config: { questions?: { text: string; type: string; options?: { label: string }[] }[] } }>("SELECT question, format, config FROM polls WHERE id = $1", [req.params.id]);
      if (!poll) throw new ApiError(404, "Not found", "That poll was not found.", "not_found");
      const questions = (poll.config?.questions ?? []).map((question) => ({ format: question.type, text: question.text, options: (question.options ?? []).map((option) => option.label) }));
      const id = await insertConfiguredPoll((req as AuthedRequest).auth!.userId, { questions: questions.length ? questions : [{ format: poll.format, text: poll.question, options: ["Yes", "No"] }], days: 3 }, true);
      await query("UPDATE polls SET status = 'Draft' WHERE id = $1", [id]);
      res.status(201).json({ id });
    } catch (error) { next(error); }
  });
}

export async function assertPollEligibility(userId: string, pollId: string): Promise<void> {
  const poll = await one<{ audience: string; state_lgd_code: number | null; status: string }>("SELECT audience, state_lgd_code, status FROM polls WHERE id = $1", [pollId]);
  if (!poll || !["Open"].includes(poll.status)) throw new ApiError(409, "Poll closed", "This poll is not open.", "poll_closed");
  if (poll.audience === "verified") {
    const verified = await one("SELECT id FROM employment_verifications WHERE user_id = $1 AND status = 'Verified'", [userId]);
    if (!verified) throw new ApiError(403, "Not eligible", "This poll is limited to members with a verified employment record.", "ineligible");
  }
  if (poll.state_lgd_code) {
    const profile = await one<{ state_lgd_code: number | null }>("SELECT state_lgd_code FROM employee_profiles WHERE user_id = $1", [userId]);
    if (profile?.state_lgd_code !== poll.state_lgd_code) throw new ApiError(403, "Not eligible", "This poll is limited to members in the selected state.", "ineligible");
  }
}
