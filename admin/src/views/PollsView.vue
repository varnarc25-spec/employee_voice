<script setup lang="ts">
import { onMounted, ref } from "vue";
import { api } from "../api";

interface PollOption { id: string; label: string }
interface Poll { id: string; question: string; status: string; resultsVisible: boolean; options?: PollOption[] }
interface DraftQuestion { format: string; text: string; options: string[]; showIfQuestion: number; showIfOption: number; hindi: string; hindiOptions: string[] }
interface Template { id: string; name: string; format: string; question: string; options: string[] }
interface BankItem { id: string; text: string; format: string; options: string[] }
interface Place { state: string; participants: number }

const items = ref<Poll[]>([]);
const dashboard = ref("");
const templates = ref<Template[]>([]);
const bank = ref<BankItem[]>([]);
const places = ref<Record<string, Place[]>>({});
const error = ref("");
const message = ref("");
const days = ref(3);
const publishAt = ref("");
const questions = ref<DraftQuestion[]>([blank()]);
const formats = [
  ["YES_NO", "Yes or no"],
  ["SINGLE_CHOICE", "Single choice"],
  ["MULTIPLE_CHOICE", "Multiple choice"],
  ["STAR_RATING", "Star rating"],
  ["LIKERT", "Likert"],
  ["NUMERICAL_SCALE", "Numerical scale"],
  ["SUPPORT_OPPOSE", "Support, oppose, or neutral"],
  ["HEAD_TO_HEAD", "Head to head"],
  ["EMOJI", "Emoji"],
  ["OPEN_TEXT", "Open ended"],
  ["RANKING", "Ranking"],
  ["NUMERICAL_RANGE", "Numerical range"],
  ["MATRIX", "Matrix"],
];

function blank(): DraftQuestion {
  return { format: "SINGLE_CHOICE", text: "", options: ["", ""], showIfQuestion: -1, showIfOption: 0, hindi: "", hindiOptions: ["", ""] };
}

function needsOptions(format: string): boolean {
  return !["STAR_RATING", "NUMERICAL_SCALE", "EMOJI", "OPEN_TEXT"].includes(format);
}

async function load(): Promise<void> {
  items.value = await api<Poll[]>("/api/v1/admin/polls");
  const counts = await api<{ byStatus: Record<string, number>; answerRows: number; participatingAccounts: number; note: string }>("/api/v1/admin/polls/dashboard");
  dashboard.value = `${JSON.stringify(counts.byStatus)} · ${counts.answerRows} answer rows · ${counts.participatingAccounts} participating accounts. ${counts.note}`;
  templates.value = await api<Template[]>("/api/v1/admin/polls/templates");
  bank.value = await api<BankItem[]>("/api/v1/admin/polls/questions");
}

function useTemplate(id: string): void {
  const template = templates.value.find((item) => item.id === id);
  if (!template) return;
  questions.value = [{ ...blank(), format: template.format, text: template.question, options: template.options.length ? [...template.options] : ["", ""] }];
}

function insertBank(id: string): void {
  const item = bank.value.find((row) => row.id === id);
  if (!item || questions.value.length >= 12) return;
  questions.value.push({ ...blank(), format: item.format, text: item.text, options: item.options.length ? [...item.options] : ["", ""] });
}

async function create(): Promise<void> {
  error.value = "";
  message.value = "";
  try {
    await api("/api/v1/admin/polls", {
      method: "POST",
      body: JSON.stringify({
        days: days.value,
        publishAt: publishAt.value || undefined,
        questions: questions.value.map((item, index) => ({
          format: item.format,
          text: item.text.trim(),
          options: needsOptions(item.format) ? item.options.map((option) => option.trim()).filter(Boolean) : [],
          showIf: item.showIfQuestion >= 0 && item.showIfQuestion < index ? { questionIndex: item.showIfQuestion, optionIndex: item.showIfOption } : undefined,
        })),
        translations: [{
          language: "hi",
          questions: questions.value.map((item) => ({ text: item.hindi.trim(), options: item.hindiOptions.map((option) => option.trim()) })),
        }],
      }),
    });
    questions.value = [blank()];
    publishAt.value = "";
    message.value = publishAt.value ? "Poll scheduled." : "Poll published. Members will see it on the Poll tab.";
    await load();
  } catch (caught) {
    error.value = caught instanceof Error ? caught.message : "Could not create the poll.";
  }
}

async function saveTemplate(): Promise<void> {
  const first = questions.value[0];
  await api("/api/v1/admin/polls/templates", { method: "POST", body: JSON.stringify({ name: first.text.slice(0, 40), format: first.format, question: first.text, options: first.options }) });
  message.value = "Saved as a template.";
  await load();
}

async function saveQuestion(): Promise<void> {
  const first = questions.value[0];
  await api("/api/v1/admin/polls/questions", { method: "POST", body: JSON.stringify({ text: first.text, format: first.format, options: first.options }) });
  message.value = "Saved to the question bank.";
  await load();
}

