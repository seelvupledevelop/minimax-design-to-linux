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

**Freebuff Desktop** uses a different, GUI-owned store: *Integrations → Custom
MCP servers* writes `~/.freebuff/mcp.json`, which holds approval records
(`configKey`, `launchHash`, `manifestHash`, `generation`, `allowedTools`).
Those hashes gate tool execution — a server with null hashes is not callable —
so do not hand-edit that file; add the server through the Integrations UI and
let the app record the approval.

### Reproducing the checks from a clean checkout

```bash
git clone https://github.com/seelvupledevelop/minimax-design-to-linux.git /tmp/fresh
cd /tmp/fresh
MINIMAX_DESIGN_HOME=/path/to/app npm run mcp:smoke   # app already running
```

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
  desktop entry registers the scheme handler). The AppImage registers
  nothing itself — run once:
  `xdg-mime default minimax-design.desktop x-scheme-handler/minimax-hub`.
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
