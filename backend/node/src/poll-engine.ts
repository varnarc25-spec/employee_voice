import crypto from "node:crypto";
import { query } from "./db.js";
import { ApiError, ensurePublishable } from "./security.js";

export const POLL_FORMATS = [
  { id: "YES_NO", component: "SINGLE_CHOICE", label: "Yes or No", userEnabled: true },
  { id: "SINGLE_CHOICE", component: "SINGLE_CHOICE", label: "Single choice", userEnabled: true },
  { id: "MULTIPLE_CHOICE", component: "MULTIPLE_CHOICE", label: "Multiple choice", userEnabled: true },
  { id: "STAR_RATING", component: "STAR_RATING", label: "Star rating", userEnabled: true },
  { id: "LIKERT", component: "SINGLE_CHOICE", label: "Likert scale", userEnabled: true },
  { id: "NUMERICAL_SCALE", component: "NUMERICAL_SCALE", label: "Numerical scale", userEnabled: true },
  { id: "RANKING", component: "RANKING", label: "Ranking", userEnabled: false },
  { id: "SUPPORT_OPPOSE", component: "SINGLE_CHOICE", label: "Support, oppose, or neutral", userEnabled: true },
  { id: "HEAD_TO_HEAD", component: "SINGLE_CHOICE", label: "Head to head", userEnabled: true },
  { id: "EMOJI", component: "EMOJI_REACTION", label: "Emoji reaction", userEnabled: true },
  { id: "IMAGE_CHOICE", component: "MEDIA_CHOICE", label: "Image choice", userEnabled: false },
  { id: "OPEN_TEXT", component: "TEXT_RESPONSE", label: "Open ended", userEnabled: false },
  { id: "NUMERICAL_RANGE", component: "SINGLE_CHOICE", label: "Numerical range", userEnabled: false },
  { id: "MATRIX", component: "MATRIX", label: "Matrix", userEnabled: false },
  { id: "SURVEY", component: "SURVEY_CONTAINER", label: "Multi-question survey", userEnabled: false },
] as const;

export type PollFormatId = (typeof POLL_FORMATS)[number]["id"];

const formatIds = new Set(POLL_FORMATS.map((item) => item.id));

export interface PollOptionConfig {
  id: string;
  label: string;
  description?: string;
  imageUrl?: string;
  emoji?: string;
}

export interface PollQuestionConfig {
  id: string;
  type: PollFormatId;
  component: string;
  componentVersion: 1;
  text: string;
  description?: string;
  required: boolean;
  options: PollOptionConfig[];
  configuration: Record<string, number | string | boolean>;
  showIf?: { questionId: string; optionId: string };
}

export interface PollConfig {
  schemaVersion: 1;
  format: PollFormatId;
  questions: PollQuestionConfig[];
  translations?: Record<string, { questions: { id: string; text: string; options: { id: string; label: string }[] }[] }>;
}

export interface PollAnswer {
  questionKey: string;
  optionIds?: string[];
  value?: number;
  text?: string;
  ranks?: { optionId: string; rank: number }[];
  matrix?: { rowId: string; optionId: string }[];
}

const likert5 = ["Strongly agree", "Agree", "Neutral", "Disagree", "Strongly disagree"];
const emojiDefaults = [
  { id: "e1", label: "Very unhappy", emoji: "😞" },
  { id: "e2", label: "Unhappy", emoji: "🙁" },
  { id: "e3", label: "Neutral", emoji: "😐" },
  { id: "e4", label: "Happy", emoji: "🙂" },
  { id: "e5", label: "Very happy", emoji: "😄" },
];

function option(label: string): PollOptionConfig {
  return { id: crypto.randomUUID(), label };
}

function question(format: PollFormatId, text: string, options: PollOptionConfig[], configuration: Record<string, number | string | boolean> = {}): PollQuestionConfig {
  const meta = POLL_FORMATS.find((item) => item.id === format)!;
  return {
    id: "q1",
    type: format,
    component: meta.component,
    componentVersion: 1,
    text,
    required: true,
    options,
    configuration,
  };
}

