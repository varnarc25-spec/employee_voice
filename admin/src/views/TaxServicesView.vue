<script setup lang="ts">
import { onMounted, ref } from "vue";
import { api } from "../api";

interface Lead {
  id: string;
  kind: string;
  packageName: string | null;
  status: string;
  contactName: string;
  phone?: string;
  note: string;
  resultSummary: string | null;
  member?: string | null;
  createdAt: string;
}

const statuses = ["New", "Contacted", "Qualified", "Documents pending", "Completed"];
const counts = ref<Record<string, number>>({});
const total = ref(0);
const items = ref<Lead[]>([]);
const error = ref("");
const note = ref<Record<string, string>>({});

async function load(): Promise<void> {
  const summary = await api<{ total: number; counts: Record<string, number> }>("/api/v1/admin/tax-services/summary");
  const leads = await api<{ items: Lead[] }>("/api/v1/admin/tax-services/leads");
  total.value = summary.total;
  counts.value = summary.counts;
  items.value = leads.items;
}

onMounted(async () => {
  try {
    await load();
  } catch (caught) {
    error.value = caught instanceof Error ? caught.message : "Could not load tax requests.";
  }
});

async function save(lead: Lead, status: string): Promise<void> {
  error.value = "";
  try {
    await api(`/api/v1/admin/tax-services/leads/${lead.id}`, { method: "POST", body: JSON.stringify({ status, note: note.value[lead.id] || "" }) });
    note.value[lead.id] = "";
    await load();
  } catch (caught) {
    error.value = caught instanceof Error ? caught.message : "Could not update that request.";
  }
}
</script>

<template>
  <section>
    <h1>Tax services</h1>
    <p class="banner">Enquiries people sent from Tax Centre. Community posts and organizing interest are not included. Only a tax officer or an administrator can open this page.</p>
    <p v-if="error" class="error" role="alert">{{ error }}</p>
    <p>{{ total }} requests. <span v-for="status in statuses" :key="status">{{ status }} {{ counts[status] || 0 }}. </span></p>
    <p v-if="items.length === 0">No tax requests yet.</p>
    <table v-else>
      <thead>
        <tr>
          <th>When</th>
          <th>Member</th>
          <th>Request</th>
          <th>Contact</th>
          <th>Status</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="lead in items" :key="lead.id">
          <td>{{ lead.createdAt.slice(0, 10) }}</td>
          <td>{{ lead.member || "Member" }}</td>
          <td>
            {{ lead.kind }}<br />
            {{ lead.packageName }}
            <div>{{ lead.note }}</div>
            <div v-if="lead.resultSummary">Shared headline: {{ lead.resultSummary }}</div>
          </td>
          <td>{{ lead.contactName }}<br />{{ lead.phone }}</td>
          <td>
            <select :value="lead.status" @change="save(lead, ($event.target as HTMLSelectElement).value)">
              <option v-for="status in statuses" :key="status">{{ status }}</option>
            </select>
            <input v-model="note[lead.id]" placeholder="Follow-up note" />
            <button type="button" @click="save(lead, lead.status)">Save note</button>
          </td>
        </tr>
      </tbody>
    </table>
  </section>
</template>
