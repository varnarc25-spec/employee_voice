<script setup lang="ts">
import { onMounted, ref, watch } from "vue";
import { api } from "../api";

interface TableRow {
  name: string;
  estimatedRows: number;
}
interface ColumnInfo {
  name: string;
  type: string;
}
interface TablePage {
  name: string;
  columns: ColumnInfo[];
  limit: number;
  offset: number;
  items: Record<string, unknown>[];
}

const tables = ref<TableRow[]>([]);
const selected = ref("");
const search = ref("");
const page = ref<TablePage | null>(null);
const error = ref("");
const loading = ref(false);

async function loadTables(): Promise<void> {
  error.value = "";
  const body = await api<{ items: TableRow[] }>("/api/v1/admin/database/tables");
  tables.value = body.items;
  if (!selected.value && body.items.length) selected.value = body.items[0].name;
}

async function loadRows(): Promise<void> {
  if (!selected.value) return;
  loading.value = true;
  error.value = "";
  try {
    const query = new URLSearchParams({ limit: "50", offset: "0" });
    if (search.value.trim()) query.set("q", search.value.trim());
    page.value = await api<TablePage>(`/api/v1/admin/database/tables/${selected.value}?${query.toString()}`);
  } catch (reason) {
    page.value = null;
    error.value = reason instanceof Error ? reason.message : "The table did not load.";
  } finally {
    loading.value = false;
  }
}

function cell(value: unknown): string {
  if (value == null) return "";
  if (typeof value === "object") return JSON.stringify(value);
  return String(value);
}

onMounted(async () => {
  try {
    await loadTables();
  } catch (reason) {
    error.value = reason instanceof Error ? reason.message : "The database did not load.";
  }
});

watch(selected, () => {
  search.value = "";
  void loadRows();
});
</script>

<template>
  <section>
    <h1>Database</h1>
    <p class="banner">Tables in the employee_voice database on this server. This view reads rows. It does not change them.</p>
    <p v-if="error" class="error" role="alert">{{ error }}</p>
    <div class="filters">
      <label>
        Table
        <select v-model="selected">
          <option v-for="table in tables" :key="table.name" :value="table.name">{{ table.name }} ({{ table.estimatedRows }})</option>
        </select>
      </label>
      <label>
        Search text
        <input v-model="search" type="search" placeholder="Tadpatri or Tadipatri" @keyup.enter="loadRows" />
      </label>
      <button type="button" @click="loadRows">Search</button>
    </div>
    <p v-if="loading">Loading…</p>
    <table v-else-if="page">
      <thead>
        <tr>
          <th v-for="column in page.columns" :key="column.name">{{ column.name }}</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="(row, index) in page.items" :key="index">
          <td v-for="column in page.columns" :key="column.name">{{ cell(row[column.name]) }}</td>
        </tr>
        <tr v-if="page.items.length === 0"><td :colspan="page.columns.length">No rows match.</td></tr>
      </tbody>
    </table>
  </section>
</template>