export function buildPollConfig(input: {
  format?: string;
  question: string;
  description?: string;
  options?: string[];
  configuration?: Record<string, unknown>;
}): PollConfig {
  const format = (input.format ?? "SINGLE_CHOICE") as PollFormatId;
  if (!formatIds.has(format)) throw new ApiError(400, "Unsupported poll", "Choose a supported poll format.", "invalid_poll");
  const text = input.question.trim();
  if (text.length < 8 || text.length > 200) throw new ApiError(400, "Invalid poll", "Write a question between 8 and 200 characters.", "invalid_poll");
  ensurePublishable(text);
  const labels = (input.options ?? []).map((item) => item.trim()).filter(Boolean);
  for (const label of labels) ensurePublishable(label);
  const configuration = sanitizeConfiguration(input.configuration ?? {});
  let options: PollOptionConfig[];
  switch (format) {
    case "YES_NO":
      options = [option(labels[0] || "Yes"), option(labels[1] || "No")];
      if (configuration.includeNotSure === true) options.push(option("Not sure"));
      break;
    case "SUPPORT_OPPOSE":
      options = [option(labels[0] || "Support"), option(labels[1] || "Oppose"), option(labels[2] || "Neutral")];
      break;
    case "HEAD_TO_HEAD":
      if (labels.length < 2) throw new ApiError(400, "Invalid poll", "Add two alternatives.", "invalid_poll");
      options = labels.slice(0, 3).map((label) => option(label));
      break;
    case "LIKERT":
      options = (labels.length >= 3 ? labels.slice(0, 7) : likert5).map((label) => option(label));
      break;
    case "EMOJI":
      options = emojiDefaults;
      break;
    case "NUMERICAL_RANGE":
      if (labels.length < 2) throw new ApiError(400, "Invalid poll", "Add at least two ranges.", "invalid_poll");
      options = labels.slice(0, 8).map((label) => option(label));
      break;
    case "SINGLE_CHOICE":
    case "MULTIPLE_CHOICE":
    case "RANKING":
    case "IMAGE_CHOICE":
      if (labels.length < 2 || labels.length > 8) throw new ApiError(400, "Invalid poll", "Add between 2 and 8 options.", "invalid_poll");
      options = labels.map((label) => option(label));
      break;
    case "STAR_RATING":
    case "NUMERICAL_SCALE":
    case "OPEN_TEXT":
      options = [];
      break;
    case "MATRIX":
      if (labels.length < 2) throw new ApiError(400, "Invalid poll", "Add at least two rows.", "invalid_poll");
      options = labels.slice(0, 8).map((label) => option(label));
      break;
    case "SURVEY":
      options = [];
      break;
    default:
      options = labels.map((label) => option(label));
  }
  const primary = question(format, text, options, configuration);
  if (input.description) primary.description = input.description.slice(0, 500);
  if (format === "MATRIX" && options.length > 0) {
    primary.configuration.columns = "Yes,No";
  }
  const questions = format === "SURVEY"
    ? [
      primary,
      question("OPEN_TEXT", "What else should we know?", [], { minLength: 0, maxLength: 500 }),
    ]
    : [primary];
  if (format === "SURVEY") questions[1].id = "q2";
  if (format === "STAR_RATING") {
    const max = Number(configuration.max ?? 5);
    primary.configuration = { min: 1, max: max === 3 || max === 10 ? max : 5, step: 1 };
  }
  if (format === "NUMERICAL_SCALE") {
    primary.configuration = { min: Number(configuration.min ?? 0), max: Number(configuration.max ?? 10), step: Number(configuration.step ?? 1) };
  }
  if (format === "MULTIPLE_CHOICE") {
    primary.configuration = { minSelections: 1, maxSelections: Number(configuration.maxSelections ?? Math.min(3, options.length)) };
  }
  if (format === "OPEN_TEXT") {
    primary.configuration = { minLength: 1, maxLength: 500 };
  }
  return { schemaVersion: 1, format, questions };
}

