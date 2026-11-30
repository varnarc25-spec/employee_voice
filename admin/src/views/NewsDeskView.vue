<script setup lang="ts">
import { onMounted, ref } from "vue";
import { api } from "../api";

type Source = { id: string; name: string; source_type: string; enabled: boolean; publish_mode: string; last_fetched_at: string | null };
type Article = { id: string; headline: string; summary: string | null; canonical_url: string; publisher: string; status: string };

const sources = ref<Source[]>([]);
const articles = ref<Article[]>([]);
const message = ref("");

async function load(): Promise<void> {
  const sourceBody = await api<{ items: Source[] }>("/api/v1/admin/news/sources");
  const articleBody = await api<{ items: Article[] }>("/api/v1/admin/news/articles?status=pending_review");
  sources.value = sourceBody.items;
  articles.value = articleBody.items;
}

async function fetchNow(): Promise<void> {
  message.value = "";
  try {
    const body = await api<{ message: string }>("/api/v1/admin/news/fetch", { method: "POST" });
    message.value = body.message;
    await load();
  } catch (caught) {
    message.value = caught instanceof Error ? caught.message : "Fetch failed.";
  }
}

async function publish(id: string): Promise<void> {
  await api(`/api/v1/admin/news/articles/${id}/publish`, { method: "POST" });
  await load();
}

async function reject(id: string): Promise<void> {
  await api(`/api/v1/admin/news/articles/${id}/reject`, { method: "POST" });
  await load();
}

onMounted(() => {
  load().catch((caught) => {
    message.value = caught instanceof Error ? caught.message : "Could not load the news desk.";
  });
});
</script>

<template>
  <section>
    <h1>News desk</h1>
    <p>Headlines stay in review. Publishing adds a short source post to the feed. Full articles are not copied.</p>
    <button type="button" @click="fetchNow">Fetch now</button>
    <p role="status">{{ message }}</p>
    <h2>Sources</h2>
    <ul>
      <li v-for="source in sources" :key="source.id">
        {{ source.name }} · {{ source.source_type }} · {{ source.publish_mode }} · {{ source.enabled ? "enabled" : "disabled" }}
      </li>
    </ul>
    <h2>Waiting for review</h2>
    <article v-for="article in articles" :key="article.id">
      <h3>{{ article.headline }}</h3>
      <p>{{ article.summary }}</p>
      <p>{{ article.publisher }} · <a :href="article.canonical_url" target="_blank" rel="noreferrer">Original</a></p>
      <button type="button" @click="publish(article.id)">Publish</button>
      <button type="button" @click="reject(article.id)">Reject</button>
    </article>
    <p v-if="articles.length === 0">Nothing is waiting.</p>
  </section>
</template>
