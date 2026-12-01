"use client";

import { useEffect } from "react";

const base = process.env.NEXT_PUBLIC_EMPLOYEE_VOICE_API ?? "http://127.0.0.1:5080";

export function AppTheme() {
  useEffect(() => {
    fetch(`${base}/api/v1/app-settings`)
      .then((response) => (response.ok ? response.json() : null))
      .then((settings) => {
        if (!settings?.colors) return;
        const root = document.documentElement;
        root.style.setProperty("--ev-primary", settings.colors.primary);
        root.style.setProperty("--ev-accent", settings.colors.accent);
        root.style.setProperty("--ev-bg", settings.colors.background);
        root.style.setProperty("--ev-surface", settings.colors.surface);
        root.style.setProperty("--ev-text", settings.colors.text);
        if (settings.colors.subtle) root.style.setProperty("--ev-subtle", settings.colors.subtle);
        if (settings.colors.border) root.style.setProperty("--ev-border", settings.colors.border);
        document.body.style.background = settings.colors.background;
        document.body.style.color = settings.colors.text;
        if (settings.appName) document.title = settings.appName;
        if (settings.iconUrl) {
          const href = String(settings.iconUrl).startsWith("http") ? settings.iconUrl : `${base}${settings.iconUrl}`;
          let icon = document.querySelector<HTMLLinkElement>("link[rel='icon']");
          if (!icon) {
            icon = document.createElement("link");
            icon.rel = "icon";
            document.head.append(icon);
          }
          icon.href = href;
        }
      })
      .catch(() => undefined);
  }, []);
  return null;
}