function sanitizeConfiguration(value: Record<string, unknown>): Record<string, number | string | boolean> {
  const next: Record<string, number | string | boolean> = {};
  for (const [key, item] of Object.entries(value)) {
    if (typeof item === "number" || typeof item === "string" || typeof item === "boolean") next[key.slice(0, 40)] = item;
  }
  return next;
}

export function buildSurvey(input: {
  questions: { format?: string; text: string; options?: string[]; showIf?: { questionIndex: number; optionIndex: number } }[];
  translations?: { language: string; questions: { text?: string; options?: string[] }[] }[];
}): PollConfig {
  if (!Array.isArray(input.questions) || input.questions.length < 1 || input.questions.length > 12) {
    throw new ApiError(400, "Invalid survey", "Add between 1 and 12 questions.", "invalid_poll");
  }
  const built = input.questions.map((item, index) => {
    const one = buildPollConfig({ format: item.format, question: item.text, options: item.options });
    const question = one.questions[0];
    question.id = `q${index + 1}`;
    return question;
  });
  for (let index = 0; index < input.questions.length; index += 1) {
    const rule = input.questions[index]?.showIf;
    if (!rule) continue;
    if (rule.questionIndex < 0 || rule.questionIndex >= index) throw new ApiError(400, "Invalid branch", "A question can only depend on an earlier question.", "invalid_poll");
    const prior = built[rule.questionIndex];
    const choice = prior?.options[rule.optionIndex];
    if (!prior || !choice) throw new ApiError(400, "Invalid branch", "That branch points at a missing option.", "invalid_poll");
    built[index].showIf = { questionId: prior.id, optionId: choice.id };
  }
  const translations: PollConfig["translations"] = {};
  for (const language of input.translations ?? []) {
    const code = language.language.slice(0, 8);
    if (!/^[a-z]{2}$/.test(code)) continue;
    translations[code] = {
      questions: built.map((question, index) => ({
        id: question.id,
        text: (language.questions[index]?.text || question.text).slice(0, 200),
        options: question.options.map((choice, optionIndex) => ({ id: choice.id, label: (language.questions[index]?.options?.[optionIndex] || choice.label).slice(0, 120) })),
      })),
    };
  }
  return { schemaVersion: 1, format: built.length > 1 ? "SURVEY" : built[0].type, questions: built, translations };
}

export function applyLanguage(config: PollConfig, language: string | undefined): PollConfig {
  const pack = language ? config.translations?.[language] : undefined;
  if (!pack) return config;
  return {
    ...config,
    questions: config.questions.map((question) => {
      const translated = pack.questions.find((item) => item.id === question.id);
      if (!translated) return question;
      return {
        ...question,
        text: translated.text,
        options: question.options.map((choice) => ({ ...choice, label: translated.options.find((item) => item.id === choice.id)?.label ?? choice.label })),
      };
    }),
  };
}

export async function insertConfiguredPoll(authorId: string, body: { format?: string; question?: string; description?: string; options?: string[]; configuration?: Record<string, unknown>; days?: number; categorySlug?: string; audience?: string; resultVisibility?: string; questions?: { format?: string; text: string; options?: string[]; showIf?: { questionIndex: number; optionIndex: number } }[]; translations?: { language: string; questions: { text?: string; options?: string[] }[] }[]; publishAt?: string }, staff: boolean): Promise<string> {
  const format = String(body.format ?? body.questions?.[0]?.format ?? "SINGLE_CHOICE");
  if (!staff && !memberMayUse(format)) throw new ApiError(403, "Format unavailable", "Members can use the standard poll formats. An administrator can publish the others.", "forbidden");
  const config = body.questions && body.questions.length > 0
    ? buildSurvey({ questions: body.questions, translations: body.translations })
    : buildPollConfig({ format, question: String(body.question ?? ""), description: body.description, options: body.options, configuration: body.configuration });
  const days = Number(body.days ?? 3);
  if (!Number.isFinite(days) || days < 1 || days > 30) throw new ApiError(400, "Invalid poll", "Choose a duration from 1 to 30 days.", "invalid_poll");
  const audience = body.audience === "verified" ? "verified" : "members";
  const visibility = body.resultVisibility === "after_vote" ? "after_vote" : "after_close";
  const publishAt = body.publishAt ? new Date(body.publishAt) : null;
  const scheduled = publishAt !== null && !Number.isNaN(publishAt.getTime()) && publishAt.getTime() > Date.now();
  const id = crypto.randomUUID();
  await query(
    `INSERT INTO polls (id, author_id, question, status, closes_at, created_at, format, config, category_slug, audience, result_visibility, privacy_mode, publish_at)
     VALUES ($1, $2, $3, $4, COALESCE($5::timestamptz, now()) + ($6 || ' days')::interval, now(), $7, $8::jsonb, $9, $10, $11, 'separated', $5)`,
    [id, authorId, config.questions[0].text.slice(0, 200), scheduled ? "Scheduled" : "Open", scheduled ? publishAt : null, String(days), config.format, JSON.stringify(config), body.categorySlug ?? null, audience, visibility],
  );
  let sort = 0;
  for (const item of config.questions) {
    for (const choice of item.options) {
      if (!/^[0-9a-f-]{36}$/i.test(choice.id)) continue;
      await query("INSERT INTO poll_options (id, poll_id, label, sort_order) VALUES ($1, $2, $3, $4)", [choice.id, id, choice.label.slice(0, 120), sort]);
      sort += 1;
    }
  }
  return id;
}

