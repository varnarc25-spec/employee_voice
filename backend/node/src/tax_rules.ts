import crypto from "node:crypto";
import { one, query } from "./db.js";
import { ApiError } from "./security.js";

export type TaxSlab = { upTo: number; ratePercent: number };

export interface TaxRuleRow {
  id: string;
  fy_label: string;
  regime: string;
  notes: string;
  source_name: string | null;
  source_url: string | null;
  standard_deduction: string | null;
  rebate_limit: string | null;
  cess_percent: string | null;
  slabs: unknown;
  published: boolean;
  updated_at: Date;
}

const regimes = new Set(["old", "new"]);

export function presentTaxRule(row: TaxRuleRow) {
  return {
    id: row.id,
    fyLabel: row.fy_label,
    regime: row.regime,
    notes: row.notes,
    sourceName: row.source_name,
    sourceUrl: row.source_url,
    standardDeduction: row.standard_deduction == null ? null : Number(row.standard_deduction),
    rebateLimit: row.rebate_limit == null ? null : Number(row.rebate_limit),
    cessPercent: row.cess_percent == null ? null : Number(row.cess_percent),
    slabs: parseSlabs(row.slabs),
    published: row.published,
    updatedAt: row.updated_at,
  };
}

function parseSlabs(value: unknown): TaxSlab[] {
  if (!Array.isArray(value)) return [];
  return value
    .map((item) => {
      if (!item || typeof item !== "object") return null;
      const row = item as { upTo?: unknown; ratePercent?: unknown };
      const upTo = Number(row.upTo);
      const ratePercent = Number(row.ratePercent);
      if (!Number.isFinite(upTo) || upTo <= 0 || !Number.isFinite(ratePercent) || ratePercent < 0 || ratePercent > 100) return null;
      return { upTo, ratePercent };
    })
    .filter((item): item is TaxSlab => item !== null)
    .slice(0, 12);
}

