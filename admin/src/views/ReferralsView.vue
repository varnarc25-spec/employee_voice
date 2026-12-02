<script setup lang="ts">
import { onMounted, ref } from "vue";
import { api } from "../api";

interface Referral {
  referralId: string;
  code: string;
  inviteeLabel: string;
  inviteePhone: string | null;
  status: string;
  createdAt: string;
  joinedAt: string | null;
  referrerName: string;
  referrerCode: string | null;
  memberName: string | null;
}

const items = ref<Referral[]>([]);
const error = ref("");

onMounted(async () => {
  try {
    const body = await api<{ items: Referral[] }>("/api/v1/admin/referrals");
    items.value = body.items;
  } catch (caught) {
    error.value = caught instanceof Error ? caught.message : "Could not load referrals.";
  }
});
</script>

<template>
  <section>
    <h1>Referrals</h1>
    <p class="banner">People members invited from the app. Phone numbers are shown as the last four digits only. Member expenses and tax tools are not listed here.</p>
    <p v-if="error" class="error" role="alert">{{ error }}</p>
    <p v-else-if="items.length === 0">No referrals yet.</p>
    <table v-else>
      <thead>
        <tr>
          <th>Referrer</th>
          <th>Their code</th>
          <th>Shared as</th>
          <th>Referral ID</th>
          <th>Status</th>
          <th>Date</th>
        </tr>
      </thead>
      <tbody>
        <tr v-for="item in items" :key="item.referralId">
          <td>{{ item.referrerName }}</td>
          <td>{{ item.referrerCode ?? item.code }}</td>
          <td>{{ item.inviteeLabel }}{{ item.inviteePhone ? ` · ${item.inviteePhone}` : "" }}</td>
          <td>{{ item.referralId }}</td>
          <td>{{ item.status === "joined" ? `Joined${item.memberName ? ` as ${item.memberName}` : ""}` : "Invited" }}</td>
          <td>{{ item.createdAt.slice(0, 10) }}</td>
        </tr>
      </tbody>
    </table>
  </section>
</template>
