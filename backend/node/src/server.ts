import { createApp, publishScheduledPosts } from "./app.js";
import { runPollJobs } from "./poll-engine.js";
import { startNewsScheduler } from "./news.js";
import { assertProductionConfig, config } from "./config.js";
import { migrate } from "./db.js";
import { seedDevelopment } from "./seed.js";

assertProductionConfig();
if (config.migrateOnStart) await migrate();
if (config.seedDemo) await seedDevelopment();

startNewsScheduler();
setInterval(() => {
  runPollJobs().catch((error) => console.error("poll jobs failed", error instanceof Error ? error.message : "unknown"));
}, 60_000);
runPollJobs().catch((error) => console.error("poll jobs failed", error instanceof Error ? error.message : "unknown"));
setInterval(() => {
  publishScheduledPosts().catch((error) => console.error("scheduled posts failed", error instanceof Error ? error.message : "unknown"));
}, 60_000);
createApp().listen(config.port, "0.0.0.0", () => {
  console.info("Employee Voice India API listening on port %s", config.port);
  if (!config.migrateOnStart) return;
  void import("./load-eci-candidates.js")
    .then(({ loadEciCandidatesIfEmpty }) => loadEciCandidatesIfEmpty())
    .catch((error) => console.error("candidate affidavit import failed", error instanceof Error ? error.stack ?? error.message : "unknown"));
});
