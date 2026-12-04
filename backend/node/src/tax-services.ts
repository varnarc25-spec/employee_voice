import { type NextFunction, type Request, type Response, Router } from "express";
import { randomUUID } from "node:crypto";
import { one, query } from "./db.js";
import { ApiError, ensurePublishable, normalizeIndiaPhone } from "./security.js";

const CONSENT = "tax-service-v1";
const KINDS = new Set(["assessment", "filing", "consultation", "calculator"]);
const STATUSES = ["New", "Contacted", "Qualified", "Documents pending", "Completed"];

type LeadRow = {
  id: string;
  user_id: string;
  kind: string;
  package_id: string | null;
  status: string;
  contact_name: string;
  phone: string;
  note: string;
  share_results: boolean;
  result_summary: string | null;
  created_at: Date;
  updated_at: Date;
  assigned_to: string | null;
  display_name?: string | null;
  package_name?: string | null;
};

function present(row: LeadRow, staff: boolean) {
  return {
    id: row.id,
    kind: row.kind,
    packageId: row.package_id,
    packageName: row.package_name ?? null,
    status: row.status,
    contactName: row.contact_name,
    phone: staff ? row.phone : undefined,
    note: row.note,
    shareResults: row.share_results,
    resultSummary: row.share_results ? row.result_summary : null,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    member: staff ? row.display_name ?? null : undefined,
    assignedTo: staff ? row.assigned_to : undefined,
  };
}

export function attachTaxServices(authed: Router, admin: Router, requireRole: (allowed: string[]) => (req: Request, res: Response, next: NextFunction) => void): void {
  authed.get("/tax-services/packages", async (_req, res, next) => {
    try {
      const rows = await query<{ id: string; name: string; summary: string; price_label: string }>(
        "SELECT id, name, summary, price_label FROM tax_service_packages ORDER BY sort_order",
      );
      res.json({
        consent: "I agree that Employee Voice may contact me about this tax-service request. Community posts, polls and organizing interest are not part of this request. This is not the Income Tax Department.",
        checklist: ["Form 16 from each employer this year", "Interest certificates", "Investment and capital-gains statements, if any", "Home-loan interest certificate, if claimed"],
        calendar: [
          { when: "15 Jun", what: "First advance-tax instalment for many taxpayers. Form 16 is usually available." },
          { when: "15 Sep", what: "Second advance-tax instalment." },
          { when: "15 Dec", what: "Third advance-tax instalment." },
          { when: "15 Mar", what: "Fourth advance-tax instalment." },
          { when: "31 Jul", what: "Usual ITR due date when a tax audit does not apply." },
        ],
        items: rows.map((row) => ({ id: row.id, name: row.name, summary: row.summary, priceLabel: row.price_label })),
      });
    } catch (error) { next(error); }
  });

  authed.get("/tax-services/leads", async (req, res, next) => {
    try {
      const userId = (req as { auth?: { userId: string } }).auth!.userId;
      const rows = await query<LeadRow>(
        `SELECT l.*, p.name AS package_name
         FROM tax_service_leads l
         LEFT JOIN tax_service_packages p ON p.id = l.package_id
         WHERE l.user_id = $1 ORDER BY l.created_at DESC LIMIT 20`,
        [userId],
      );
      res.json({ items: rows.map((row) => present(row, false)) });
    } catch (error) { next(error); }
  });

  authed.post("/tax-services/leads", async (req, res, next) => {
    try {
      const userId = (req as { auth?: { userId: string } }).auth!.userId;
      const body = req.body ?? {};
      if (body.consent !== true) throw new ApiError(400, "Consent required", "Tick the tax-service consent before sending a request.", "tax_consent_required");
      const kind = String(body.kind || "");
      if (!KINDS.has(kind)) throw new ApiError(400, "Unknown request", "Choose an assessment, filing help, or a consultation.", "invalid_tax_kind");
      const contactName = String(body.contactName || "").trim().slice(0, 120);
      const note = String(body.note || "").trim().slice(0, 1000);
      if (contactName.length < 2) throw new ApiError(400, "Name required", "Enter the name we should use when we call.", "invalid_name");
      ensurePublishable(`${contactName}\n${note}\n${body.resultSummary || ""}`);
      const phone = normalizeIndiaPhone(String(body.phone || ""));
      const share = body.shareResults === true;
      const summary = share ? String(body.resultSummary || "").trim().slice(0, 500) : null;
      const packageId = body.packageId ? String(body.packageId) : null;
      if (packageId) {
        const pack = await one("SELECT id FROM tax_service_packages WHERE id = $1", [packageId]);
        if (!pack) throw new ApiError(400, "Unknown package", "Choose a listed service.", "invalid_package");
      }
      const id = randomUUID();
      const now = new Date();
      await query(
        `INSERT INTO tax_service_leads
          (id, user_id, kind, package_id, status, contact_name, phone, note, share_results, result_summary, consent_version, created_at, updated_at)
         VALUES ($1,$2,$3,$4,'New',$5,$6,$7,$8,$9,$10,$11,$11)`,
        [id, userId, kind, packageId, contactName, phone, note, share, summary, CONSENT, now],
      );
      res.status(201).json({ id, status: "New" });
    } catch (error) { next(error); }
  });

  const taxStaff = requireRole(["Administrator", "TaxOfficer"]);
  admin.get("/tax-services/summary", taxStaff, async (_req, res, next) => {
    try {
      const rows = await query<{ status: string; count: string }>("SELECT status, count(*)::text AS count FROM tax_service_leads GROUP BY status");
      const counts = Object.fromEntries(STATUSES.map((status) => [status, 0]));
      for (const row of rows) counts[row.status] = Number(row.count);
      const total = Object.values(counts).reduce((sum, value) => sum + value, 0);
      res.json({ total, counts });
    } catch (error) { next(error); }
  });

  admin.get("/tax-services/leads", taxStaff, async (_req, res, next) => {
    try {
      const rows = await query<LeadRow>(
        `SELECT l.*, p.name AS package_name, ep.display_name
         FROM tax_service_leads l
         LEFT JOIN tax_service_packages p ON p.id = l.package_id
         LEFT JOIN employee_profiles ep ON ep.user_id = l.user_id
         ORDER BY l.created_at DESC LIMIT 200`,
      );
      res.json({ items: rows.map((row) => present(row, true)) });
    } catch (error) { next(error); }
  });

  admin.post("/tax-services/leads/:id", taxStaff, async (req, res, next) => {
    try {
      const actor = (req as { auth?: { userId: string } }).auth!.userId;
      const id = String(req.params.id);
      const existing = await one<{ id: string }>("SELECT id FROM tax_service_leads WHERE id = $1", [id]);
      if (!existing) throw new ApiError(404, "Not found", "That tax request does not exist.", "not_found");
      const status = req.body?.status ? String(req.body.status) : null;
      if (status && !STATUSES.includes(status)) throw new ApiError(400, "Unknown status", "Use a listed pipeline status.", "invalid_status");
      if (status) await query("UPDATE tax_service_leads SET status = $2, updated_at = now() WHERE id = $1", [id, status]);
      const note = String(req.body?.note || "").trim().slice(0, 1000);
      if (note) {
        ensurePublishable(note);
        await query("INSERT INTO tax_lead_notes (id, lead_id, actor_id, body, created_at) VALUES ($1,$2,$3,$4,now())", [randomUUID(), id, actor, note]);
        await query("UPDATE tax_service_leads SET updated_at = now() WHERE id = $1", [id]);
      }
      res.json({ ok: true });
    } catch (error) { next(error); }
  });
}
