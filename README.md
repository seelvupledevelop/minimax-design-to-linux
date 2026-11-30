# minimax-design-to-linux

Repackages the official **MiniMax Design** macOS DMG (MiniMax CDN, Hilo desktop
app) into installable **Linux `.deb`** and portable **`.AppImage`** packages —
the same scheme as [open-design-to-linux](https://github.com/seelvupledevelop/open-design-to-linux)
and [Factory Desktop Linux](https://github.com/seelvupledevelop/factory-desktop-linux).

## How it works

1. **Fetch** the official `MiniMax Design-<version>-x64.dmg` from the MiniMax
   CDN (the same host as the app's own `updateBaseUrl`) and extract it with
   official 7-Zip ≥ 26 (APFS-aware). The 7zz "dangerous link path" skips are
   relaunched as symlinks, like the Open Design port.
2. **Migrate the app dir**: `Resources/app.asar` is unpacked to `app/` (the
   Linux build ships unpacked, `asar: false`, like Open Design) and the
   `process.resourcesPath` sidecar dirs are staged into `resources-extra/`
   (`opencode`, `gateway`, `ffmpeg`, `agent-profiles`, `bundled-plugins`,
   `project-templates`, `mcp-tools`, …).
3. **Swap the Mach-O binaries** for Linux ones:
   - **Gateway natives** (better-sqlite3, sharp, @napi-rs/canvas,
     @node-rs/xxhash) → official linux-x64 npm builds.
   - **Main-app native** (node-screenshots) → rebuilt against the bundled
     Electron ABI (`electron-rebuild`).
   - **Sidecars** → `opencode` (opencode.ai linux-x64), `rg` (ripgrep
     linux musl), `ffmpeg`/`ffprobe` (static linux build) — dropped into the
     same relative paths the main process resolves.
4. **Smoke-test** every native module + sidecar before packaging.
5. **`electron-builder`** produces the `.deb` and `.AppImage`; checksums are
   generated and a release like `linux-v4.0.18` is published here.

Releases are built by GitHub Actions (`.github/workflows/auto-build-upstream.yml`).
**Releases other than the tested one listed below are build-verified**
(checksums + smoke test pass) but manually untested.

## Tested releases (Linux Mint)

| Release | Status |
|---|---|
| **linux-v4.0.18** | ✅ Built locally from the official 4.0.18 DMG (Electron 45.2.1). Verified: app boots, `[boot] app started` + `Gateway is healthy at http://127.0.0.1:8001`, no VeloPack `not properly installed` error, native modules + sidecars verified |
| any other release | ⚠️ Auto-built by GitHub Actions — **not tested**, see above |

Keep this table current: whenever a new release has been tested on Linux, list it here.

## Install

**Debian / Ubuntu / Linux Mint**
```bash
sudo apt install ./minimax-design_<version>_amd64.deb
```

**AppImage (any distro)** — note AppImages need libfuse2 on many distros:
```bash
chmod +x MiniMax-Design-<version>-x86_64.AppImage
./MiniMax-Design-<version>-x86_64.AppImage
```

Same version, two artifacts: the .deb integrates with your system (app menu,
`/opt`), the AppImage is portable. Do not run both side by side expecting
shared state — Electron user data (`~/.config/MiniMax Design`) is shared by default.

### Where it is installed (deb)

| What | Where |
|---|---|
| App binary | `/opt/MiniMax Design/minimax-design` |
| Application files (resources, gateway, opencode runtime, ffmpeg) | `/opt/MiniMax Design/` |
| Menu entry / .desktop file | `/usr/share/applications/minimax-design.desktop` |
| App data (settings, projects, databases) | `~/.config/MiniMax Design` |
| Package name (for `apt remove`/`apt purge`) | `minimax-design` |

The AppImage installs nothing; it runs from wherever you place the file and
uses the same `~/.config/MiniMax Design` data directory.

## Linux-specific fixes applied by this port

Two upstream behaviours break a naive DMG→deb repack. Both are patched by the
build scripts (and checked by `scripts/smoke-test.sh`, so they cannot regress):

1. **VeloPack updater is disabled on Linux.** The app runs VeloPack at startup;
   VeloPack's Linux locator only supports AppImage installs (it requires the exe
   under `usr/bin/` plus `$APPIMAGE`), so a deb at `/opt` always fails with
   `This application is not properly installed: Could not locate '/usr/bin/'`.
   The port patches `isVelopackUpdaterRuntime` to return `false` on `linux`, so
   the app uses its inert updater transport — the same "no self-update on Linux"
   posture as open-design-to-linux. Updates come from this repo's releases.
2. **The gateway's runtime modules must not be pruned.**
   `resources/gateway/package.json` declares *no* dependencies, so any
   `npm install` inside that directory prunes `ws`, `undici`, `semver` and
   `detect-libc` — and the gateway (an ESM NestJS sidecar) then dies at boot with
   `ERR_MODULE_NOT_FOUND: Cannot find package 'ws'`, taking the whole app down.
   The port therefore installs the native packages (`better-sqlite3`, `sharp`,
   `@napi-rs/canvas`, `@node-rs/xxhash`) in a scratch directory and copies only
   those package dirs in, leaving the runtime modules untouched.

## Sign-in on Linux (browser deeplink)

Signing in happens in the browser, and the browser hand-off is the part that
breaks on a repackaged build. The flow is:

1. The app's **Log in** button opens `design.minimax.io/login?device_id=…&login_attempt_id=…`
   in the system browser (on Linux the in-app login window is Windows/macOS-dev only).
2. After signing in — or immediately, if that browser is already signed in to
   `design.minimax.io` — the page navigates to
   `minimax-hub://auth-callback?accessToken=…&login_attempt_id=…`.
3. The OS launches the app with that URL; the running instance receives it
   (`second-instance deeplink` / `Received:` in `logs/deeplink-*.log`), validates
   the token (`[IPC:auth] validateToken result=valid hasUser=true`) and pushes it
   to the gateway (`POST /api/auth/token`).

Step 3 needs a desktop entry that claims `x-scheme-handler/minimax-hub`. The
**.deb** ships one; **AppImage and unpacked builds do not**, and without it the
app logs `setAsDefaultProtocolClient returned false … Login via browser deeplink
will NOT work` while Chrome shows *No Apps available*. Install it with:

```bash
bash scripts/install-deep-link.sh   # writes ~/.local/share/applications/minimax-design.desktop
```

The entry lives in `~/.local/share/applications` and is set through
`~/.local/share/applications/mimeapps.list`, so it survives app restarts and
reboots; re-run the script only if the app directory moves. Verify with
`gio mime x-scheme-handler/minimax-hub`, which is what browsers consult.

Two log lines that look alarming but are normal on a working login:

- `No handler for action: auth-callback` — the callback is not routed through the
  main-process action registry; it is delivered to the renderer over IPC, which is
  where the token is consumed. It appears on a *successful* login too.
- `Executable path contains spaces` — a Windows-only warning.

The login attempt has to be started by the app: a callback whose
`login_attempt_id` no longer matches the app's live attempt is treated as stale,
so reusing an older login tab does not complete sign-in — click **Log in** again
for a fresh attempt.

Tokens are persisted encrypted (`v2enc:` = AES-256-GCM) in
`~/.config/MiniMax Hub Global/hub-config-global.json` together with `user`
(`userID`, `userName`, `avatar`), and are re-read on the next launch
(`[config] userToken resolved: present (N chars)`), so a restart does not ask for
sign-in again.

## MCP integration (nothing to patch — the app ships it)

The app already bundles an MCP server. Any MCP client — Freebuff, Claude
Desktop, Cline, Codex — can drive the running app through it. This port adds
no code for that; `scripts/minimax-design-mcp.sh` only locates the bundled
server and points it at the app's gateway.

```bash
scripts/minimax-design-mcp.sh --where   # show resolved app, server, gateway
scripts/minimax-design-mcp.sh           # stdio MCP server (for a client)
```

Client config (the app must be running):

```json
{ "mcpServers": { "minimax-design": {
  "command": "/absolute/path/to/minimax-design-to-linux/scripts/minimax-design-mcp.sh"
} } }
```

Or point at the server directly, skipping this repo:

```json
{ "mcpServers": { "minimax-design": {
  "command": "node",
  "args": ["/opt/MiniMax Design/resources/mcp-tools/dist/main.js"],
  "env": { "GATEWAY_URL": "http://127.0.0.1:8001" }
} } }
```

Requirements: **Node.js >= 20** on `PATH` (the app bundles its own runtime for
itself, but this server process uses system Node), and the app running so the
gateway answers on `127.0.0.1:8001`.

### Verified tool surface

Checked end-to-end against the 4.0.18 build — `npm run mcp:smoke` repeats it:

| Check | Result |
|---|---|
| `initialize` handshake | `hub 1.0.0`, protocol `2024-11-05`, `tools` capability |
| `tools/list` | **57 tools** (`canvas_*`, `plan_*`, `generate_*`, `ffmpeg`, `merge_videos`, `asset_center_*`, `browser`, `web_media`, …) |
| Read tools | `list_capabilities` → 4 modalities; `asset_center_search`, `memory` (list) work |
| Write round-trip | `plan_write` created `.hilo/plan/<id>.json` in a project root and `plan_get_stage_status` read it back at revision 1 |

### Registering it in Freebuff (on-disk, no GUI needed)

Freebuff's own agent loads MCP servers from `mcp.json` in these directories,
merged in this order (later wins):

```
{cwd}/.agents/mcp.json
{cwd}/../.agents/mcp.json
~/.agents/mcp.json        <- user-wide, applies to every project
```

So the machine-wide registration is `~/.agents/mcp.json`:

```json
{
  "mcpServers": {
    "minimax-design": {
      "type": "stdio",
      "command": "/absolute/path/to/minimax-design-to-linux/scripts/minimax-design-mcp.sh",
      "args": []
    }
  }
}
```

The change is additive: merge that one entry into `mcpServers` and leave the
other servers alone. `$VAR` references in `env` are expanded from the
environment.

**Verified through Freebuff itself**, not just a hand-written probe: the
Freebuff CLI (`~/.config/manicode/freebuff`, run with `--trust-agents`) loaded
this entry, spawned the launcher, connected over MCP, and a live
`list_capabilities` tool call returned real data — `region: domestic`, 4
modalities (image, video, audio.tts, audio.music).

#### Driving the Freebuff CLI itself (0.2.38)

`freebuff --help` lists the entire 0.2.38 surface: `-v/--version`,
`--continue [conversation-id]`, `--cwd <directory>`, `--trust-agents`,
`-h/--help`, and the only positional `command`s `login` / `doctor`. There is
**no** `--print`, `--exec` or other headless flag, and a positional prompt is
rejected.

Piping stdin does not substitute for one. With a non-TTY stdin the CLI skips
untrusted config entirely — "Not loading agents or mcp.json from …: it has not
been trusted and this is not an interactive terminal" — so no tools load and no
reply is produced. (`/mcp` is not a command in this build either; it answers
`Command not found: "/mcp"`. Discovery is proven by an actual tool call, not by
a listing screen.) The engine is therefore driven the way a human drives it:

```bash
~/.config/manicode/freebuff --trust-agents --cwd "$PWD"
# at the prompt, type:
#   call the minimax-design list_capabilities tool with modality image
```

Observed there: `Minimax-Design → List Capabilities` followed by the gateway's
live JSON (`"ok":true,"region":"domestic"`, the model ids and vendor
entries). In that TUI `/model` switches model, `?` shows help, `←` recalls
history, `Ctrl+C` exits.

Prerequisites actually required, all observed: the MiniMax Design app running
with its gateway healthy on `http://127.0.0.1:8001` (`/api/health/live` →
`{"status":"ok"}`), a `--cwd` that exists (the engine's working directory for
the agent), and a signed-in session for the app-side tools. The launcher itself
resolves the app from its own repo path, so it works when invoked from any
directory — the probes below were run from `/tmp`. `list_capabilities` is free
and read-only: no credits were spent proving any of this.

#### The launcher from a plain shell

No Freebuff and no TUI involved: a raw JSON-RPC exchange over the launcher's
stdio proves the handshake and the tool list.

```bash
LAUNCHER="/absolute/path/to/minimax-design-to-linux/scripts/minimax-design-mcp.sh"
printf '%s\n%s\n%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"shell-probe","version":"1.0"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
  | timeout 40 "$LAUNCHER"
```

Expect `"serverInfo":{"name":"hub","version":"1.0.0"}`, protocol
`2024-11-05`, and a `tools` array of **57** entries including
`list_capabilities`. Swap the third line for a call to get data back:

```bash
printf '%s\n%s\n%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"shell-probe","version":"1.0"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_capabilities","arguments":{"modality":"image"}}}' \
  | timeout 40 "$LAUNCHER"
```

That returns the same live manifest the TUI and Desktop get (about 30 KB of
JSON for `modality: image`). Two stderr lines are expected noise, not failure:
`GET /api/internal/document/cache-context HTTP 503 … Document cache requires a
workspace-bound Gateway`, then `[hub] connected via stdio`. The launcher needs
the app's gateway, so with MiniMax Design closed the MCP handshake never
completes.

### External agent over HTTP (the app's own bridge)

The section above wraps the app's *internal* MCP server over stdio. The app also
ships a second, separate server for outside agents: **Use via External Agent**
in Settings. Turn on **Enable Local Connection** and it listens on loopback at
`http://127.0.0.1:18810/mcp` as a streamable-HTTP MCP endpoint (no auth; the
socket is bound to `127.0.0.1` and served by
`resources/mcp-tools-v3/dist/external-main.js`).

That toggle is persisted in
`~/.config/MiniMax Hub Global/hub-config-global.json`:

```json
"externalAgent": { "enabled": true, "port": 18810, "allowedProjectPaths": [] }
```

`allowedProjectPaths: []` is the **All Projects** scope; list paths there to
restrict the agent. Model scope has no allowlist — all models are visible.

The app tells you to register it as an HTTP server named `minimax-design`:

```json
"minimax-design": { "type": "http", "url": "http://127.0.0.1:18810/mcp" }
```

Freebuff accepts `type` values `stdio`, `http` and `sse`; `http` entries take
`url` plus optional `params` (query string) and `headers`. This is a different
server from the stdio launcher, so **if you keep both, give them different
names** — here the launcher entry is `minimax-design-stdio` and the HTTP one is
`minimax-design`.

Its surface is smaller and project-oriented: **28 tools** — `list_projects`,
`open_project` / `create_project`, `capability_list` / `capability_get`,
`execute` + `task_wait`, `deliver`, `composition_search` / `composition_get`,
`resource_edit`, `document_write`, `voice_search`, … Start with
`list_projects`, then `open_project`, then discover models and call `execute`.

Probe it from any shell:

```bash
scripts/mcp-http-probe.sh                 # list_projects against :18810
scripts/mcp-http-probe.sh http://127.0.0.1:18810/mcp capability_list
```

Observed on this machine (app running, local connection on, no projects yet):

```
session = 090dbe5a-ba2b-4dd6-aacb-8014791b84ea
server  = {'name': 'minimax-design', 'version': '1.0.0'}
tools   = 28
has tool = True
isError = False
{ "projects": [] }
```

`capability_list` needs a project open: on a fresh app it answers *"No project
is open in this session. Call list_projects, then open_project with one of its
projectIds, then retry."* — so `list_projects` is the connection test (it is the
one the app's own setup text asks for), and the model list follows after
`open_project`.

The same call through the Freebuff engine (`--trust-agents`, with the HTTP entry
in `~/.agents/mcp.json`) answered `Minimax-Design → List Projects` with
`{"projects":[]}`. The bridge starts and stops with the app: it came back on
`:18810` by itself after a restart because `externalAgent.enabled` is persisted. Raw protocol notes: `initialize` returns the session id in
the `mcp-session-id` response header and every later request must send it back;
responses are `text/event-stream`, so read the `data:` lines. Freebuff Desktop
loads `~/.agents/mcp.json` at startup and wants each new entry switched on, so a
new HTTP entry becomes callable there after a restart and **Turn on** — the CLI
with `--trust-agents` needs neither.

### Freebuff Desktop: same file, plus a per-server switch

Desktop reads the same `~/.agents/mcp.json`. Its **Integrations** page lists
those servers under "this computer", each row showing the name, `N tools` once
it has connected, and the command line — e.g. the `~/.agents`-only entries
(`filmcraft`, `anicraft`, `lightcraft`, `davinci-resolve`, `photocraft`,
`inkscape_mcp`) appear there even though they are in no other file. Two caveats
observed on this machine:

- **The list is loaded when the app starts.** A server added to `~/.agents`
  while Desktop is running does not appear until Desktop is restarted.
- **Each server needs its switch turned on.** Rows show `Turn on` until enabled;
  enabling is what makes Desktop record the approval.

Approvals live in `~/.freebuff/mcp.json`, one record per server:

```json
"<sha256 of the launch config>": {
  "configKey": "<server name, e.g. opendesign>",
  "enabled": true,
  "launchHash": "sha256:…",
  "manifestHash": "sha256:…",
  "generation": 3,
  "allowedTools": ["…"],
  "approvedManifest": [{ "name": "…", "description": "…", "inputSchema": {…} }],
  "credentialBindings": {}
}
```

Those hashes gate execution (a record with null hashes is not callable), and the
app writes them only after its own consent flow. **Do not hand-write this file**
— it is not the registration source, only the approval result.

#### What the Desktop UI actually asks for

*Integrations* (the grid icon in the left rail) → **Custom MCP** (top right)
opens a dialog with two tabs, **Remote URL** and **This computer**. The stdio
tab asks for exactly three things:

| Field | What goes in it |
| --- | --- |
| **Name** | `minimax-design` — this becomes the record's `configKey` |
| command line (unlabelled box, placeholder `npx -y @modelcontextprotocol/server-filesystem ~/Documents`) | one line: the command **plus its arguments**, quoted if the path has spaces |
| **Environment variables (optional)** | leave empty for this server |

So the command line is a single field, not separate command/args boxes — unlike
`~/.agents/mcp.json`, which splits them:

```
"/absolute/path/to/minimax-design-to-linux/scripts/minimax-design-mcp.sh"
```

Keep the double quotes: the checkout path contains spaces. Footer buttons are
**Cancel** and **Add** (the Remote URL tab instead asks for **URL** and **Bearer
token** and validates with **Review tools**). The dialog states: "Runs on this
computer. Every chat on your account can use its tools while Freebuff is open
here."

If the server is already in `~/.agents/mcp.json` this dialog refuses:

> A connector named "minimax-design" already exists.

That is not an error to work around — the existing entry is the registration.
Close the dialog and use the **Turn on** switch on its row instead.

#### The one step that is user-only

Registering the entry is copy-paste; the app's own consent is what makes it
callable. If the entry is in `~/.agents/mcp.json` (as above), enable it:

1. Quit and reopen Freebuff Desktop (its server list is cached at startup, so a
   new `~/.agents` entry does not appear until then).
2. **Integrations** → the `minimax-design` row under "this computer" — it shows
   `OFF` and the launcher's command line.
3. Click **Turn on**. Desktop spawns the launcher, enumerates its tools and
   writes the approval record, after which the row reads
   `This computer · 57 tools · <command line>` with a green **On**.

That switch is the app's approval boundary: it is what mints `launchHash`,
`manifestHash` and `allowedTools`, so it cannot be replaced by editing files,
and no route outside the renderer performs it (the orchestrator's `local-mcp`
route is grant-guarded, and the CDP bridge's token is deleted from the
environment on startup).

**Verified on this machine:** `~/.freebuff/mcp.json` gained a
`minimax-design` record written by the app — `configKey: minimax-design`,
`enabled: true`, `launchHash`/`manifestHash` minted by the app, 57 tools in
`allowedTools` — with the `opendesign` record byte-identical to the pre-change
backup and the diff adding exactly one key. Desktop then listed the server as
on with its tools enumerated, and a cold restart re-read it from disk.

### Reproducing the checks from a clean checkout

```bash
git clone https://github.com/seelvupledevelop/minimax-design-to-linux.git /tmp/fresh
cd /tmp/fresh
MINIMAX_DESIGN_HOME=/path/to/app npm run mcp:smoke   # app already running
```

The smoke script is the same probe as above plus a live read and the
`plan_write` round-trip; it exits non-zero on the first failed assertion.

`MINIMAX_DESIGN_HOME` must point at the built app (the `.deb` install dir or an
unpacked build); the app payload is a build artifact and is not in git. With a
cold-started app this passes `initialize`, `tools/list` (57), a live read call
and the `plan_write` round-trip.

What needs more than a running app:

- **`canvas_*` and some project tools** need a **project open in the app** — the
  app-level gateway answers `403 CANVAS_V3_WORKSPACE_REQUIRED` otherwise. Open
  a project, then restart the MCP client.
- **Point `projectRoot` explicitly** for `plan_*` / `memory` tools. Inside the
  app's own session the runtime injects it; from an external client it is not
  set, so pass the absolute project path.
- **Model and capability queries** (`get_model_concurrency`,
  `capability_search`) need a MiniMax sign-in / agent session; they return
  `401 authentication_error` and `CAPABILITY_SESSION_REQUIRED` on a fresh app.

## Caveats (vs upstream mac/win builds)

- **Auto-update is macOS/Windows-only.** MiniMax ships an in-app updater
  (Velopack, `updateBaseUrl` on the MiniMax CDN). The Linux build does not
  self-update — watch this repo's releases and reinstall the new .deb. The web
  fallback (`design.minimax.io`) still works, since the app falls back to a
  manual-download prompt.
- **Deep links** (`minimax-hub://`) work on the .deb out of the box (the
  desktop entry registers the scheme handler). The AppImage and unpacked
  builds register nothing themselves — without the handler the browser
  cannot hand sign-in back to the app (Chrome shows "No Apps available",
  and the app logs `setAsDefaultProtocolClient returned false`). Run
  once: `bash scripts/install-deep-link.sh` (writes
  `~/.local/share/applications/minimax-design.desktop` and sets it as the
  default `x-scheme-handler/minimax-hub` handler), then restart the app.
- **Sidecar versions drift**: `opencode`, `ripgrep` and `ffmpeg` are fetched
  live from their upstream linux builds at build time (not pinned to the
  DMG's exact Mach-O versions). If the gateway/agent changes its API
  expectations, report agent-runtime errors here with the app log.
- **x86_64 only** (matches the `x64` DMG we port). Apple Silicon and ARM
  Linux are not covered.
- Native modules are re-installed from npm at build time with version pins
  taken from the DMG itself.

## Local build

```bash
npm ci
npm run port -- 4.0.18     # fetch + port the DMG app dir (or DMG_PATH=... to use a local DMG)
npm run natives            # linux-x64 native modules against the bundled Electron ABI
npm run helpers            # opencode + ripgrep + ffmpeg linux sidecars
npm run smoke
npm run package            # -> packages/*.deb, packages/*.AppImage
npm run mcp:smoke          # verify the bundled MCP server (app must be running)
```

Or all-in-one: `bash build.sh 4.0.18`

## Provenance & license

- Source artifact: official `MiniMax Design-<version>-x64.dmg` from the
  MiniMax CDN (`file.cdn.minimax.io/public/minimax-hub/release/overseas`).
- Upstream project: https://www.minimax.io — MiniMax Design is (c) MiniMax;
  this port is unaffiliated with upstream. Report Linux-port issues here.