export function memberMayUse(format: string): boolean {
  return POLL_FORMATS.some((item) => item.id === format && item.userEnabled);
}

export function validateAnswers(config: PollConfig, answers: PollAnswer[]): PollAnswer[] {
  if (!Array.isArray(answers) || answers.length === 0) throw new ApiError(400, "Invalid response", "Choose a response.", "invalid_response");
  const visible = config.questions.filter((item) => {
    if (!item.showIf) return true;
    const prior = answers.find((answer) => answer.questionKey === item.showIf?.questionId);
    return Boolean(prior?.optionIds?.includes(item.showIf.optionId));
  });
  const cleaned: PollAnswer[] = [];
  for (const item of visible.filter((question) => question.required)) {
    const answer = answers.find((candidate) => candidate.questionKey === item.id);
    if (!answer) throw new ApiError(400, "Invalid response", "Answer every required question.", "invalid_response");
    cleaned.push(checkAnswer(item, answer));
  }
  return cleaned;
}

function checkAnswer(item: PollQuestionConfig, answer: PollAnswer): PollAnswer {
  const ids = new Set(item.options.map((option) => option.id));
  if (item.component === "SINGLE_CHOICE" || item.component === "EMOJI_REACTION" || item.component === "MEDIA_CHOICE") {
    const chosen = answer.optionIds ?? [];
    if (chosen.length !== 1 || !ids.has(chosen[0])) throw new ApiError(400, "Invalid response", "Choose one of the options.", "invalid_response");
    return { questionKey: item.id, optionIds: chosen };
  }
  if (item.component === "MULTIPLE_CHOICE") {
    const chosen = answer.optionIds ?? [];
    const min = Number(item.configuration.minSelections ?? 1);
    const max = Number(item.configuration.maxSelections ?? item.options.length);
    if (chosen.length < min || chosen.length > max || chosen.some((id) => !ids.has(id))) {
      throw new ApiError(400, "Invalid response", `Select between ${min} and ${max} options.`, "invalid_response");
    }
    return { questionKey: item.id, optionIds: chosen };
  }
  if (item.component === "STAR_RATING" || item.component === "NUMERICAL_SCALE") {
    const value = Number(answer.value);
    const min = Number(item.configuration.min ?? 1);
    const max = Number(item.configuration.max ?? 5);
    if (!Number.isFinite(value) || value < min || value > max) throw new ApiError(400, "Invalid response", `Choose a value from ${min} to ${max}.`, "invalid_response");
    return { questionKey: item.id, value };
  }
  if (item.component === "TEXT_RESPONSE") {
    const text = String(answer.text ?? "").trim();
    const max = Number(item.configuration.maxLength ?? 500);
    if (text.length < 1 || text.length > max) throw new ApiError(400, "Invalid response", "Write a response within the length limit.", "invalid_response");
    ensurePublishable(text);
    return { questionKey: item.id, text };
  }
  if (item.component === "RANKING") {
    const ranks = answer.ranks ?? [];
    if (ranks.length !== item.options.length || ranks.some((rank) => !ids.has(rank.optionId))) {
      throw new ApiError(400, "Invalid response", "Rank every option.", "invalid_response");
    }
    return { questionKey: item.id, ranks };
  }
  if (item.component === "MATRIX") {
    const rows = answer.matrix ?? [];
    if (rows.length !== item.options.length || rows.some((row) => !ids.has(row.rowId))) {
      throw new ApiError(400, "Invalid response", "Answer every row.", "invalid_response");
    }
    return { questionKey: item.id, matrix: rows };
  }
  throw new ApiError(400, "Unsupported question", "This question type is not available in this app version.", "unsupported_question");
}

