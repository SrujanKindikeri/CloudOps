# LifeFlow UI Diagnostic Report

**Date:** 2026-11-18  
**Scope:** Broken UI at http://localhost:3000 — "Unexpected error" screen, missing CSS, unstyled navigation  
**Status:** Root causes identified, no changes made yet — awaiting approval

---

## Environment

| Item | Value |
|---|---|
| Serving process | Docker container `lifeflow-phase3` (image `lifeflow:phase3`) |
| Port | `0.0.0.0:3000 → container:3000` |
| Next.js version | 16.3.4 (from container `package.json`) |
| React version | 19.2.8 |
| Tailwind CSS | v4.3.3 (Tailwind v4 — CSS-in-JS via `@tailwindcss/postcss`) |
| Node.js in container | 22.x (Alpine) |
| Source root | `c:\Users\kindi\OneDrive\Documents\CloudOps\LifeFlow` |
| `.next` build dir | Inside container at `/app/.next` — no local `.next` directory |

The container was started directly with `docker run` (no Docker Compose labels present). It was **not** started with `docker compose up`, which means the environment variables that compose reads from `.env.local` were never passed.

---

## Root Cause 1 — Missing Required Environment Variables

### Finding

The container is running without `MONGODB_URI` and `SESSION_SECRET`. The only environment variables set are:

```
NEXT_PUBLIC_APP_URL=http://localhost:3000
NODE_ENV=production
PORT=3000
HOSTNAME=0.0.0.0
NEXT_TELEMETRY_DISABLED=1
```

### Where the error originates

`lib/env.ts` exports `getServerEnv()`, which validates that `MONGODB_URI` and `SESSION_SECRET` are present and non-empty. It is designed to throw at request time (not build time). `lib/session.ts` calls `getServerEnv()` inside `getSession()` to retrieve the iron-session password. `getSession()` is called on every server-rendered page.

When any user visits any page (including `/`), the render path is:

```
page.tsx → getSession() → getServerEnv() → throws Error:
  "[LifeFlow] Missing required environment variables:
    - MONGODB_URI
    - SESSION_SECRET"
```

This exception propagates past the page's error boundary all the way to Next.js's global error boundary (`app/global-error.tsx` / `_global-error`), which renders the "Unexpected error" screen.

**Evidence:** Container logs repeat this error on every request:

```
Error: [LifeFlow] Missing required environment variables:
  - MONGODB_URI
  - SESSION_SECRET
```

The HTML response has `id="__next_error__"` on the `<html>` tag, confirming the global error boundary fired.

### Secondary issue triggered by this error

`NEXT_PUBLIC_APP_URL=http://localhost:3000` combined with `NODE_ENV=production` would cause `getAppUrl()` in `lib/env.ts` to throw separately (it explicitly rejects localhost URLs in production mode). However, `getServerEnv()` throws first, so `getAppUrl()` is never reached.

---

## Root Cause 2 — Missing CSS / Unstyled Navigation

### Finding

The `.next/static` directory inside the container contains **275 JS files and zero CSS files**. There is no `<link rel="stylesheet">` tag in the HTML response.

### Why there are no CSS files

This app uses **Tailwind CSS v4** with the `@tailwindcss/postcss` plugin. In Tailwind v4 with Next.js webpack mode, CSS from `globals.css` is **not extracted into a separate `.css` file**. Instead, it is bundled directly into the page-level JavaScript chunks via CSS-in-JS style injection. Each page chunk (e.g. `page-fb59cca1bd1e64b0.js`) contains the CSS for that page, including the Tailwind utilities used on it.

The CSS injection works like this:
1. When a page chunk loads in the browser, it programmatically creates a `<style>` element and inserts the CSS rules.
2. The `globals.css` file (which starts with `@import "tailwindcss"` and defines all CSS custom properties for the glass design system) is bundled into chunks used by the app pages.

**This is expected and correct behavior** — there is no missing `.css` file. The build is not broken.

### Why the CSS does not appear

The CSS never loads because the **global error boundary fires before any page chunk is executed**. The global error page (`_global-error`) is a minimal React component that renders without loading the page-level chunks (which carry the CSS). The error screen loads only the bare framework JS chunks, none of which contain the application CSS.

**Chain of causation:**

```
Missing MONGODB_URI + SESSION_SECRET
  → getServerEnv() throws at first request
  → Global error boundary fires (_global-error)
  → Page chunks (containing CSS) never load
  → No CSS → unstyled HTML links, no layout, no icons
```

