# Settings Page — Web UI API

Give the app its own configuration screen, served by the device's web server. Put static files in
`app/html/`, name the top page in `manifest.json`, and the device serves it at
`http(s)://<device-ip>/local/<appName>/<settingPage>` (e.g. `/local/<appName>/index.html`) and links
it from the app's entry in the Apps list. Reach for it when users should change settings in a
browser instead of through the generic parameter list.

**API specification:** https://developer.axis.com/acap/reference/manifest-schemas/manifest-v2/schema-field-descriptions-v2.3.0/
(`acapPackageConf.configuration.settingPage`, `httpConfig`)

> ⚠️ **The device serves static files only — no server-side rendering.** Nothing runs Node on the device,
> so the UI must be a fully client-rendered static site. With Next.js that means
> `output: 'export'`, and every server feature (SSR, API routes, Server Actions, middleware, image
> optimisation) is off the table. Settings are read and written from the browser through VAPIX
> `param.cgi`; anything more needs a backend in the C app behind `reverseProxy` (see
> [Related](#related)).

## Build Requirements

### Makefile

Nothing required in `app/Makefile` — the page adds no `PKGS`. The UI is built by a separate
Node stage in the `Dockerfile` (see [Building the UI in Docker](#building-the-ui-in-docker)).

### Source files

Nothing required in the C sources. The UI lives in its own Next.js project at `web/`, next to
`app/` rather than inside it, so its sources and `node_modules` never end up in the `.eap`:

```
project-root/
├── Dockerfile             <- gains a `web` stage that runs `next build`
├── web/                   <- Next.js project (React, client components only)
│   ├── package.json
│   ├── next.config.mjs
│   └── app/page.tsx
└── app/
    ├── manifest.json      <- settingPage
    └── html/              <- the exported site (`web/out/`); packaged by acap-build
        └── index.html
```

### manifest.json

```json
"acapPackageConf": {
  "configuration": {
    "settingPage": "index.html"
  }
}
```

`settingPage` is a path **relative to `html/`** — write `index.html`, not `html/index.html`.
`configuration` is the same object that holds `paramConfig`: merge into it if it already exists
(the page usually edits those parameters, so it typically does). No `resources` entry is needed.

## Core objects

| Piece | What it owns |
|---|---|
| `app/html/` | The static files the device serves under `/local/<appName>/`. `acap-build` packages an `html` folder automatically — no `-a` needed |
| `settingPage` | Which file in `html/` is the top page, and the link the Apps list shows for the app |
| `web/` (Next.js, `output: 'export'`) | The React sources; `next build` writes the static site to `web/out/`, which becomes `app/html/` |
| `basePath` in `next.config.mjs` | Prefixes every asset URL with `/local/<appName>`, so the page finds its own JS and CSS |
| VAPIX `param.cgi` | The browser's read/write path to the app's `paramConfig` parameters, same origin, same login |

## Next.js configuration

```js
// web/next.config.mjs
import { readFileSync } from 'node:fs';

// Read appName from the manifest, so the URL prefix can never drift from the installed app.
const { appName } = JSON.parse(
  readFileSync(new URL('../app/manifest.json', import.meta.url), 'utf8'),
).acapPackageConf.setup;

/** @type {import('next').NextConfig} */
export default {
  output: 'export',               // static HTML/JS/CSS only — the device cannot run Node
  basePath: `/local/${appName}`,  // the page is served under /local/<appName>/
  trailingSlash: true,            // extra routes export as <route>/index.html, which the device can serve
  images: { unoptimized: true },  // next/image optimisation needs a server
  env: { NEXT_PUBLIC_APP_NAME: appName },  // for param.cgi's root.<appName> group
};
```

Every component that uses state, effects or `fetch` must start with `'use client'`. Keep the UI to
a single page (`app/page.tsx`) and switch sections with client state where you can: every route is
one more file whose URL has to resolve under `basePath`.

## Reading and writing parameters

The page talks to the device's own VAPIX API at an absolute path (`/axis-cgi/...`, *not* under
`basePath`). The browser already holds the user's login for the device, so the same-origin
`fetch` is authenticated without handling credentials. Parameters declared in `paramConfig` live in
the group `root.<appName>`:

```tsx
'use client';
// web/app/page.tsx
import { useEffect, useState } from 'react';

const APP = process.env.NEXT_PUBLIC_APP_NAME!;   // set from the manifest in next.config.mjs
const PARAM_CGI = '/axis-cgi/param.cgi';

async function loadParams(): Promise<Record<string, string>> {
  const res = await fetch(`${PARAM_CGI}?action=list&group=root.${APP}`);
  if (!res.ok) throw new Error(`param.cgi list: ${res.status}`);
  // Body is one "root.<app>.<Name>=<value>" per line.
  const out: Record<string, string> = {};
  for (const line of (await res.text()).split('\n')) {
    const i = line.indexOf('=');
    if (i > 0) out[line.slice(0, i).replace(`root.${APP}.`, '')] = line.slice(i + 1);
  }
  return out;
}

async function saveParam(name: string, value: string): Promise<void> {
  const q = new URLSearchParams({ action: 'update', [`root.${APP}.${name}`]: value });
  const res = await fetch(`${PARAM_CGI}?${q}`);
  const body = await res.text();
  if (!res.ok || !body.startsWith('OK')) throw new Error(`param.cgi update: ${body}`);
}

export default function Settings() {
  const [params, setParams] = useState<Record<string, string> | null>(null);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => { loadParams().then(setParams, (e) => setError(String(e))); }, []);
  // ...render a form from `params`, call saveParam on submit
}
```

The C app sees the change through an AXParameter callback
([parameter.md](parameter.md#change-callbacks)), so the page needs no backend of its own for
settings.

## Building the UI in Docker

Build the UI inside the same `make build`, so nobody needs Node on the host and `app/html/` can
never be stale. Add a `web` stage before `builder` and copy its output into the app directory
before `acap-build` runs:

```dockerfile
ARG ARCH=aarch64
ARG VERSION=12.11.0
ARG REPO=axisecp

# The UI is plain JS: this stage runs natively on the host, not under the SDK's emulation.
FROM node:22-slim AS web
WORKDIR /opt/web
COPY web/package.json web/package-lock.json ./
RUN npm ci
COPY web ./
# next.config.mjs reads appName from ../app/manifest.json
COPY app/manifest.json /opt/app/manifest.json
# package.json: "build": "next build" → writes /opt/web/out
RUN npm run build

FROM ${REPO}/acap-native-sdk:${VERSION}-${ARCH} AS builder
COPY app /opt/app/
COPY --from=web /opt/web/out /opt/app/html/
WORKDIR /opt/app
RUN . /opt/axis/acapsdk/environment-setup* && acap-build ./

FROM scratch AS export
COPY --from=builder /opt/app/* /
```

Add `web/node_modules/`, `web/.next/`, `web/out/` and `app/html/` to `.gitignore`: all four are
build output. Put the same four in a `.dockerignore` at the project root. Otherwise `COPY web ./`
copies a host `node_modules` over the one `npm ci` just installed, and a stale `app/html/` rides
into the `builder` stage.

## Verifying

1. Confirm the page is in the package before installing: `tar tzf build/*.eap | grep html/` should
   list `html/index.html` and the `html/_next/` assets.
2. After `deploy.sh`, ask the user to open `http://<device-ip>/local/<appName>/index.html` (or the
   app's link in the Apps list) and answer yes/no questions: "Does the page show the current value
   of `<Param>`?", then "After saving a new value, does `view_log.sh <appName>` show the change
   callback?" The device credentials are in `.env`, so don't fetch the page yourself.

## Notes & gotchas

- **A blank page with 404s for `/_next/...`** means `basePath` is missing or doesn't match
  `appName`: the HTML loaded, but it asks for its JS at the server root. Check the URLs in the
  browser's network tab against `/local/<appName>/_next/...`.
- **`next build` fails with "… is not supported with output: export"** (API routes, `headers()`,
  `cookies()`, Server Actions, dynamic routes without `generateStaticParams`). These need a server
  that the device doesn't have. Move the logic into the client or into the C app behind
  `reverseProxy`.
- **`Image Optimization using the default loader is not compatible with export`** →
  `images: { unoptimized: true }`.
- **Calling `/axis-cgi/param.cgi` with `basePath` prepended** gives a 404. VAPIX lives at the
  server root; only the page's own assets live under `/local/<appName>/`.
- **`param.cgi?action=update` answers HTTP 200 with an `# Error:` body** when the name is wrong or
  the user lacks rights. Check that the body starts with `OK`, not only the status.
- **Access defaults to admin.** Only admin users can open the page, which matches what
  `param.cgi?action=update` needs anyway. To open it to operators or viewers, add
  `"httpConfig": [{ "type": "directory", "access": "operator" }]` under `configuration`. That
  widens access to everything in `html/`.
- **`npm run dev` on the host has no device behind it**, so `param.cgi` calls fail there. Develop
  the UI against a stubbed `loadParams` and test the real calls on the device.
- **A changed page needs a rebuild and a reinstall.** The page ships inside the `.eap`, so editing
  `web/` changes nothing on the device until `make build` + `deploy.sh`. Remember that `deploy.sh`
  resets the app's log.

## Related

- Declaring and observing the parameters the page edits → [parameter.md](parameter.md)
- A custom backend for the page (FastCGI or an HTTP server in the app, via
  `configuration.reverseProxy` / `httpConfig`) →
  https://developer.axis.com/acap/how-to-guides/web-server-via-reverse-proxy/
- Dockerfile stages and packaging → [setup.md](setup.md)
