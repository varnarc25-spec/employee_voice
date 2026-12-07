import fs from "node:fs";
import path from "node:path";
import readline from "node:readline";
import zlib from "node:zlib";
import { pool } from "./db.js";

interface NominationRow {
  code: string;
  name: string;
  party: string;
  status: string;
  place: string;
  photo: string;
  profile: string;
}

function parseCsvLine(line: string): string[] {
  const cells: string[] = [];
  let current = "";
  let quoted = false;
  for (let i = 0; i < line.length; i += 1) {
    const char = line[i];
    if (quoted) {
      if (char === "\"" && line[i + 1] === "\"") {
        current += "\"";
        i += 1;
      } else if (char === "\"") {
        quoted = false;
      } else {
        current += char;
      }
    } else if (char === "\"") {
      quoted = true;
    } else if (char === ",") {
      cells.push(current);
      current = "";
    } else {
      current += char;
    }
  }
  cells.push(current);
  return cells;
}

export async function loadEciCandidatesIfEmpty(): Promise<void> {
  const existing = await pool.query<{ n: number }>("SELECT count(*)::int AS n FROM eci.nominations");
  if ((existing.rows[0]?.n ?? 0) > 0) return;
  const file = path.join(process.cwd(), "data", "eci-candidates.csv.gz");
  if (!fs.existsSync(file)) return;

  const elections = new Map<number, { name: string; year: number }>();
  const segments = new Map<number, { electionId: number; code: string; house: string; kind: string; category: number }>();
  const parties = new Set<string>();
  const states = new Set<string>();
  const constituencies = new Map<string, { state: string; house: string; name: string }>();
  const nominations: NominationRow[] = [];

  const lines = readline.createInterface({
    input: fs.createReadStream(file).pipe(zlib.createGunzip()),
    crlfDelay: Infinity,
  });
  let header = true;
  for await (const line of lines) {
    if (header) {
      header = false;
      continue;
    }
    if (!line.trim()) continue;
    const [election, , code, name, party, status, state, constituency, photo, profile] = parseCsvLine(line);
    const parts = (code ?? "").split("-");
    if (parts.length !== 5 || !profile || !state || !constituency) continue;
    const electionId = Number(parts[0]);
    const segmentId = Number(parts[4]);
    const year = Number((election.match(/20\d{2}/) ?? ["0"])[0]);
    const place = `${state}|${parts[1]}|${constituency}`;
    elections.set(electionId, { name: election, year });
    segments.set(segmentId, { electionId, code, house: parts[1], kind: parts[2], category: Number(parts[3]) });
    parties.add(party);
    states.add(state);
    constituencies.set(place, { state, house: parts[1], name: constituency });
    nominations.push({ code, name, party, status, place, photo: photo ?? "", profile });
  }

  console.info("importing %s candidate affidavits", nominations.length);
  const client = await pool.connect();
  try {
    await client.query("BEGIN");
    for (const [id, row] of elections) {
      await client.query(
        "INSERT INTO eci.elections (id, name, year) VALUES ($1, $2, $3) ON CONFLICT (id) DO NOTHING",
        [id, row.name, row.year],
      );
    }
    for (const [id, row] of segments) {
      await client.query(
        `INSERT INTO eci.election_segments (id, election_id, code, house, poll_kind, category_code)
         VALUES ($1, $2, $3, $4, $5, $6) ON CONFLICT (id) DO NOTHING`,
        [id, row.electionId, row.code, row.house, row.kind, row.category],
      );
    }
    for (const name of parties) {
      await client.query("INSERT INTO eci.parties (name) VALUES ($1) ON CONFLICT (name) DO NOTHING", [name]);
    }
    for (const name of states) {
      await client.query("INSERT INTO eci.states (name) VALUES ($1) ON CONFLICT (name) DO NOTHING", [name]);
    }
    for (const row of constituencies.values()) {
      await client.query(
        `INSERT INTO eci.constituencies (state_id, house, name)
         SELECT id, $2, $3 FROM eci.states WHERE name = $1
         ON CONFLICT (state_id, house, name) DO NOTHING`,
        [row.state, row.house, row.name],
      );
    }
    const chunk = 200;
    for (let index = 0; index < nominations.length; index += chunk) {
      const slice = nominations.slice(index, index + chunk);
      const values: unknown[] = [];
      const tuples = slice.map((row, rowIndex) => {
        const base = rowIndex * 7;
        values.push(row.code, row.name, row.party, row.status, row.place, row.photo, row.profile);
        return `($${base + 1}::text, $${base + 2}::text, $${base + 3}::text, $${base + 4}::text, $${base + 5}::text, $${base + 6}::text, $${base + 7}::text)`;
      });
      await client.query(
        `INSERT INTO eci.nominations (segment_id, name, party_id, status, constituency_id, photo_url, profile_url)
         SELECT seg.id, v.name, p.id, v.status, c.id, NULLIF(v.photo, ''), v.profile
         FROM (VALUES ${tuples.join(",")}) AS v(code, name, party, status, place, photo, profile)
         JOIN eci.election_segments seg ON seg.code = v.code
         JOIN eci.parties p ON p.name = v.party
         JOIN eci.states s ON s.name = split_part(v.place, '|', 1)
         JOIN eci.constituencies c
           ON c.state_id = s.id
          AND c.house = split_part(v.place, '|', 2)
          AND c.name = substring(v.place from '^[^|]*\\|[^|]*\\|(.*)$')
         ON CONFLICT (profile_url) DO NOTHING`,
        values,
      );
    }
    await client.query("COMMIT");
    console.info("candidate affidavit import finished");
  } catch (error) {
    await client.query("ROLLBACK");
    throw error;
  } finally {
    client.release();
  }
}
