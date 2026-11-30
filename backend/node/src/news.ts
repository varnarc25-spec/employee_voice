import crypto from "node:crypto";
import type { Router } from "express";
import { ApiError } from "./security.js";
import { exec, one, query } from "./db.js";

type SourceRow = {
  id: string;
  name: string;
  source_type: string;
  feed_url: string;
  website: string | null;
  default_category: string;
  publish_mode: string;
  daily_limit: number;
  usage_note: string;
  etag: string | null;
  last_modified: string | null;
};

const postCategories = new Set(["Salary", "Layoffs", "WorkingHours", "CareerGrowth", "WorkplaceTreatment", "Benefits", "EmployeeRights"]);

const seedSources = [
  {
    name: "Press Information Bureau",
    sourceType: "rss",
    feedUrl: "https://pib.gov.in/RssMain.aspx?Lang=1&Regid=3",
    website: "https://pib.gov.in",
    category: "EmployeeRights",
    note: "Store the headline and a short description only. Readers open the original release.",
  },
  {
    name: "Reserve Bank of India press releases",
    sourceType: "rss",
    feedUrl: "https://www.rbi.org.in/pressreleases_rss.xml",
    website: "https://www.rbi.org.in",
    category: "EmployeeRights",
    note: "Store the headline and a short description only. Readers open the original release.",
  },
  {
    name: "GDELT India labour",
    sourceType: "gdelt",
    feedUrl: "https://api.gdeltproject.org/api/v2/doc/doc?query=%22labour%22%20sourcecountry:IN&mode=artlist&maxrecords=15&format=json",
    website: "https://www.gdeltproject.org",
    category: "EmployeeRights",
    note: "Discovery only. Titles and links are reviewed before anything is published.",
  },
];

let fetching = false;

export function safePublicUrl(value: string): URL {
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    throw new ApiError(400, "Invalid source URL", "Use an https address on a public host.", "invalid_source_url");
  }
  if (url.protocol !== "https:") throw new ApiError(400, "Invalid source URL", "Use an https address on a public host.", "invalid_source_url");
  const host = url.hostname.toLowerCase();
  if (host === "localhost" || host.endsWith(".local") || host === "0.0.0.0" || host === "::1") {
    throw new ApiError(400, "Invalid source URL", "That host is not a public source.", "invalid_source_url");
  }
  if (/^(10\.|127\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[0-1])\.)/.test(host)) {
    throw new ApiError(400, "Invalid source URL", "That host is not a public source.", "invalid_source_url");
  }
  return url;
}

export function parseRss(xml: string): { title: string; link: string; summary: string; publishedAt: string | null }[] {
  const items = xml.match(/<item\b[\s\S]*?<\/item>/gi) ?? [];
  return items.slice(0, 20).map((item) => ({
    title: textOf(item, "title"),
    link: textOf(item, "link"),
    summary: strip(textOf(item, "description")).slice(0, 400),
    publishedAt: textOf(item, "pubDate") || null,
  })).filter((item) => item.title && item.link.startsWith("https://"));
}

function textOf(item: string, tag: string): string {
  const match = item.match(new RegExp(`<${tag}[^>]*>([\\s\\S]*?)</${tag}>`, "i"));
  const raw = (match?.[1] ?? "").replace(/^\s*<!\[CDATA\[/, "").replace(/\]\]>\s*$/, "");
  return strip(raw).trim();
}

