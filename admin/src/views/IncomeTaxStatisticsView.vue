<script setup lang="ts">
import { computed, onMounted, ref, watch } from "vue";
import { api } from "../api";

interface SnapshotItem {
  year: number;
  month: string;
  fetchedAt: string;
  statisticRows: number;
  stateFilings: number;
}
interface StatisticRow {
  label: string;
  values: string[];
}
interface StatisticTable {
  caption: string;
  rows: StatisticRow[];
}
interface StatisticTab {
  caption: string;
  tables: StatisticTable[];
}
interface SnapshotDetail {
  year: number;
  month: string;
  sourceUrl: string;
  fetchedAt: string;
  tabs: StatisticTab[];
}

const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const snapshots = ref<SnapshotItem[]>([]);
const detail = ref<SnapshotDetail | null>(null);
const year = ref<number | null>(null);
const month = ref("Jan");
const error = ref("");
const loading = ref(false);

const years = computed(() => [...new Set(snapshots.value.map((item) => item.year))]);

async function loadDetail(): Promise<void> {
  if (!year.value) return;
  loading.value = true;
  error.value = "";
  try {
    detail.value = await api<SnapshotDetail>(`/api/v1/admin/income-tax/snapshots/${year.value}/${month.value}`);
  } catch (caught) {
    detail.value = null;
    error.value = caught instanceof Error ? caught.message : "Could not load this month.";
  } finally {
    loading.value = false;
  }
}

onMounted(async () => {
  try {
    const page = await api<{ items: SnapshotItem[] }>("/api/v1/admin/income-tax/snapshots");
    snapshots.value = page.items;
    year.value = page.items[0]?.year ?? null;
    month.value = page.items[0]?.month ?? "Jan";
  } catch (caught) {
    error.value = caught instanceof Error ? caught.message : "Could not load income tax statistics.";
  }
});

watch([year, month], () => {
  void loadDetail();
});
</script>

<template>
  <section>
    <h1>Income tax statistics</h1>
    <p class="banner">Monthly e-filing figures stored from the public Income Tax statistics page. {{ snapshots.length }} months are on file.</p>
    <p v-if="error" class="error" role="alert">{{ error }}</p>
    <p v-if="years.length" class="filters">
      <label>
        Year
        <select v-model.number="year">
          <option v-for="item in years" :key="item" :value="item">{{ item }}</option>
        </select>
      </label>
      <label>
        Month
        <select v-model="month">
          <option v-for="item in months" :key="item" :value="item">{{ item }}</option>
        </select>
      </label>
      <a v-if="detail" class="signout" :href="detail.sourceUrl" target="_blank" rel="noreferrer">Source</a>
    </p>
    <p v-if="loading">Loading…</p>
    <template v-else-if="detail">
      <section v-for="tab in detail.tabs" :key="tab.caption">
        <h2>{{ tab.caption }}</h2>
        <article v-for="table in tab.tables" :key="table.caption">
          <h3>{{ table.caption }}</h3>
          <table>
            <thead>
              <tr><th>Item</th><th>Values</th></tr>
            </thead>
            <tbody>
              <tr v-for="row in table.rows" :key="row.label">
                <td>{{ row.label }}</td>
                <td>{{ row.values.join(" · ") }}</td>
              </tr>
            </tbody>
          </table>
        </article>
      </section>
    </template>
  </section>
</template>
