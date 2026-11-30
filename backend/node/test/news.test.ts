import assert from "node:assert/strict";
import test from "node:test";
import { classifyNews, normalizeArticleText, parseRss, safePublicUrl } from "../src/news.js";

test("rss items keep https links and drop markup", () => {
  const items = parseRss(`<rss><channel><item><title><![CDATA[Wage code]]></title><link>https://pib.gov.in/example</link><description><p>Short note</p></description></item><item><title>Local</title><link>http://127.0.0.1/secret</link></item></channel></rss>`);
  assert.equal(items.length, 1);
  assert.equal(items[0]?.title, "Wage code");
  assert.equal(items[0]?.summary, "Short note");
});

test("article text decodes entities and drops markup", () => {
  assert.equal(normalizeArticleText("<p>Limit &#8377; 50,000 &amp; fees</p>"), "Limit ₹ 50,000 & fees");
});

test("routine finance notices stay below the publish threshold", () => {
  const result = classifyNews("RBI liquidity auction", "", "Reserve Bank of India press releases");
  assert.equal(result.label, "Banking & finance");
  assert.ok(result.relevance < 40);
  assert.notEqual(result.category, "Benefits");
});

test("source urls must be public https", () => {
  assert.equal(safePublicUrl("https://pib.gov.in/RssMain.aspx").hostname, "pib.gov.in");
  assert.throws(() => safePublicUrl("http://pib.gov.in/feed"));
  assert.throws(() => safePublicUrl("https://127.0.0.1/feed"));
  assert.throws(() => safePublicUrl("https://192.168.1.8/feed"));
});