function readBody(body: Record<string, unknown>) {
  const fyLabel = String(body.fyLabel ?? "").trim().slice(0, 32);
  const regime = String(body.regime ?? "").trim().toLowerCase();
  const notes = String(body.notes ?? "").trim().slice(0, 2000);
  const sourceName = String(body.sourceName ?? "").trim().slice(0, 120) || null;
  const sourceUrl = String(body.sourceUrl ?? "").trim().slice(0, 400) || null;
  if (fyLabel.length < 4) throw new ApiError(400, "Invalid year", "Enter a financial year label such as FY 2025-26.", "invalid_fy");
  if (!regimes.has(regime)) throw new ApiError(400, "Invalid regime", "Regime must be old or new.", "invalid_regime");
  if (sourceUrl && !/^https:\/\//.test(sourceUrl)) throw new ApiError(400, "Invalid source", "Source must be an https link.", "invalid_source");
  const slabs = parseSlabs(body.slabs);
  const num = (key: string) => {
    if (body[key] === null || body[key] === undefined || body[key] === "") return null;
    const value = Number(body[key]);
    if (!Number.isFinite(value) || value < 0) throw new ApiError(400, "Invalid number", `Check ${key}.`, "invalid_number");
    return value;
  };
  return {
    fyLabel,
    regime,
    notes,
    sourceName,
    sourceUrl,
    standardDeduction: num("standardDeduction"),
    rebateLimit: num("rebateLimit"),
    cessPercent: num("cessPercent"),
    slabs,
  };
}

export async function listTaxRules(publishedOnly: boolean): Promise<ReturnType<typeof presentTaxRule>[]> {
  const rows = await query<TaxRuleRow>(
    publishedOnly
      ? "SELECT * FROM tax_rule_sets WHERE published = true ORDER BY fy_label DESC, regime"
      : "SELECT * FROM tax_rule_sets ORDER BY published DESC, updated_at DESC",
  );
  return rows.map(presentTaxRule);
}

export async function createTaxRule(body: Record<string, unknown>) {
  const input = readBody(body);
  const id = crypto.randomUUID();
  await query(
    `INSERT INTO tax_rule_sets (id, fy_label, regime, notes, source_name, source_url, standard_deduction, rebate_limit, cess_percent, slabs, published, created_at, updated_at)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10::jsonb,false,now(),now())`,
    [id, input.fyLabel, input.regime, input.notes, input.sourceName, input.sourceUrl, input.standardDeduction, input.rebateLimit, input.cessPercent, JSON.stringify(input.slabs)],
  );
  const row = await one<TaxRuleRow>("SELECT * FROM tax_rule_sets WHERE id = $1", [id]);
  return presentTaxRule(row!);
}

export async function updateTaxRule(id: string, body: Record<string, unknown>) {
  const existing = await one<TaxRuleRow>("SELECT * FROM tax_rule_sets WHERE id = $1", [id]);
  if (!existing) throw new ApiError(404, "Not found", "That tax rule was not found.", "not_found");
  const input = readBody({ ...presentTaxRule(existing), ...body });
  await query(
    `UPDATE tax_rule_sets SET fy_label=$2, regime=$3, notes=$4, source_name=$5, source_url=$6, standard_deduction=$7, rebate_limit=$8, cess_percent=$9, slabs=$10::jsonb, updated_at=now()
     WHERE id=$1`,
    [id, input.fyLabel, input.regime, input.notes, input.sourceName, input.sourceUrl, input.standardDeduction, input.rebateLimit, input.cessPercent, JSON.stringify(input.slabs)],
  );
  const row = await one<TaxRuleRow>("SELECT * FROM tax_rule_sets WHERE id = $1", [id]);
  return presentTaxRule(row!);
}

export async function publishTaxRule(id: string) {
  const existing = await one<TaxRuleRow>("SELECT * FROM tax_rule_sets WHERE id = $1", [id]);
  if (!existing) throw new ApiError(404, "Not found", "That tax rule was not found.", "not_found");
  await query("UPDATE tax_rule_sets SET published = false, updated_at = now() WHERE regime = $1 AND published = true", [existing.regime]);
  await query("UPDATE tax_rule_sets SET published = true, updated_at = now() WHERE id = $1", [id]);
  const row = await one<TaxRuleRow>("SELECT * FROM tax_rule_sets WHERE id = $1", [id]);
  return presentTaxRule(row!);
}

export async function listAdminReferrals() {
  const rows = await query<{
    referral_id: string;
    code: string;
    invitee_label: string;
    invitee_phone: string | null;
    created_at: Date;
    joined_at: Date | null;
    referred_user_id: string | null;
    referrer_name: string | null;
    member_name: string | null;
    referrer_code: string | null;
  }>(
    `SELECT r.referral_id, r.code, r.invitee_label, r.invitee_phone, r.created_at, r.joined_at, r.referred_user_id,
            p.display_name AS referrer_name, m.display_name AS member_name, u.referral_code AS referrer_code
     FROM referrals r
     JOIN users u ON u.id = r.referrer_id
     LEFT JOIN employee_profiles p ON p.user_id = r.referrer_id
     LEFT JOIN employee_profiles m ON m.user_id = r.referred_user_id
     ORDER BY r.created_at DESC
     LIMIT 300`,
  );
  return rows.map((row) => ({
    referralId: row.referral_id,
    code: row.code,
    inviteeLabel: row.invitee_label,
    inviteePhone: row.invitee_phone ? `ending ${row.invitee_phone.slice(-4)}` : null,
    status: row.referred_user_id ? "joined" : "invited",
    createdAt: row.created_at,
    joinedAt: row.joined_at,
    referrerName: row.referrer_name ?? "Member",
    referrerCode: row.referrer_code,
    memberName: row.referred_user_id ? (row.member_name ?? "Member") : null,
  }));
}
