import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import pg from "pg";
import { config } from "./config.js";

const { Pool } = pg;

export const pool = new Pool({ connectionString: config.databaseUrl });

export async function query<T extends pg.QueryResultRow>(text: string, params: unknown[] = []): Promise<T[]> {
  const result = await pool.query<T>(text, params);
  return result.rows;
}

export async function one<T extends pg.QueryResultRow>(text: string, params: unknown[] = []): Promise<T | undefined> {
  const rows = await query<T>(text, params);
  return rows[0];
}

export async function exec(text: string, params: unknown[] = []): Promise<number> {
  const result = await pool.query(text, params);
  return result.rowCount ?? 0;
}

export async function migrate(): Promise<void> {
  const dir = path.dirname(fileURLToPath(import.meta.url));
  await pool.query(fs.readFileSync(path.join(dir, "schema.sql"), "utf8"));
  const count = await one<{ n: string }>("SELECT count(*)::text AS n FROM lgd_sub_districts");
  if (Number(count?.n ?? 0) === 0) {
    await pool.query(fs.readFileSync(path.join(dir, "lgd-subdistricts.sql"), "utf8"));
  }
  const villages = await one<{ n: string }>("SELECT count(*)::text AS n FROM lgd_villages");
  if (Number(villages?.n ?? 0) === 0) {
    await pool.query(fs.readFileSync(path.join(dir, "lgd-villages.sql"), "utf8"));
  }
  const { loadEciCandidatesIfEmpty } = await import("./load-eci-candidates.js");
  await loadEciCandidatesIfEmpty();
}

export async function nextSequence(): Promise<string> {
  const row = await one<{ next: string }>("SELECT nextval('content_sequence')::text AS next");
  return row?.next ?? "1";
}
