<script setup lang="ts">
import { onMounted, ref } from "vue";
import { api } from "../api";

interface Slab { upTo: number; ratePercent: number }
interface Rule {
  id: string;
  fyLabel: string;
  regime: string;
  notes: string;
  sourceName: string | null;
  sourceUrl: string | null;
  standardDeduction: number | null;
  rebateLimit: number | null;
  cessPercent: number | null;
  slabs: Slab[];
  published: boolean;
}

const items = ref<Rule[]>([]);
const error = ref("");
const message = ref("");
const fyLabel = ref("FY 2025-26");
const regime = ref("new");
const notes = ref("");
const sourceName = ref("Income Tax India");
const sourceUrl = ref("https://incometaxindia.gov.in/");
const standardDeduction = ref("75000");
const rebateLimit = ref("1200000");
const cessPercent = ref("4");
const slabsText = ref("400000,0\n400000,5\n400000,10\n400000,15\n400000,20\n400000,25\n1000000000,30");

function parseSlabs(): Slab[] {
  return slabsText.value
    .split("\n")
    .map((line) => line.trim())
    .filter(Boolean)
    .map((line) => {
      const [upTo, rate] = line.split(",").map((part) => Number(part.trim()));
      return { upTo, ratePercent: rate };
    });
}

async function load(): Promise<void> {
  const body = await api<{ items: Rule[] }>("/api/v1/admin/tax-rules");
  items.value = body.items;
}

async function create(): Promise<void> {
  error.value = "";
  message.value = "";
  try {
    await api("/api/v1/admin/tax-rules", {
      method: "POST",
      body: JSON.stringify({
        fyLabel: fyLabel.value,
        regime: regime.value,
        notes: notes.value,
        sourceName: sourceName.value,
        sourceUrl: sourceUrl.value,
        standardDeduction: Number(standardDeduction.value),
        rebateLimit: Number(rebateLimit.value),
        cessPercent: Number(cessPercent.value),
        slabs: parseSlabs(),
      }),
    });
    message.value = "Saved as draft. Publish to send it to the Android calculators.";
    await load();
  } catch (caught) {
    error.value = caught instanceof Error ? caught.message : "Could not save.";
  }
}

async function publish(id: string): Promise<void> {
  await api(`/api/v1/admin/tax-rules/${id}/publish`, { method: "POST" });
  message.value = "Published. The phone uses this set for that regime.";
  await load();
}

onMounted(() => {
  load().catch((caught: unknown) => {
    error.value = caught instanceof Error ? caught.message : "Could not load tax rules.";
  });
});
</script>

<template>
  <section>
    <h1>Tax calculator rules</h1>
    <p class="banner">
      These numbers go to the Tax &amp; Salary calculators on the phone. Type figures from an official source and keep the https link.
      Member expenses, hours, and salary logs stay on each phone and are not uploaded here.
    </p>
    <p v-if="error" class="error" role="alert">{{ error }}</p>
    <p v-if="message" class="banner">{{ message }}</p>
    <form class="card" @submit.prevent="create">
      <label>Financial year<input v-model="fyLabel" required /></label>
      <label>Regime
        <select v-model="regime">
          <option value="old">Old</option>
          <option value="new">New</option>
        </select>
      </label>
      <label>Notes<textarea v-model="notes" rows="3" placeholder="Short note shown under the calculator" /></label>
      <label>Source name<input v-model="sourceName" /></label>
      <label>Source URL<input v-model="sourceUrl" type="url" /></label>
      <label>Standard deduction<input v-model="standardDeduction" /></label>
      <label>Rebate until taxable income<input v-model="rebateLimit" /></label>
      <label>Cess %<input v-model="cessPercent" /></label>
      <label>Slabs (width, rate percent per line)<textarea v-model="slabsText" rows="8" /></label>
      <button type="submit">Save draft</button>
    </form>
    <article v-for="item in items" :key="item.id" class="card">
      <h2>{{ item.fyLabel }} · {{ item.regime }} {{ item.published ? "(live on phone)" : "(draft)" }}</h2>
      <p>{{ item.notes }}</p>
      <p v-if="item.sourceUrl"><a :href="item.sourceUrl" target="_blank" rel="noreferrer">{{ item.sourceName || item.sourceUrl }}</a></p>
      <p>Std {{ item.standardDeduction ?? "—" }} · rebate {{ item.rebateLimit ?? "—" }} · cess {{ item.cessPercent ?? "—" }}%</p>
      <p>{{ item.slabs.map((slab) => `${slab.upTo} @ ${slab.ratePercent}%`).join(" · ") }}</p>
      <button v-if="!item.published" type="button" @click="publish(item.id)">Publish to app</button>
    </article>
  </section>
</template>