export function aggregateQuestion(item: PollQuestionConfig, answers: PollAnswer[]): Record<string, unknown> {
  const mine = answers.filter((answer) => answer.questionKey === item.id);
  const respondents = mine.length;
  if (item.component === "SINGLE_CHOICE" || item.component === "EMOJI_REACTION" || item.component === "MEDIA_CHOICE" || item.component === "MULTIPLE_CHOICE") {
    const counts = item.options.map((option) => ({
      id: option.id,
      label: option.label,
      count: mine.filter((answer) => (answer.optionIds ?? []).includes(option.id)).length,
    }));
    return {
      respondents,
      selections: counts.reduce((sum, row) => sum + row.count, 0),
      options: counts.map((row) => ({ ...row, percentOfRespondents: respondents === 0 ? 0 : Math.round((row.count / respondents) * 1000) / 10 })),
    };
  }
  if (item.component === "STAR_RATING" || item.component === "NUMERICAL_SCALE") {
    const values = mine.map((answer) => Number(answer.value)).filter((value) => Number.isFinite(value)).sort((a, b) => a - b);
    const average = values.length === 0 ? 0 : Math.round((values.reduce((sum, value) => sum + value, 0) / values.length) * 10) / 10;
    const median = values.length === 0 ? 0 : values[Math.floor(values.length / 2)];
    return { respondents, average, median, min: values[0] ?? null, max: values[values.length - 1] ?? null };
  }
  if (item.component === "RANKING") {
    const totals = item.options.map((option) => {
      const ranks = mine.map((answer) => answer.ranks?.find((rank) => rank.optionId === option.id)?.rank).filter((rank): rank is number => typeof rank === "number");
      const average = ranks.length === 0 ? null : Math.round((ranks.reduce((sum, rank) => sum + rank, 0) / ranks.length) * 10) / 10;
      return { id: option.id, label: option.label, averageRank: average, firstChoices: ranks.filter((rank) => rank === 1).length };
    });
    return { respondents, options: totals };
  }
  if (item.component === "TEXT_RESPONSE") {
    return { respondents, publishedResponses: 0, note: "Written answers stay unpublished until a moderator reviews an aggregate summary." };
  }
  if (item.component === "MATRIX") {
    return { respondents, rows: item.options.map((option) => ({ id: option.id, label: option.label, answers: mine.filter((answer) => answer.matrix?.some((row) => row.rowId === option.id)).length })) };
  }
  return { respondents };
}

export async function runPollJobs(): Promise<void> {
  await query("UPDATE polls SET status = 'Open' WHERE status = 'Scheduled' AND publish_at IS NOT NULL AND publish_at <= now()");
  await query("UPDATE polls SET status = 'Closed', closed_at = now() WHERE status = 'Open' AND closes_at <= now()");
}

export async function pollGeography(pollId: string): Promise<{ state: string; participants: number }[]> {
  return query(
    `SELECT s.name_en AS state, count(*)::int AS participants
     FROM poll_eligibilities e
     JOIN employee_profiles p ON p.user_id = e.user_id
     JOIN lgd_states s ON s.lgd_code = p.state_lgd_code
     WHERE e.poll_id = $1
     GROUP BY s.name_en
     HAVING count(*) >= 5
     ORDER BY count(*) DESC`,
    [pollId],
  );
}