The CSS problem is entirely a symptom of Root Cause 1. Fixing the environment variables will resolve both issues simultaneously.

---

## Root Cause 3 — MongoDB Disconnected

**Evidence from `/api/health`:**

```json
{"status":"error","database":"disconnected","timestamp":"...","version":"0.1.0"}
```

This is downstream of Root Cause 1 — with no `MONGODB_URI`, `connectDB()` cannot connect. Even after supplying `MONGODB_URI`, connectivity must be verified (Atlas network access rules, correct database name).

---

## What Does NOT Need Changing

- **The build is correct.** Zero CSS files in `.next/static` is expected for Tailwind v4 + webpack — CSS is in the JS page chunks.
- **`lib/env.ts` logic is correct.** `getServerEnv()` is called inside request handlers, not at module level.
- **The Dockerfile is correct.** It does not bake secrets in — they must be supplied at runtime.
- **`next.config.ts`, `postcss.config.mjs`, `app/globals.css`, `app/layout.tsx`** — all correct, no changes needed.
- **No code changes are required** to fix this. The fix is entirely operational (environment variables).

---

## Proposed Fix

**Stop the current container and restart it with the required environment variables.**

The container was started with `docker run` and no `-e` flags for the secrets. The correct way to run it locally is via `docker compose` (which reads `.env.local`) or via `docker run` with explicit `-e` flags.

### Option A — Docker Compose (recommended, matches how the app is designed to run)

```powershell
cd C:\Users\kindi\OneDrive\Documents\CloudOps\LifeFlow

# 1. Create .env.local from the example (if not already done)
copy .env.example .env.local
# 2. Fill in MONGODB_URI and SESSION_SECRET in .env.local

# 3. Stop the broken container
docker stop lifeflow-phase3
docker rm lifeflow-phase3

# 4. Start via docker compose (reads .env.local automatically)
docker compose up -d app
```

### Option B — docker run with explicit env vars

```powershell
docker stop lifeflow-phase3
docker rm lifeflow-phase3

docker run -d `
  --name lifeflow-phase3 `
  -p 3000:3000 `
  -e MONGODB_URI="<your-atlas-uri>" `
  -e SESSION_SECRET="<32+ char secret>" `
  -e MONGODB_DB_NAME="test" `
  -e NODE_ENV=production `
  lifeflow:phase3
```

**Values needed at minimum:**
- `MONGODB_URI` — MongoDB Atlas connection string
- `SESSION_SECRET` — a random string ≥ 32 characters

**Note on `NEXT_PUBLIC_APP_URL`:** The `getAppUrl()` function (used in email link generation) throws in production when this is set to a localhost URL. For local testing, this is acceptable as long as email sending is not tested. If you want to suppress that potential error in email-sending code paths, set `NEXT_PUBLIC_APP_URL` to the actual host IP or use a non-email-sending configuration (`EMAIL_PROVIDER=none`).

---

## Validation Checklist (after fix)

Run these after restarting the container with correct env vars:

| Check | Command / URL | Expected result |
|---|---|---|
| Health endpoint | `curl http://localhost:3000/api/health` | `{"status":"ok","database":"connected",...}` |
| Homepage loads | `curl -s http://localhost:3000/ \| grep '__next_error__'` | No output (no global error) |
| CSS present in HTML | Browser DevTools → Network → filter `.css` or check `<style>` tags | Style injection present OR `<link>` to stylesheet |
| Dashboard renders | `http://localhost:3000/app/dashboard` | Styled glass-panel layout, icons visible |
| Sidebar styled | `http://localhost:3000/app/dashboard` | Sidebar with glass surface, not plain `<a>` links |
| No error in logs | `docker logs lifeflow-phase3 --tail 20` | No "Missing required environment variables" lines |

### Build validation (optional — only if source changes are made)

```powershell
cd C:\Users\kindi\OneDrive\Documents\CloudOps\LifeFlow
npm run lint
npm run typecheck
npm run test
```

---

## Summary

| Issue | Root Cause | Fix |
|---|---|---|
| "Unexpected error" screen | Container missing `MONGODB_URI` + `SESSION_SECRET` → `getServerEnv()` throws → global error boundary | Restart container with the required env vars |
| Unstyled navigation / missing CSS | CSS is in page-level JS chunks (Tailwind v4 CSS-in-JS); global error fires before those chunks load | Same fix — resolved automatically when error goes away |
| Database disconnected | No `MONGODB_URI` → `connectDB()` cannot connect | Same fix |

**No code changes are needed.** This is a pure configuration/deployment issue.
