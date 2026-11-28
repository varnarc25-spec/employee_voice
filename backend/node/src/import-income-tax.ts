import { pool } from "./db.js";

const sourceBase = "https://eportal.incometax.gov.in/iec/efilingstatisticsgenerator/getStatistics";

type FormRow = { headerName?: string; dataList?: string[] };
type TableBlock = { tableCaption?: string; forms?: FormRow[] };
type TabBlock = { tabCaption?: string; tableData?: TableBlock[] };
type StatisticsBody = { statistics?: TabBlock[] };

function sourceUrl(year: number, month: string, isHistory: boolean): string {
  const url = new URL(sourceBase);
  url.searchParams.set("year", String(year));
  url.searchParams.set("month", month);
  url.searchParams.set("isHistoryData", String(isHistory));
  return url.toString();
}

function stateKey(name: string): string {
  return name
    .toLowerCase()
    .replace(/\(ut\)/g, " ")
    .replace(/&/g, " and ")
    .replace(/tamilnadu/g, "tamil nadu")
    .replace(/\bthe\b/g, " ")
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
}

export async function importIncomeTax(body: StatisticsBody, year: number, month: string, isHistory: boolean, url: string): Promise<{ rows: number; states: number; matched: number }> {
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    const snapshot = await client.query<{ id: string }>(
      `INSERT INTO income_tax_snapshots (id, calendar_year, month_label, is_history, source_url, fetched_at)
       VALUES (gen_random_uuid(), $1, $2, $3, $4, now())
       ON CONFLICT (calendar_year, month_label, is_history)
       DO UPDATE SET source_url = EXCLUDED.source_url, fetched_at = now()
       RETURNING id`,
      [year, month, isHistory, url],
    );
    const snapshotId = snapshot.rows[0]?.id;
    if (!snapshotId) throw new Error("Income tax snapshot was not stored.");
    await client.query("DELETE FROM income_tax_statistic_rows WHERE snapshot_id = $1", [snapshotId]);
    await client.query("DELETE FROM income_tax_state_filings WHERE snapshot_id = $1", [snapshotId]);

    const states = await client.query<{ lgd_code: number; name_en: string }>("SELECT lgd_code, name_en FROM lgd_states");
    const byKey = new Map(states.rows.map((row) => [stateKey(row.name_en), row.lgd_code]));
    let rowCount = 0;
    let stateCount = 0;
    let matched = 0;

    for (const tab of body.statistics ?? []) {
      const tabCaption = tab.tabCaption?.trim() || "Statistics";
      for (const table of tab.tableData ?? []) {
        const tableCaption = table.tableCaption?.trim() || tabCaption;
        const forms = table.forms ?? [];
        for (let index = 0; index < forms.length; index += 1) {
          const header = forms[index]?.headerName?.trim();
          const values = (forms[index]?.dataList ?? []).map((value) => value.trim()).filter(Boolean);
          if (!header || values.length === 0) continue;
          await client.query(
            `INSERT INTO income_tax_statistic_rows (snapshot_id, tab_caption, table_caption, row_order, header_name, values)
             VALUES ($1, $2, $3, $4, $5, $6::jsonb)`,
            [snapshotId, tabCaption, tableCaption, index, header, JSON.stringify(values)],
          );
          rowCount += 1;
          if (tabCaption === "State wise filing count") {
            const count = Number(values[0]?.replace(/,/g, ""));
            if (!Number.isFinite(count)) continue;
            const lgd = byKey.get(stateKey(header)) ?? null;
            if (lgd) matched += 1;
            await client.query(
              `INSERT INTO income_tax_state_filings (snapshot_id, source_name, filing_count, state_lgd_code)
               VALUES ($1, $2, $3, $4)`,
              [snapshotId, header, count, lgd],
            );
            stateCount += 1;
          }
        }
      }
    }
    await client.query("COMMIT");
    return { rows: rowCount, states: stateCount, matched };
  } catch (error) {
    await client.query("ROLLBACK");
    throw error;
  } finally {
    client.release();
  }
}

const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const requestMonth: Record<string, string> = { Mar: "March", Apr: "April", Jun: "June", Jul: "July" };

function rowCount(body: StatisticsBody): number {
  return (body.statistics ?? []).reduce((sum, tab) => sum + (tab.tableData ?? []).reduce((inner, table) => inner + (table.forms?.length ?? 0), 0), 0);
}

async function storeMonth(year: number, month: string, isHistory: boolean): Promise<"stored" | "empty" | "unavailable"> {
  const url = sourceUrl(year, requestMonth[month] ?? month, isHistory);
  let response: Response;
  try {
    response = await fetch(url, { headers: { accept: "application/json" } });
  } catch (error) {
    console.log(`${year} ${month} request failed: ${error instanceof Error ? error.message : "unknown error"}`);
    return "unavailable";
  }
  if (!response.ok) {
    console.log(`${year} ${month} unavailable: ${response.status}`);
    return "unavailable";
  }
  const text = await response.text();
  let body: StatisticsBody;
  try {
    body = JSON.parse(text) as StatisticsBody;
  } catch {
    console.log(`${year} ${month} unavailable: response was not JSON`);
    return "unavailable";
  }
  if (rowCount(body) === 0) {
    console.log(`${year} ${month} empty`);
    return "empty";
  }
  const result = await importIncomeTax(body, year, month, isHistory, url);
  console.log(`${year} ${month} stored ${result.rows} rows, ${result.states} states, ${result.matched} matched`);
  return "stored";
}

const range = process.argv.includes("--range");
const fromYear = range ? Number(process.argv[process.argv.indexOf("--range") + 1] ?? 2012) : Number(process.argv[2] ?? 2026);
const toYear = range ? Number(process.argv[process.argv.indexOf("--range") + 2] ?? fromYear) : fromYear;
const monthList = process.argv.includes("--months")
  ? (process.argv[process.argv.indexOf("--months") + 1] ?? "").split(",").map((value) => value.trim()).filter(Boolean)
  : null;
const onlyMonth = range ? null : (process.argv[3] ?? "Jan");
const isHistory = process.argv.includes("--history");

let stored = 0;
let unavailable = 0;
for (let year = fromYear; year <= toYear; year += 1) {
  for (const month of monthList ?? (onlyMonth ? [onlyMonth] : months)) {
    const outcome = await storeMonth(year, month, isHistory);
    if (outcome === "stored") stored += 1;
    if (outcome === "unavailable") unavailable += 1;
  }
}
console.log(`Finished ${fromYear}–${toYear}: ${stored} months stored, ${unavailable} months unavailable.`);
await pool.end();
