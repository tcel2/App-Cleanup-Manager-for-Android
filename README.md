# Android App Cleanup Manager

> **Note:** This entire project (including all scripts, prompts, and this `README.md`) was completely AI-generated.

A lightweight, local-first workflow for auditing, categorizing, and cleaning up installed Android apps without root access or modifying your current launcher.

It combines **Termux + Shizuku** to extract accurate per-app storage metrics, an **AI assistant context file** (`AI-context_appManagerHelper.md`) to guide the workflow and categorize apps, and a **self-contained HTML dashboard** with native `intent://` deep links to launch apps or jump straight to Android's **App Info** screen.

---

## Features

- **No Root Required:** Uses Shizuku (`rish`) and `dumpsys diskstats` to read full app, data, and cache sizes for both User and System packages.
- **Smart System App Filtering:** Automatically filters out small system packages below a configurable size threshold (default: `50 MB`).
- **AI-Guided Workflow:** `AI-context_appManagerHelper.md` sets up an AI assistant to walk you through exporting your app list and automatically grouping packages into `categories.txt`.
- **Offline Interactive Dashboard:** Generates a single dark-mode HTML file (`app_cleanup_manager.html`) featuring:
  - Collapsible categories sorted by total storage footprint (with `System Apps` and `Uncategorized` pinned to the bottom)
  - Live search by **App Name** or **Package ID**
  - Sort toggle (**Largest** vs. **A–Z**)
  - Direct **Open** and **App Info** (`intent://`) action buttons
  - Persistent review tracking (`localStorage`) with a **Hide Reviewed** toggle

---

## Prerequisites

1. **Android Device** with [Shizuku](https://rikka.app) installed and running (via Wireless Debugging or ADB).
2. **[Termux](https://f-droid.org)** installed (F-Droid version recommended).
3. **Termux Storage & Packages:**
   ```bash
   termux-setup-storage
   pkg update && pkg install aapt python termux-api
   ```
   *(Note: `termux-api` and the companion [Termux:API](https://f-droid.org) app are optional, used only for completion notifications and TTS alerts.)*
4. **Shizuku `rish` Setup:**
   - Open Shizuku → **Use Shizuku in terminal apps** → **Export files**.
   - Place `rish` and `rish_shizuku.dex` into `/data/data/com.termux/files/usr/bin/` (and update the `PKG` name inside `rish` to `com.termux` if needed) and make `rish` executable (`chmod +x`).
5. **Chromium-based or Samsung Browser:** Chrome, Brave, Vivaldi, or Samsung Internet (required for `intent://` links to open Android Settings directly).

---

## Repository Files

| File | Description |
| :--- | :--- |
| `AI-context_appManagerHelper.md` | Context prompt uploaded to an AI assistant first to guide the step-by-step workflow and auto-categorize your apps. |
| `export_installed_apps.sh` | Queries Shizuku + `aapt` to export `installed_apps_<timestamp>.csv` to `/sdcard/Download`. |
| `generate_app_cleanup_manager.sh` | Combines the exported CSV and `categories.txt` to build `app_cleanup_manager.html`. |

---

## Quick Start

1. **Prepare the Termux Scripts:** Make both shell scripts executable before starting:
   ```bash
   chmod +x export_installed_apps.sh generate_app_cleanup_manager.sh
   ```
2. **Start with the AI Assistant:** Open a new chat with your preferred AI assistant (Gemini, ChatGPT, Claude, etc.) and upload or paste `AI-context_appManagerHelper.md` as your first message.
3. **Follow the Step-by-Step Workflow:** All step-by-step execution instructions are already documented directly inside `AI-context_appManagerHelper.md` (intentionally not duplicated here to keep a single source of truth)—you can also read that file directly or let the AI guide you through each step.

### Optional CLI Flags

- **Exporter (`export_installed_apps.sh`):**
  - `-s <MB>`: Minimum size cutoff in MB for System apps (default: `50`, use `0` to include all).
- **HTML Generator (`generate_app_cleanup_manager.sh`):**
  - `-c <path>`: Path to `installed_apps_<timestamp>.csv` (defaults to the latest in `/sdcard/Download`).
  - `-m <path>`: Path to `categories.txt` (defaults to `/sdcard/Download/categories.txt`).
  - `-o <path>`: Output HTML path (defaults to `/sdcard/Download/app_cleanup_manager.html`).

---

## Troubleshooting

- **`'rish' not found`:** Ensure `rish` and `rish_shizuku.dex` are exported from Shizuku into `$PREFIX/bin` and `chmod +x $PREFIX/bin/rish` has been run.
- **`intent://` links open Google Play instead of App Info:** Make sure you open `app_cleanup_manager.html` in a Chromium-based browser (Chrome, Brave, Vivaldi) or Samsung Internet. Firefox and in-app file viewers block `android.settings.APPLICATION_DETAILS_SETTINGS` intents and trigger the Play Store fallback URL.
- **Permission denied on `/sdcard/Download`:** Run `termux-setup-storage` and grant storage permissions to Termux.
