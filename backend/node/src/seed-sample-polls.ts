import crypto from "node:crypto";
import fs from "node:fs";
import { one, query } from "./db.js";
import { aggregateQuestion, buildPollConfig, buildSurvey, type PollAnswer, type PollConfig, type PollQuestionConfig } from "./poll-engine.js";

const samples: { format: string; question: string; options?: string[] }[] = [
  { format: "YES_NO", question: "[Sample] Should the office publish a weekly pay calendar?", options: ["Yes", "No"] },
  { format: "SINGLE_CHOICE", question: "[Sample] Which workplace topic should the next poll cover?", options: ["Pay", "Hours", "Benefits", "Safety"] },
  { format: "MULTIPLE_CHOICE", question: "[Sample] Which benefits matter most to you?", options: ["Provident fund", "Health cover", "Paid leave", "Travel"] },
  { format: "STAR_RATING", question: "[Sample] How clear was your last payslip?" },
  { format: "LIKERT", question: "[Sample] My workplace explains policy changes clearly." },
  { format: "NUMERICAL_SCALE", question: "[Sample] How heavy is your current workload?" },
  { format: "RANKING", question: "[Sample] Rank these workplace improvements.", options: ["Safer commute", "Clearer hours", "Better canteen"] },
  { format: "SUPPORT_OPPOSE", question: "[Sample] How do you view a neutral attendance policy?" },
  { format: "HEAD_TO_HEAD", question: "[Sample] Which shift pattern do you prefer?", options: ["Fixed shift", "Rotating shift"] },
  { format: "EMOJI", question: "[Sample] How did this week at work feel?" },
  { format: "IMAGE_CHOICE", question: "[Sample] Which notice layout is easier to read?", options: ["Short notice", "Detailed notice"] },
  { format: "OPEN_TEXT", question: "[Sample] What would make the workplace handbook clearer?" },
  { format: "NUMERICAL_RANGE", question: "[Sample] Which commuting time fits you?", options: ["Under 30 minutes", "30 to 60 minutes", "Over 60 minutes"] },
  { format: "MATRIX", question: "[Sample] Are these workplace services available to you?", options: ["Canteen", "Transport", "Clinic"] },
];

function answersFor(question: PollQuestionConfig, count: number): PollAnswer[] {
  const rows: PollAnswer[] = [];
  for (let index = 0; index < count; index += 1) {
    if (question.component === "MULTIPLE_CHOICE") {
      rows.push({ questionKey: question.id, optionIds: [question.options[index % question.options.length].id, question.options[(index + 1) % question.options.length].id] });
    } else if (question.component === "STAR_RATING" || question.component === "NUMERICAL_SCALE") {
      const min = Number(question.configuration.min ?? 1);
      const max = Number(question.configuration.max ?? 5);
      rows.push({ questionKey: question.id, value: min + (index % (max - min + 1)) });
    } else if (question.component === "TEXT_RESPONSE") {
      rows.push({ questionKey: question.id, text: "Use plain language and a short example." });
    } else if (question.component === "RANKING") {
      const order = [...question.options];
      const first = order.splice(index % order.length, 1)[0];
      rows.push({ questionKey: question.id, ranks: [first, ...order].map((choice, rank) => ({ optionId: choice.id, rank: rank + 1 })) });
    } else if (question.component === "MATRIX") {
      rows.push({ questionKey: question.id, matrix: question.options.map((choice, row) => ({ rowId: choice.id, optionId: row % 2 === index % 2 ? "Yes" : "No" })) });
    } else {
      rows.push({ questionKey: question.id, optionIds: [question.options[index % question.options.length].id] });
    }
  }
  return rows;
}

const author = await one<{ id: string }>("SELECT id FROM users ORDER BY created_at LIMIT 1");
if (!author) throw new Error("No user available to own the sample polls.");

const previous = await query<{ id: string }>("SELECT id FROM polls WHERE question LIKE '[Sample]%'");
for (const poll of previous) {
  await query("DELETE FROM poll_answers WHERE poll_id = $1", [poll.id]);
  await query("DELETE FROM poll_ballots WHERE poll_id = $1", [poll.id]);
  await query("DELETE FROM poll_eligibilities WHERE poll_id = $1", [poll.id]);
  await query("DELETE FROM poll_options WHERE poll_id = $1", [poll.id]);
  await query("DELETE FROM polls WHERE id = $1", [poll.id]);
}

const report: string[] = [
  "# Sample poll report",
  "",
  "These polls and answers are sample data. They are not opinions of real members and they are not an official survey.",
  "",
];

const survey = buildSurvey({
  questions: [
    { format: "YES_NO", text: "[Sample] Are you currently employed?", options: ["Yes", "No"] },
    { format: "SINGLE_CHOICE", text: "[Sample] Which employment status fits you?", options: ["Full time", "Contract", "Looking for work"], showIf: { questionIndex: 0, optionIndex: 1 } },
  ],
});

const configs: PollConfig[] = [
  ...samples.map((sample) => buildPollConfig(sample)),
  survey,
];

for (const config of configs) {
  const id = crypto.randomUUID();
  await query(
    `INSERT INTO polls (id, author_id, question, status, closes_at, closed_at, created_at, format, config, category_slug, audience, result_visibility, privacy_mode)
     VALUES ($1, $2, $3, 'Closed', now() - interval '1 day', now(), now(), $4, $5::jsonb, 'other', 'members', 'after_close', 'separated')`,
    [id, author.id, config.questions[0].text.slice(0, 200), config.format, JSON.stringify(config)],
  );
  let sort = 0;
  for (const question of config.questions) {
    for (const choice of question.options) {
      if (!/^[0-9a-f-]{36}$/i.test(choice.id)) continue;
      await query("INSERT INTO poll_options (id, poll_id, label, sort_order) VALUES ($1, $2, $3, $4)", [choice.id, id, choice.label.slice(0, 120), sort]);
      sort += 1;
    }
  }
  report.push(`## ${config.format}`);
  report.push("");
  for (const question of config.questions) {
    const rows = answersFor(question, 8);
    for (const answer of rows) {
      await query("INSERT INTO poll_answers (id, poll_id, question_key, payload, cast_on) VALUES ($1, $2, $3, $4::jsonb, CURRENT_DATE)", [crypto.randomUUID(), id, answer.questionKey, JSON.stringify(answer)]);
    }
    const aggregate = aggregateQuestion(question, rows);
    report.push(`**${question.text}**`);
    report.push("");
    report.push(`Responses: ${String(aggregate.respondents ?? rows.length)}`);
    if (question.component === "TEXT_RESPONSE") {
      report.push("Written answers are withheld. All 8 asked for plain language.");
    } else {
      report.push("```json");
      report.push(JSON.stringify(aggregate, null, 2));
      report.push("```");
    }
    report.push("");
  }
}

const file = new URL("../../../docs/sample-poll-report.md", import.meta.url);
fs.writeFileSync(file, report.join("\n"));
console.log(`Wrote ${configs.length} sample polls and ${file.pathname}`);