export function normalizeArticleText(value: string): string {
  const withoutDanger = value
    .replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1")
    .replace(/<script[\s\S]*?<\/script>/gi, " ")
    .replace(/<style[\s\S]*?<\/style>/gi, " ");
  const decoded = withoutDanger
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/p>/gi, "\n")
    .replace(/<[^>]+>/g, " ")
    .replace(/&nbsp;/gi, " ")
    .replace(/&amp;/g, "&")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, "\"")
    .replace(/&#39;|&apos;/g, "'")
    .replace(/&#8377;|&#x20b9;/gi, "₹")
    .replace(/&#(\d+);/g, (_, code: string) => String.fromCodePoint(Number(code)))
    .replace(/&#x([0-9a-f]+);/gi, (_, code: string) => String.fromCodePoint(parseInt(code, 16)));
  const flat = decoded.replace(/\s+/g, " ").trim();
  if ((flat.match(/\|/g) ?? []).length > 4) return "The source published a table. Open the original release for the figures.";
  return flat;
}

function strip(value: string): string {
  return normalizeArticleText(value);
}

const categoryRules: { pattern: RegExp; category: string; label: string; relevance: number }[] = [
  { pattern: /income tax|direct tax/i, category: "EmployeeRights", label: "Income tax", relevance: 88 },
  { pattern: /\bgst\b/i, category: "EmployeeRights", label: "GST", relevance: 72 },
  { pattern: /epfo|provident fund/i, category: "Benefits", label: "Provident fund", relevance: 90 },
  { pattern: /pension/i, category: "Benefits", label: "Pension", relevance: 86 },
  { pattern: /minimum wage|pay commission|\bsalary\b/i, category: "Salary", label: "Salary", relevance: 90 },
  { pattern: /layoff|retrench/i, category: "Layoffs", label: "Layoffs", relevance: 90 },
  { pattern: /working hours|overtime/i, category: "WorkingHours", label: "Working hours", relevance: 82 },
  { pattern: /labour|labor law|employee right/i, category: "EmployeeRights", label: "Employee rights", relevance: 86 },
  { pattern: /scheme|yojana/i, category: "EmployeeRights", label: "Government schemes", relevance: 74 },
  { pattern: /election|manifesto/i, category: "EmployeeRights", label: "Elections", relevance: 68 },
];

const routineFinance = /auction|liquidity adjustment|government securities|underwriting|treasury bill|t-bill/i;

export function classifyNews(title: string, summary: string, publisher: string): { category: string; label: string; relevance: number } {
  const text = `${title} ${summary}`;
  const match = categoryRules.find((rule) => rule.pattern.test(text));
  const banking = /reserve bank|rbi|repo rate|banking/i.test(`${publisher} ${text}`);
  const base = match ?? {
    category: "EmployeeRights",
    label: banking ? "Banking & finance" : "Employee rights",
    relevance: banking ? 48 : 55,
  };
  const relevance = routineFinance.test(text) && !match ? Math.min(base.relevance, 32) : base.relevance;
  return { category: base.category, label: base.label, relevance };
}

function conciseSummary(summary: string): string {
  const clean = normalizeArticleText(summary);
  if (clean.length <= 220) return clean;
  const cut = clean.slice(0, 220);
  const lastSpace = cut.lastIndexOf(" ");
  return `${(lastSpace > 140 ? cut.slice(0, lastSpace) : cut).trim()}…`;
}

function hashUrl(url: string): string {
  const canonical = new URL(url);
  canonical.hash = "";
  return crypto.createHash("sha256").update(canonical.toString()).digest("hex");
}

async function ensureSources(): Promise<void> {
  for (const source of seedSources) {
    await query(
      `INSERT INTO news_sources (id, name, source_type, feed_url, website, default_category, usage_note)
       VALUES ($1, $2, $3, $4, $5, $6, $7)
       ON CONFLICT (feed_url) DO NOTHING`,
      [crypto.randomUUID(), source.name, source.sourceType, source.feedUrl, source.website, source.category, source.note],
    );
  }
}

async function platformAuthor(): Promise<string> {
  const existing = await one<{ id: string }>("SELECT id FROM users WHERE email = $1", ["news-desk@employeevoice.local"]);
  if (existing) return existing.id;
  const id = crypto.randomUUID();
  await query(
    "INSERT INTO users (id, email, status, created_at, updated_at) VALUES ($1, $2, 'Active', now(), now())",
    [id, "news-desk@employeevoice.local"],
  );
  await query(
    "INSERT INTO employee_profiles (id, user_id, display_name, experience_band, industry, created_at, updated_at) VALUES ($1, $2, 'Employee Voice India', 'Unspecified', 'Unspecified', now(), now())",
    [crypto.randomUUID(), id],
  );
  return id;
}

export async function fetchNewsSource(source: SourceRow): Promise<number> {
  safePublicUrl(source.feed_url);
  const headers: Record<string, string> = { Accept: source.source_type === "rss" ? "application/rss+xml, application/xml, text/xml" : "application/json" };
  if (source.etag) headers["If-None-Match"] = source.etag;
  if (source.last_modified) headers["If-Modified-Since"] = source.last_modified;
  const response = await fetch(source.feed_url, { headers, signal: AbortSignal.timeout(15000), redirect: "follow" });
  if (response.status === 304) return 0;
  if (!response.ok) throw new Error(`Source returned ${response.status}`);
  const body = await response.text();
  const articles = source.source_type === "gdelt" ? parseGdelt(body) : parseRss(body);
  let inserted = 0;
  for (const article of articles.slice(0, source.daily_limit)) {
    const canonical = safePublicUrl(article.link).toString();
    const urlHash = hashUrl(canonical);
    const duplicate = await one("SELECT id FROM news_articles WHERE url_hash = $1", [urlHash]);
    if (duplicate) continue;
    const published = article.publishedAt ? new Date(article.publishedAt) : null;
    const classified = classifyNews(article.title, article.summary, source.name);
    await query(
      `INSERT INTO news_articles (id, source_id, headline, summary, original_url, canonical_url, url_hash, publisher, published_at, status, category)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, 'pending_review', $10)`,
      [crypto.randomUUID(), source.id, normalizeArticleText(article.title).slice(0, 180), conciseSummary(article.summary) || null, canonical, canonical, urlHash, source.name, published && !Number.isNaN(published.getTime()) ? published : null, classified.category],
    );
    inserted += 1;
    if (source.publish_mode === "automatic" && classified.relevance >= 40) await publishArticle(urlHash);
  }
  await query(
    "UPDATE news_sources SET etag = $2, last_modified = $3, last_fetched_at = now() WHERE id = $1",
    [source.id, response.headers.get("etag"), response.headers.get("last-modified")],
  );
  return inserted;
}

function parseGdelt(body: string): { title: string; link: string; summary: string; publishedAt: string | null }[] {
  const parsed = JSON.parse(body) as { articles?: { title?: string; url?: string; seendate?: string }[] };
  return (parsed.articles ?? []).map((article) => ({
    title: (article.title ?? "").trim(),
    link: article.url ?? "",
    summary: "",
    publishedAt: article.seendate ?? null,
  })).filter((article) => article.title && article.link.startsWith("https://"));
}

async function publishArticle(urlHash: string): Promise<void> {
  const article = await one<{ id: string; headline: string; summary: string | null; canonical_url: string; publisher: string; category: string; usage_note: string }>(
    `SELECT a.id, a.headline, a.summary, a.canonical_url, a.publisher, a.category, s.usage_note
     FROM news_articles a JOIN news_sources s ON s.id = a.source_id
     WHERE a.url_hash = $1 AND a.status = 'pending_review'`,
    [urlHash],
  );
  if (!article) return;
  const classified = classifyNews(article.headline, article.summary ?? "", article.publisher);
  const category = postCategories.has(classified.category) ? classified.category : "EmployeeRights";
  const summary = conciseSummary(article.summary ?? "") || "A short description was not included by the source.";
  const body = [
    `Topic: ${classified.label}`,
    `Source: ${article.publisher}`,
    article.canonical_url,
    "",
    summary,
  ].join("\n");
  const authorId = await platformAuthor();
  const postId = crypto.randomUUID();
  await query(
    "INSERT INTO posts (id, author_id, category, title, body, status, created_at, updated_at) VALUES ($1, $2, $3, $4, $5, 'Published', now(), now())",
    [postId, authorId, category, article.headline.slice(0, 120), body.slice(0, 5000)],
  );
  await query("UPDATE news_articles SET status = 'published', post_id = $2 WHERE id = $1", [article.id, postId]);
  await query(
    `INSERT INTO notifications (id, user_id, type, title, body, created_at)
     SELECT gen_random_uuid(), tf.user_id, 'Announcement', 'New in a topic you follow', $2, now()
     FROM topic_follows tf
     JOIN notification_preferences np ON np.user_id = tf.user_id AND np.announcements_enabled = true
     WHERE tf.category = $1`,
    [category, `${classified.label}: ${article.headline}`.slice(0, 200)],
  );
}

export async function reprocessPublishedNews(): Promise<{ updated: number; archived: number }> {
  const rows = await query<{ post_id: string; headline: string; summary: string | null; publisher: string; canonical_url: string }>(
    `SELECT post_id, headline, summary, publisher, canonical_url
     FROM news_articles WHERE status = 'published' AND post_id IS NOT NULL`,
  );
  let updated = 0;
  let archived = 0;
  for (const row of rows) {
    const classified = classifyNews(row.headline, row.summary ?? "", row.publisher);
    const category = postCategories.has(classified.category) ? classified.category : "EmployeeRights";
    const summary = conciseSummary(row.summary ?? "") || "A short description was not included by the source.";
    const body = [`Topic: ${classified.label}`, `Source: ${row.publisher}`, row.canonical_url, "", summary].join("\n");
    const status = classified.relevance < 40 ? "Archived" : "Published";
    await query(
      "UPDATE posts SET category = $2, title = $3, body = $4, status = $5, updated_at = now() WHERE id = $1",
      [row.post_id, category, normalizeArticleText(row.headline).slice(0, 120), body.slice(0, 5000), status],
    );
    await query("UPDATE news_articles SET category = $2, summary = $3, headline = $4 WHERE post_id = $1", [row.post_id, category, summary, normalizeArticleText(row.headline).slice(0, 180)]);
    updated += 1;
    if (status === "Archived") archived += 1;
  }
  await query("UPDATE news_sources SET default_category = 'EmployeeRights' WHERE name = 'Reserve Bank of India press releases'");
  return { updated, archived };
}

export async function publishPendingNews(): Promise<number> {
  const rows = await query<{ url_hash: string }>("SELECT url_hash FROM news_articles WHERE status = 'pending_review'");
  for (const row of rows) await publishArticle(row.url_hash);
  return rows.length;
}

export async function fetchDueNews(force = false): Promise<void> {
  if (fetching) return;
  fetching = true;
  try {
    await ensureSources();
    const sources = await query<SourceRow>(
      `SELECT id, name, source_type, feed_url, website, default_category, publish_mode, daily_limit, usage_note, etag, last_modified
       FROM news_sources
       WHERE enabled = true AND ($1::boolean OR last_fetched_at IS NULL OR last_fetched_at < now() - (fetch_minutes || ' minutes')::interval)`,
      [force],
    );
    for (const source of sources) {
      const logId = crypto.randomUUID();
      await query("INSERT INTO news_fetch_logs (id, source_id, status) VALUES ($1, $2, 'running')", [logId, source.id]);
      try {
        const inserted = await fetchNewsSource(source);
        await query("UPDATE news_fetch_logs SET status = 'completed', finished_at = now(), inserted_count = $2, detail = $3 WHERE id = $1", [logId, inserted, `Stored ${inserted} new headlines.`]);
      } catch (error) {
        await query("UPDATE news_fetch_logs SET status = 'failed', finished_at = now(), detail = $2 WHERE id = $1", [logId, error instanceof Error ? error.message : "Fetch failed"]);
      }
    }
  } finally {
    fetching = false;
  }
}

export function attachNewsRoutes(admin: Router): void {
  admin.get("/news/sources", async (_req, res, next) => {
    try {
      await ensureSources();
      const items = await query("SELECT id, name, source_type, feed_url, enabled, publish_mode, default_category, last_fetched_at FROM news_sources ORDER BY name");
      res.json({ items });
    } catch (error) { next(error); }
  });

  admin.post("/news/fetch", async (_req, res, next) => {
    try {
      await fetchDueNews();
      res.json({ message: "Fetch finished. New headlines stay in review until an administrator publishes them." });
    } catch (error) { next(error); }
  });

  admin.get("/news/articles", async (req, res, next) => {
    try {
      const status = String(req.query.status ?? "pending_review");
      const items = await query(
        `SELECT a.id, a.headline, a.summary, a.canonical_url, a.publisher, a.status, a.category, a.collected_at
         FROM news_articles a WHERE a.status = $1 ORDER BY a.collected_at DESC LIMIT 50`,
        [status],
      );
      res.json({ items });
    } catch (error) { next(error); }
  });

  admin.post("/news/articles/:id/publish", async (req, res, next) => {
    try {
      const article = await one<{ url_hash: string }>("SELECT url_hash FROM news_articles WHERE id = $1 AND status = 'pending_review'", [req.params.id]);
      if (!article) throw new ApiError(404, "Not found", "That article is not waiting for review.", "not_found");
      await publishArticle(article.url_hash);
      res.json({ message: "Published to the feed as a short source post." });
    } catch (error) { next(error); }
  });

  admin.post("/news/articles/:id/reject", async (req, res, next) => {
    try {
      const count = await exec("UPDATE news_articles SET status = 'rejected' WHERE id = $1 AND status = 'pending_review'", [req.params.id]);
      if (count === 0) throw new ApiError(404, "Not found", "That article is not waiting for review.", "not_found");
      res.json({ message: "Rejected." });
    } catch (error) { next(error); }
  });
}

export function startNewsScheduler(): void {
  setInterval(() => {
    fetchDueNews().catch((error) => console.error("news fetch failed", error instanceof Error ? error.message : "unknown"));
  }, 30 * 60 * 1000);
}