async function close(id: string): Promise<void> {
  await api(`/api/v1/admin/polls/${id}/close`, { method: "POST" });
  await load();
}

async function map(id: string): Promise<void> {
  const body = await api<{ items: Place[] }>(`/api/v1/admin/polls/${id}/geography`);
  places.value = { ...places.value, [id]: body.items };
}

async function download(id: string): Promise<void> {
  const token = sessionStorage.getItem("evi_access") ?? "";
  const response = await fetch(`http://localhost:5080/api/v1/admin/polls/${id}/export`, { headers: { authorization: `Bearer ${token}` } });
  const blob = await response.blob();
  const url = URL.createObjectURL(blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = "poll.csv";
  link.click();
  URL.revokeObjectURL(url);
}

onMounted(async () => {
  try { await load(); } catch (caught) { error.value = caught instanceof Error ? caught.message : "Could not load polls."; }
});
</script>

<template>
  <section>
    <h1>Polls</h1>
    <p class="banner">{{ dashboard }}</p>
    <p class="banner">Build a poll or survey here. A later question can appear only when an earlier option is chosen. Hindi text is optional. Results are not an official survey, and a vote is stored apart from the member who cast it.</p>
    <form @submit.prevent="create">
      <label for="template">Start from a template</label>
      <select id="template" @change="useTemplate(($event.target as HTMLSelectElement).value)">
        <option value="">None</option>
        <option v-for="item in templates" :key="item.id" :value="item.id">{{ item.name }}</option>
      </select>
      <label for="bank">Insert a saved question</label>
      <select id="bank" @change="insertBank(($event.target as HTMLSelectElement).value)">
        <option value="">None</option>
        <option v-for="item in bank" :key="item.id" :value="item.id">{{ item.text }}</option>
      </select>
      <fieldset v-for="(item, index) in questions" :key="index">
        <legend>Question {{ index + 1 }}</legend>
        <label>Format</label>
        <select v-model="item.format">
          <option v-for="format in formats" :key="format[0]" :value="format[0]">{{ format[1] }}</option>
        </select>
        <label>Question</label>
        <input v-model="item.text" minlength="8" maxlength="200" required>
        <label>Hindi question</label>
        <input v-model="item.hindi" maxlength="200">
        <template v-if="needsOptions(item.format)">
          <label v-for="(_, optionIndex) in item.options" :key="optionIndex">
            Option {{ optionIndex + 1 }}
            <input v-model="item.options[optionIndex]" maxlength="120" required>
            <input v-model="item.hindiOptions[optionIndex]" maxlength="120" placeholder="Hindi label">
          </label>
          <button class="secondary" type="button" :disabled="item.options.length >= 8" @click="item.options.push(''); item.hindiOptions.push('')">Add option</button>
        </template>
        <label v-if="index > 0">Show only when</label>
        <select v-if="index > 0" v-model.number="item.showIfQuestion">
          <option :value="-1">Always show</option>
          <option v-for="prior in index" :key="prior" :value="prior">Question {{ prior + 1 }}</option>
        </select>
        <input v-if="item.showIfQuestion >= 0" v-model.number="item.showIfOption" type="number" min="0" max="7">
        <button v-if="questions.length > 1" class="secondary" type="button" @click="questions.splice(index, 1)">Remove question</button>
      </fieldset>
      <button class="secondary" type="button" :disabled="questions.length >= 12" @click="questions.push(blank())">Add question</button>
      <label for="days">Open for (days)</label>
      <input id="days" v-model.number="days" type="number" min="1" max="30" required>
      <label for="publish">Publish at (optional)</label>
      <input id="publish" v-model="publishAt" type="datetime-local">
      <button type="submit">Publish</button>
      <button class="secondary" type="button" @click="saveTemplate">Save as template</button>
      <button class="secondary" type="button" @click="saveQuestion">Save first question to bank</button>
    </form>
    <p role="status">{{ message }}</p>
    <p v-if="error" class="error" role="alert">{{ error }}</p>
    <article v-for="item in items" :key="item.id" class="card">
      <p>{{ item.question }}</p>
      <p v-if="item.options?.length">{{ item.options.map((option) => option.label).join(" · ") }}</p>
      <p>{{ item.status }} · results {{ item.resultsVisible ? "visible" : "hidden" }}</p>
      <button v-if="item.status === 'open'" type="button" @click="close(item.id)">Close poll</button>
      <button type="button" @click="map(item.id)">State participation</button>
      <button type="button" @click="download(item.id)">Export CSV</button>
      <ul v-if="places[item.id]">
        <li v-for="place in places[item.id]" :key="place.state">{{ place.state }}: {{ place.participants }}</li>
        <li v-if="places[item.id].length === 0">No state has 5 or more participants.</li>
      </ul>
    </article>
  </section>
</template>
