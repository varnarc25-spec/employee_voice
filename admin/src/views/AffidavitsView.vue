<script setup lang="ts">
import { onMounted, ref, watch } from "vue";
import { useRoute, useRouter } from "vue-router";
import { api } from "../api";

interface Summary {
  nominations: number;
  accepted: number;
  rejected: number;
  withdrawn: number;
  elections: number;
}
interface Filters {
  elections: { id: number; name: string; year: number }[];
  states: string[];
}
interface Candidate {
  id: string;
  name: string;
  party: string;
  status: string;
  state: string;
  constituency: string;
  election: string;
  house: string;
  pollKind: string;
  photoUrl: string | null;
  profileUrl: string;
}
interface Page {
  items: Candidate[];
  total: number;
  page: number;
  pageCount: number;
}

const route = useRoute();
const router = useRouter();
const summary = ref<Summary | null>(null);
const filters = ref<Filters | null>(null);
const pageData = ref<Page | null>(null);
const error = ref("");
const loading = ref(false);
const electionId = ref("");
const state = ref("");
const status = ref("");
const search = ref("");

function textQuery(value: unknown): string {
  return typeof value === "string" ? value : "";
}

async function load(): Promise<void> {
  error.value = "";
  loading.value = true;
  try {
    const query = new URLSearchParams({ page: textQuery(route.query.page) || "1", pageSize: "25" });
    if (textQuery(route.query.electionId)) query.set("electionId", textQuery(route.query.electionId));
    if (textQuery(route.query.state)) query.set("state", textQuery(route.query.state));
    if (textQuery(route.query.status)) query.set("status", textQuery(route.query.status));
    if (textQuery(route.query.q)) query.set("q", textQuery(route.query.q));
    const [counts, options, list] = await Promise.all([
      api<Summary>("/api/v1/admin/affidavits/summary"),
      api<Filters>("/api/v1/admin/affidavits/filters"),
      api<Page>(`/api/v1/admin/affidavits?${query.toString()}`),
    ]);
    summary.value = counts;
    filters.value = options;
    pageData.value = list;
  } catch (caught) {
    error.value = caught instanceof Error ? caught.message : "Could not load candidate affidavits.";
  } finally {
    loading.value = false;
  }
}

function applyFilters(): void {
  const query: Record<string, string> = {};
  if (electionId.value) query.electionId = electionId.value;
  if (state.value) query.state = state.value;
  if (status.value) query.status = status.value;
  if (search.value.trim()) query.q = search.value.trim();
  void router.push({ path: "/affidavits", query });
}

function go(page: number): void {
  void router.push({ path: "/affidavits", query: { ...route.query, page: page > 1 ? String(page) : undefined } });
}

watch(() => route.query, () => {
  electionId.value = textQuery(route.query.electionId);
  state.value = textQuery(route.query.state);
  status.value = textQuery(route.query.status);
  search.value = textQuery(route.query.q);
  void load();
});

onMounted(() => {
  electionId.value = textQuery(route.query.electionId);
  state.value = textQuery(route.query.state);
  status.value = textQuery(route.query.status);
  search.value = textQuery(route.query.q);
  void load();
});
</script>

<template>
  <section>
    <h1>Candidate affidavits</h1>
    <p class="banner">
      Election Commission candidate list for 2024–2026. Age, address, and the affidavit PDF are not stored yet.
      Open the ECI profile for the original filing.
    </p>
    <p v-if="summary" class="banner">
      {{ summary.elections }} elections · {{ summary.nominations.toLocaleString() }} candidates ·
      {{ summary.accepted.toLocaleString() }} accepted · {{ summary.rejected.toLocaleString() }} rejected ·
      {{ summary.withdrawn.toLocaleString() }} withdrawn
    </p>
    <p v-if="error" class="error" role="alert">{{ error }}</p>
    <form class="filters" @submit.prevent="applyFilters">
      <label>
        Election
        <select v-model="electionId">
          <option value="">All elections</option>
          <option v-for="item in filters?.elections ?? []" :key="item.id" :value="String(item.id)">{{ item.name }}</option>
        </select>
      </label>
      <label>
        State
        <select v-model="state">
          <option value="">All states</option>
          <option v-for="name in filters?.states ?? []" :key="name" :value="name">{{ name }}</option>
        </select>
      </label>
      <label>
        Status
        <select v-model="status">
          <option value="">All statuses</option>
          <option>Accepted</option>
          <option>Rejected</option>
          <option>Withdrawn</option>
        </select>
      </label>
      <label>
        Name
        <input v-model="search" type="search" placeholder="Candidate name" />
      </label>
      <button type="submit">Filter</button>
    </form>
    <p v-if="loading">Loading…</p>
    <template v-else>
      <p>{{ (pageData?.total ?? 0).toLocaleString() }} candidates</p>
      <table>
        <thead>
          <tr><th>Candidate</th><th>Party</th><th>Status</th><th>Constituency</th><th>Election</th><th>Affidavit</th></tr>
        </thead>
        <tbody>
          <tr v-for="row in pageData?.items ?? []" :key="row.id">
            <td>
              <img v-if="row.photoUrl" :src="row.photoUrl" alt="" width="36" height="36" style="border-radius: 50%; object-fit: cover; vertical-align: middle; margin-right: 8px;" />
              {{ row.name }}
            </td>
            <td>{{ row.party }}</td>
            <td>{{ row.status }}</td>
            <td>{{ row.constituency }}<br /><span class="hint">{{ row.state }}</span></td>
            <td>{{ row.election }}<br /><span class="hint">{{ row.house }} · {{ row.pollKind }}</span></td>
            <td><a class="signout" :href="row.profileUrl" target="_blank" rel="noreferrer">ECI profile</a></td>
          </tr>
          <tr v-if="(pageData?.items.length ?? 0) === 0"><td colspan="6">No candidates match these filters.</td></tr>
        </tbody>
      </table>
      <div v-if="(pageData?.pageCount ?? 1) > 1" class="pager">
        <button class="secondary" type="button" :disabled="(pageData?.page ?? 1) <= 1" @click="go((pageData?.page ?? 1) - 1)">Previous</button>
        <span>Page {{ pageData?.page }} of {{ pageData?.pageCount }}</span>
        <button class="secondary" type="button" :disabled="(pageData?.page ?? 1) >= (pageData?.pageCount ?? 1)" @click="go((pageData?.page ?? 1) + 1)">Next</button>
      </div>
    </template>
  </section>
</template>
