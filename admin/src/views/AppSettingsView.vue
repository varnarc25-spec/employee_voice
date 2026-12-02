<script setup lang="ts">
import { onMounted, ref } from "vue";
import { api } from "../api";

interface AppSettings {
  appName: string;
  tagline: string;
  supportEmail: string;
  websiteUrl: string;
  logoUrl: string | null;
  iconUrl: string | null;
  googleClientIds: string;
  linkedInClientId: string;
  linkedInRedirectUri: string;
  linkedInSecretSet: boolean;
  linkedInClientSecret: string;
  msg91TemplateId: string;
  msg91KeySet: boolean;
  msg91AuthKey: string;
  colors: {
    primary: string;
    accent: string;
    background: string;
    surface: string;
    text: string;
    subtle: string;
    muted: string;
    border: string;
  };
}

const base = (import.meta.env.VITE_API_BASE_URL as string | undefined) ?? "http://localhost:5080";
const form = ref<AppSettings>({
  appName: "",
  tagline: "",
  supportEmail: "",
  websiteUrl: "",
  logoUrl: "",
  iconUrl: "",
  googleClientIds: "",
  linkedInClientId: "",
  linkedInRedirectUri: "",
  linkedInSecretSet: false,
  linkedInClientSecret: "",
  msg91TemplateId: "",
  msg91KeySet: false,
  msg91AuthKey: "",
  colors: {
    primary: "#0b3d5c",
    accent: "#c45c26",
    background: "#f7f9fb",
    surface: "#ffffff",
    text: "#142033",
    subtle: "#5b677a",
    muted: "#eef3f7",
    border: "#d8dee9",
  },
});
const logoFile = ref<File | null>(null);
const iconFile = ref<File | null>(null);
const error = ref("");
const notice = ref("");
const saving = ref(false);

function absolute(url: string | null): string {
  if (!url) return "";
  return url.startsWith("http") ? url : `${base}${url}`;
}

async function load(): Promise<void> {
  error.value = "";
  const settings = await api<AppSettings>("/api/v1/app-settings");
  form.value = { ...settings, logoUrl: settings.logoUrl ?? "", iconUrl: settings.iconUrl ?? "" };
}

function pick(event: Event, target: "logo" | "icon"): void {
  const input = event.target as HTMLInputElement;
  const file = input.files?.[0] ?? null;
  if (target === "logo") logoFile.value = file;
  else iconFile.value = file;
}

function filePayload(file: File | null): Promise<{ data: string; type: string } | null> {
  if (!file) return Promise.resolve(null);
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve({ data: String(reader.result).split(",")[1] ?? "", type: file.type });
    reader.onerror = () => reject(new Error("Could not read that image."));
    reader.readAsDataURL(file);
  });
}

async function save(): Promise<void> {
  error.value = "";
  notice.value = "";
  saving.value = true;
  try {
    const logo = await filePayload(logoFile.value);
    const icon = await filePayload(iconFile.value);
    const saved = await api<AppSettings>("/api/v1/admin/app-settings", {
      method: "PUT",
      body: JSON.stringify({
        ...form.value,
        logoUrl: form.value.logoUrl || null,
        iconUrl: form.value.iconUrl || null,
        logoDataBase64: logo?.data,
        logoContentType: logo?.type,
        iconDataBase64: icon?.data,
        iconContentType: icon?.type,
      }),
    });
    form.value = { ...saved, logoUrl: saved.logoUrl ?? "", iconUrl: saved.iconUrl ?? "" };
    logoFile.value = null;
    iconFile.value = null;
    notice.value = "Saved. Branding and sign-in details apply to the Android app on the next open.";
    window.location.reload();
  } catch (caught) {
    error.value = caught instanceof Error ? caught.message : "Could not save app settings.";
  } finally {
    saving.value = false;
  }
}

onMounted(() => {
  load().catch((caught: unknown) => {
    error.value = caught instanceof Error ? caught.message : "Could not load app settings.";
  });
});
</script>

<template>
  <section>
    <h1>App settings</h1>
    <p class="banner">Branding and sign-in keys for this installation. Each buyer sets their own Google, LinkedIn, and MSG91 values here. Secrets are not shown after save.</p>
    <p v-if="error" class="error" role="alert">{{ error }}</p>
    <p v-if="notice" class="banner">{{ notice }}</p>
    <form class="card" @submit.prevent="save">
      <label>Application name<input v-model="form.appName" maxlength="80" required /></label>
      <label>Tagline<input v-model="form.tagline" maxlength="160" /></label>
      <label>Support email<input v-model="form.supportEmail" type="email" maxlength="160" /></label>
      <label>Public website<input v-model="form.websiteUrl" type="url" maxlength="300" placeholder="https://" /></label>
      <label>Logo URL<input v-model="form.logoUrl" placeholder="https:// or leave blank and upload" /></label>
      <label>Upload logo<input type="file" accept="image/png,image/jpeg,image/webp,image/gif,image/svg+xml" @change="pick($event, 'logo')" /></label>
      <img v-if="form.logoUrl" :src="absolute(form.logoUrl)" alt="" style="height: 48px; background: #fff" />
      <label>Icon URL<input v-model="form.iconUrl" placeholder="Favicon or app icon" /></label>
      <label>Upload icon<input type="file" accept="image/png,image/jpeg,image/webp,image/gif,image/svg+xml" @change="pick($event, 'icon')" /></label>
      <img v-if="form.iconUrl" :src="absolute(form.iconUrl)" alt="" style="height: 32px; background: #fff" />
      <label>Primary<input v-model="form.colors.primary" type="color" /></label>
      <label>Accent<input v-model="form.colors.accent" type="color" /></label>
      <label>Background<input v-model="form.colors.background" type="color" /></label>
      <label>Surface<input v-model="form.colors.surface" type="color" /></label>
      <label>Text<input v-model="form.colors.text" type="color" /></label>
      <label>Muted text<input v-model="form.colors.subtle" type="color" /></label>
      <label>Muted surface<input v-model="form.colors.muted" type="color" /></label>
      <label>Border<input v-model="form.colors.border" type="color" /></label>
      <h2>Sign-in providers</h2>
      <p class="banner">Create these in Google Cloud, LinkedIn, and MSG91 for that customer. The Android app uses the first Google web client id as the server client id.</p>
      <label>Google web client ids<textarea v-model="form.googleClientIds" rows="3" placeholder="….apps.googleusercontent.com" /></label>
      <label>LinkedIn client id<input v-model="form.linkedInClientId" maxlength="120" /></label>
      <label>LinkedIn redirect URI<input v-model="form.linkedInRedirectUri" maxlength="300" placeholder="https://your-host/auth/linkedin/callback" /></label>
      <label>LinkedIn client secret<input v-model="form.linkedInClientSecret" type="password" :placeholder="form.linkedInSecretSet ? 'Saved. Leave blank to keep.' : 'Paste secret'" autocomplete="new-password" /></label>
      <label>MSG91 template id<input v-model="form.msg91TemplateId" maxlength="80" /></label>
      <label>MSG91 auth key<input v-model="form.msg91AuthKey" type="password" :placeholder="form.msg91KeySet ? 'Saved. Leave blank to keep.' : 'Paste auth key'" autocomplete="new-password" /></label>
      <button type="submit" :disabled="saving">{{ saving ? "Saving…" : "Save settings" }}</button>
    </form>
  </section>
</template>
