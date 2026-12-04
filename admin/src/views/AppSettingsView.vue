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
const logoPreview = ref("");
const iconPreview = ref("");
const error = ref("");
const notice = ref("");
const saving = ref(false);
const swatches = [
  { key: "primary" as const, label: "Primary" },
  { key: "accent" as const, label: "Accent" },
  { key: "background" as const, label: "Background" },
  { key: "surface" as const, label: "Surface" },
  { key: "text" as const, label: "Text" },
  { key: "subtle" as const, label: "Muted text" },
  { key: "muted" as const, label: "Muted surface" },
  { key: "border" as const, label: "Border" },
];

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
  if (target === "logo") {
    if (logoPreview.value.startsWith("blob:")) URL.revokeObjectURL(logoPreview.value);
    logoFile.value = file;
    logoPreview.value = file ? URL.createObjectURL(file) : "";
  } else {
    if (iconPreview.value.startsWith("blob:")) URL.revokeObjectURL(iconPreview.value);
    iconFile.value = file;
    iconPreview.value = file ? URL.createObjectURL(file) : "";
  }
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
  <section class="settings">
    <header class="settings-head">
      <div>
        <h1>App settings</h1>
        <p>Branding and sign-in keys for this installation. Secrets are not shown again after you save.</p>
      </div>
      <button type="button" :disabled="saving" @click="save">{{ saving ? "Saving…" : "Save settings" }}</button>
    </header>
    <p v-if="error" class="error" role="alert">{{ error }}</p>
    <p v-if="notice" class="banner">{{ notice }}</p>
    <form @submit.prevent="save">
      <div class="settings-grid">
        <section class="card">
          <h2>Identity</h2>
          <label>Application name<input v-model="form.appName" maxlength="80" required /></label>
          <label>Tagline<input v-model="form.tagline" maxlength="160" /></label>
          <label>Support email<input v-model="form.supportEmail" type="email" maxlength="160" /></label>
          <label>Public website<input v-model="form.websiteUrl" type="url" maxlength="300" placeholder="https://" /></label>
        </section>
        <section class="card preview" :style="{ background: form.colors.background, color: form.colors.text, borderColor: form.colors.border }">
          <div class="preview-bar" :style="{ background: form.colors.primary, color: '#fff' }">
            <img v-if="form.logoUrl" :src="absolute(form.logoUrl)" alt="" />
            <strong>{{ form.appName || "Application name" }}</strong>
          </div>
          <p :style="{ color: form.colors.subtle }">{{ form.tagline || "Tagline" }}</p>
          <span class="preview-chip" :style="{ background: form.colors.accent }">Accent</span>
        </section>
        <section class="card">
          <h2>Logo and icon</h2>
          <div class="asset">
            <div class="thumb">
              <img v-if="logoPreview || form.logoUrl" :src="logoPreview || absolute(form.logoUrl)" alt="Current logo" />
              <span v-else>No logo</span>
            </div>
            <div>
              <label>Logo URL<input v-model="form.logoUrl" placeholder="https:// or upload a file" /></label>
              <label>Upload logo<input type="file" accept="image/png,image/jpeg,image/webp,image/gif,image/svg+xml" @change="pick($event, 'logo')" /></label>
            </div>
          </div>
          <div class="asset">
            <div class="thumb icon">
              <img v-if="iconPreview || form.iconUrl" :src="iconPreview || absolute(form.iconUrl)" alt="Current icon" />
              <span v-else>No icon</span>
            </div>
            <div>
              <label>Icon URL<input v-model="form.iconUrl" placeholder="Favicon or app icon" /></label>
              <label>Upload icon<input type="file" accept="image/png,image/jpeg,image/webp,image/gif,image/svg+xml" @change="pick($event, 'icon')" /></label>
            </div>
          </div>
        </section>
        <section class="card">
          <h2>Colours</h2>
          <div class="swatches">
            <label v-for="swatch in swatches" :key="swatch.key">
              {{ swatch.label }}
              <span class="swatch">
                <input v-model="form.colors[swatch.key]" type="color" />
                <input v-model="form.colors[swatch.key]" maxlength="7" />
              </span>
            </label>
          </div>
        </section>
      </div>
      <section class="card">
        <h2>Sign-in providers</h2>
        <p class="hint">Create these in Google Cloud, LinkedIn, and MSG91. The Android app uses the first Google web client id.</p>
        <div class="provider-grid">
          <label>Google web client ids<textarea v-model="form.googleClientIds" rows="4" placeholder="….apps.googleusercontent.com" /></label>
          <div>
            <label>LinkedIn client id<input v-model="form.linkedInClientId" maxlength="120" /></label>
            <label>LinkedIn redirect URI<input v-model="form.linkedInRedirectUri" maxlength="300" placeholder="https://your-host/auth/linkedin/callback" /></label>
            <label>LinkedIn client secret<input v-model="form.linkedInClientSecret" type="password" :placeholder="form.linkedInSecretSet ? 'Saved. Leave blank to keep.' : 'Paste secret'" autocomplete="new-password" /></label>
          </div>
          <div>
            <label>MSG91 template id<input v-model="form.msg91TemplateId" maxlength="80" /></label>
            <label>MSG91 auth key<input v-model="form.msg91AuthKey" type="password" :placeholder="form.msg91KeySet ? 'Saved. Leave blank to keep.' : 'Paste auth key'" autocomplete="new-password" /></label>
          </div>
        </div>
      </section>
    </form>
  </section>
</template>

<style scoped>
.settings-head { display: flex; justify-content: space-between; gap: 1rem; align-items: flex-start; }
.settings-head p { margin-top: 0; color: var(--varnarc-subtle); max-width: 40rem; }
.settings-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.75rem; }
.preview { min-height: 10rem; }
.preview-bar { display: flex; align-items: center; gap: 0.6rem; margin: -1rem -1rem 1rem; padding: 0.8rem 1rem; border-radius: 8px 8px 0 0; }
.preview-bar img { height: 36px; width: auto; background: #fff; object-fit: contain; }
.preview-chip { display: inline-block; color: #fff; border-radius: 999px; padding: 0.2rem 0.7rem; font-size: 0.8rem; }
.asset { display: flex; gap: 0.75rem; align-items: flex-start; }
.thumb {
  display: flex;
  align-items: center;
  justify-content: center;
  width: 7.5rem;
  min-width: 7.5rem;
  height: 4.5rem;
  border: 1px solid var(--varnarc-border);
  border-radius: 8px;
  background: var(--varnarc-muted);
  color: var(--varnarc-subtle);
  font-size: 0.75rem;
  overflow: hidden;
}
.thumb img { max-width: 100%; max-height: 100%; object-fit: contain; }
.thumb.icon { width: 4.5rem; min-width: 4.5rem; }
.swatches { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem 1rem; }
.swatch { display: flex; gap: 0.4rem; align-items: center; }
.swatch input[type="color"] { width: 2.5rem; min-width: 2.5rem; padding: 0.15rem; }
.swatch input[type="text"], .swatch input:not([type="color"]) { max-width: none; }
.provider-grid { display: grid; grid-template-columns: 1.2fr 1fr 0.8fr; gap: 1rem; }
.provider-grid textarea, .provider-grid input, .card input, .card textarea { max-width: none; }
.hint { color: var(--varnarc-subtle); margin-top: 0; }
.settings h2 { margin: 0 0 1rem; font-size: 1.125rem; font-weight: 600; }
@media (max-width: 900px) {
  .settings-grid, .provider-grid, .swatches { grid-template-columns: 1fr; }
}
</style>
