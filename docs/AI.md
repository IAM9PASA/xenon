# Xenon — specification for AI assistants

Machine-oriented reference. Every fact here matches the code in this repo (current version: the `VERSION` constant in xenon.luau). When code and this file disagree, the code wins; update this file in the same change.

## 1. Identity

- **What:** file sync for Roblox, disk → Roblox Studio (one-way; opt-in Team mode is two-way for scripts), for projects laid out like Rojo / Argon (`default.project.json` + `src/`).
- **Parts:** a CLI + HTTP server on the developer's PC (Luau on Lune) and a Studio plugin (Luau).
- **Language:** Luau only. Runtime for the CLI/server: Lune 0.10.4 (pinned in `rokit.toml`). No other dependencies.
- **Repo:** `IAM9PASA/xenon` (private). Local path: `D:/coding/roblox work/tools/xenon`.

## 2. Invariants (never break these)

| ID | Rule |
| --- | --- |
| I1 | Removal (`tree.remove` in plugin/tree.luau) sets `Parent = nil` (undoable, inside the recording) on an instance whose entry got a live `remove` change, when ALL hold: setting `sync_deletes` on, instance has the entry's class, no children left (deepest path removed first, so a package folder goes after its contents), and for scripts `checksum(Source) == entry.hash` (not edited in Studio, checked at plan and again at apply). Folders are removed only when empty: anything Studio-only inside keeps them. Otherwise conflict / kept. Full sync never removes. Models and any other instance are never removed. No `Destroy` / `ClearAllChildren` anywhere. |
| I12 | Class swaps (`tree.swap`: new instance with the same name, parent, attributes, tags, children; old one `Parent = nil`): a plain `Folder` where disk now has a script becomes that script (an init file appeared, e.g. wally writes `src/*.luau` before `init.luau`). A script where disk now has a container goes back to it only if Studio still has what Xenon wrote (`known_hash`) or it is under `/_Index/` (Wally-owned); otherwise skipped. `tree.write` applies parents before children. |
| I2 | Scripts are created or updated only when the checksum differs (or `Enabled` differs). |
| I3 | The first sync after Connect, any batch with a conflict, and live batches above `auto_apply_limit` (or any batch when `auto_apply` is off) MUST wait for the user's Apply. Exception: setting `auto_accept` (default off, user's choice) applies every sync plan immediately, including the first one; conflicts are still never applied. Pull reviews always wait. |
| I4 | A script edited in Studio since Xenon last synced it, and also changed on disk, is a conflict and MUST NOT be overwritten. This also holds for the resync after a server restart or a lost connection (`full_sync(true)` plans with `live = true`), with Auto on too; only the user's own Connect compares from scratch. |
| I5 | Models (`.rbxm`, `.rbxmx`, `.model.json`, `.txt`) are create-only. Existing ones are never replaced; changes are reported (`models_changed`). |
| I6 | If `placeIds` is non-empty and `game.PlaceId` (non-zero) is not in it, the plugin refuses to sync. |
| I7 | Every apply is one ChangeHistory recording named `Xenon sync` (one Ctrl+Z). |
| I11 | A disk file counts as deleted only after it is missing for `REMOVE_AFTER` (5) rescans in a row (`missing` table in server.luau); back sooner = no remove (update if changed). The plugin re-checks `POST /sources` right before removing: a key the server still has (source, model tree, or `true` for a folder) is kept, so a wally package that comes back is not removed. A whole uninstalled package (its `_Index` folder) is removed under I1. Reason: `wally install` wipes and refills Packages/ over several seconds. |
| I13 | Rescan cost (server rescans every second): one `readDir` + one `metadata` per entry (`list_dir`), init/meta/project files looked up in that listing, json decoded once per change. A wally package (folder right under `_Index`) is reused between rescans while every folder in it keeps its stamp; it is rescanned in full when a folder stamp changes, when it changed within `mapping.SETTLE_MS` (2 s), and on every `mapping.FULL_EVERY`-th (30th) rescan. Measure with `lune run tools/bench.luau` (CI prints it for linux + windows). |
| I8 | The server has no endpoint that requests deletion. File removals are reported as `kind = "remove"` changes; the plugin decides under I1. |
| I10 | Pull (Studio → disk) writes only `.luau` script files and `.meta.json` for disabled new scripts. It MUST NOT delete, rename or move files, MUST NOT overwrite when creating (any `Name.*` or `Name/` taken → refuse), MUST NOT write outside `project.base_dir`, inside a folder with `default.project.json` or `_Index` (Wally), or to entries with `data = true` (.json/.toml). New files only under a folder that exists on disk (`entry.dir` or a root dir), or with `item.folder_parents` (plugin saw every missing parent is a plain `Folder`, not `_Index`): then `make_parents` creates those folders, but MUST refuse a level that is a project root (mapped, not on disk: run wally install), a script file entry, `_Index`, a bad name, or a taken `Name.*`. Every non-dry pull is followed by `rescan()`. |
| I14 | Team mode (`team_mode`, default off) replaces I1–I4, I8 and I10 for that connection; I5, I6, I7 still hold. It MUST: never touch a script whose disk and Studio state both differ from the base (conflict, user picks); check the state it planned against right before every write (`expect` hash on the server, compare-and-swap in `UpdateSourceAsync`); move files to `.xenon/trash`, never delete them; copy a file to the trash before overwriting it when its content was not written by Team mode (`state.wrote`); copy Studio's version there when the user picks the file; wait for Apply when more than `team_ask_deletes` files would go, even with `auto_accept`; never write entries with `locked` (Wally, nested project, .json/.toml). With no base for this place (first connect, other place, place id 0) nothing is deleted on either side: the place wins for scripts that exist on both sides (after Apply), files that are only on disk are conflicts. |
| I9 | Never store secrets (API keys) in the repo. Asphalt reads `ASPHALT_API_KEY` from the environment. |

## 3. Architecture

```
editor saves file
      │
      ▼
xenon serve (Lune)  ── rescans mapped roots every 1 s (mtime cache) ──► version counter + change log
      │  HTTP JSON, localhost:<port> (default 34872)
      ▼
Studio plugin ── polls /changes every poll_seconds ──► plan (create/update/conflicts/skip/models_changed)
      │                                                   │
      └── auto-apply small batches ◄──────────────────────┴── or wait for Apply button
```

| File | Responsibility |
| --- | --- |
| `xenon.luau` | CLI entry. Commands: `init`, `serve`, `build`, `test`, `version`, `help`. Resolves relative paths against env `XENON_CWD`. |
| `bin/xenon.cmd`, `bin/xenon` | Launchers. Set `XENON_CWD` to the caller's folder, `cd` into the xenon folder (so rokit finds Lune), run `lune run xenon.luau <args>`. |
| `src/server.luau` | Module `{ start(project_file, port) }`. Initial snapshot, HTTP server, rescan loop, change log (max 2000 items). |
| `src/mapping.luau` | `load_project(file)`, `snapshot(project, cache)`. Turns files into entries (section 5). |
| `src/model.luau` | `from_rbxm`, `from_model_json`, `from_text`, `from_instances` → instance trees (section 6); `data_module(contents, "json"|"toml")` → Luau source. |
| `src/checksum.luau` | `checksum(source) -> "<length> <hash>"`. CRLF → LF first. Rolling hash `h = (h*31 + byte) % 1000000007`. Same code runs in the plugin. |
| `src/pull.luau` | `pull.run(project, current, items, dry) -> { written = {key -> file}, refused = {key -> reason} }`. All Studio → disk rules (I10). Tested in `tests/pull_test.luau`. |
| `src/team.luau` | Team mode, server side: `load/save/open` (`.xenon/team.json`: `{ place, base, wrote }`), `run` (trash, writes through `pull.run`, class changes, `Name.luau` → `Name/init.luau` when a child arrives, `.meta.json` Disabled / RunContext), `backup`, `locked`. |
| `plugin/team.luau` | Team mode without UI, injected deps. `sync:open/changes/scan/plan/run/choose/hold/needs_review`. Section 8. |
| `src/commit.luau` | `commit.run(deps) -> ok`. `xenon commit`, git / server / clock come in through `deps`. Tested with real git and three clones in `tests/commit_test.luau`. |
| `src/diff.luau` | `diff.lines(old, new)` Myers line diff (common prefix/suffix trimmed, > 1000 edits → shown as full replace), `diff.fold(edits, context)`, `diff.count(edits)`. Pure Luau, used by the plugin's diff page, tested in `tests/diff_test.luau`. |
| `src/build.luau` | Packs `plugin/xenon_plugin.luau` (Script "Xenon") + `src/checksum.luau` and `src/diff.luau` (child ModuleScripts "checksum", "diff", "tree", "team") into `Xenon.rbxm`, copies it to `%LOCALAPPDATA%/Roblox/Plugins/`. |
| `plugin/xenon_plugin.luau` | Studio side: UI (main, settings and diff pages, Live indicator), HTTP client, plan, apply, model builder, live poll. |
| `tests/team_test.luau`, `tests/plugin_test.luau` | Three machines (own server copy + folder) sharing one DataModel; the whole plugin script on a fake Studio, clicking its buttons. |
| `website/` | Docs site (VitePress, English + Thai, every page in both). `docs.yml` builds it, publishes from `main`. Update it when user-visible behaviour changes. |
| `tests/mapping_test.luau`, `tests/wally_test.luau` | Plain Lune scripts; print `all ... tests passed` or error. Run via `xenon test`. |
| `assets/` | Original mascot logo (SVG + PNG; `xenon_icon.svg` is the small cut), `render_logo.js`. `render_workflow.py` draws `website/public/workflow-{th,en}.png` (Team mode page). Copies for the site: `website/public/logo.svg`, `icon.svg`. `asphalt.toml` uploads the PNGs as user 1316704411. |

## 4. CLI

```
xenon serve [project.json] [--port N | -p N]   default project: <XENON_CWD>/default.project.json, port 34872. Blocks; Ctrl+C stops.
xenon status [--port N]                        GET /info on that port: xenon (name, folder, places, studio plugin state) / other program / free. exit 1 when taken by non-xenon
xenon status --json                            one JSON object: { port, running, name, folder, placeIds, scripts, version, session, plugin, in_sync }. exit 1 when no server
xenon status --wait [--timeout S]              GET /info?rescan=1 (counts files saved a moment ago), then polls until plugin.in_sync and plugin.applied_version >= that version. exit 1 on timeout (default 30 s), or at once when studio reached the version but keeps conflicts / skipped changes (waiting will not fix those). Combine with --json
xenon sourcemap [project.json] [--output F] [--watch] [--include-non-scripts]
                                               sourcemap.json for luau-lsp (rojo format: name, className, filePaths, children from the DataModel). Same mapping.snapshot as serve. Default output ./sourcemap.json, scripts + their containers only. --watch rewrites it (only when it changed) every 1 s
xenon plugin                                   installs the plugin into Studio's Plugins folder (works from the release binary)
xenon plugin --headless --port N [--out F]     writes a separate plugin file (default ./xenon-headless.rbxm), installs nothing. Script attribute `headless_port`: fixed port, Auto on, other settings default, never saves settings, connects by itself and retries every 2 s. `placeIds` still applies, but an unsaved place (PlaceId 0) passes it, so --port is required
xenon update [--check]                         src/update.luau. GET api.github.com releases/latest; if newer: rewrites the xenon line in every rokit.toml / aftman.toml on rokit's search path (cwd and up, then ~/.rokit, ~/.aftman), runs `rokit install` (manifests restored if it fails), checks `xenon version` is the new one, then runs the NEW `xenon plugin`. Up to date: reinstalls this plugin. --check: report only, exit 1 when newer exists. Source checkout: prints git pull + install.sh instead
xenon commit "message" [--check] [--mine] [--port N]
                                               src/commit.luau. Commits the whole repository + pushes, never merges history. base = merge-base(HEAD, fetched branch); for each file GitHub changed since base:
                                               same here -> nothing; unchanged here -> take GitHub's (stop for a team-synced script); both changed -> synced script: `merge-file --ours` must equal mine, else stop; other: clean merge or stop
                                               then `git reset` (mixed) to GitHub's commit, taken files written, `git add -A`, one commit, push (3 tries when someone pushes meanwhile). Local unpushed commits become part of it, old tip in refs/xenon/before-commit
                                               team-synced = the server on --port runs for this repository, plugin.team, in_sync, not team_busy, file is a .luau/.lua/.meta.json under `dirs`, not in a package. Waits 6 s once when GitHub is ahead there
                                               stop = nothing changed, exit 1. --mine keeps this folder's version of the listed files. --check only prints
xenon build                                    source checkout only: also writes Xenon.rbxm in the repo
xenon test                                     runs tests/*_test.luau, exit 1 on failure
xenon version | --version | -v                 prints "xenon <VERSION>" (VERSION constant in xenon.luau)
xenon help | --help | -h
```

Errors exit with code 1 and a `[xenon] ...` message (e.g. missing project file).

### init / install

- `xenon init [folder]` → `src/init_project.luau(template_dir, target, name)`: copies `template/` recursively, replaces `{{name}}` (folder name) and `{{package}}` (lowercase, dashes) in every file, renames `gitignore.txt` → `.gitignore`. MUST refuse a target that is a file or a non-empty folder (never overwrites). Tested in `tests/init_test.luau` (also maps the result).
- Release binary: `tools/bundle.luau` wraps every `src/*.luau` module + `xenon.luau` as functions in `dist/xenon.luau` with a tiny `require` shim (`@lune/*` goes to the real require), and replaces `src/assets.luau` with a generated module holding the plugin sources and every template file. `lune build` turns that into a standalone exe. `assets.bundled` is true there; `build` and `test` refuse. Anything new that reads a shipped file MUST go through `src/assets.luau`, never `fs` on a repo path, or the binary breaks.
- `.github/workflows/release.yml`: on tag `vX.Y.Z` (must equal `VERSION`), tests, cross-builds 5 targets on one linux runner (lune's own mac signature stays valid, codesign is not needed and fails on the appended payload), smoke-tests the linux binary (`version`, `init`), publishes `xenon-<ver>-<target>.zip` + `Xenon.rbxm`. Installed with `rokit add IAM9PASA/xenon`.
- `install.ps1` / `install.sh` (source checkout): check rokit → `rokit install --no-trust-check` (lune) → add `bin/` to user PATH (Windows user env var / shell profile line) → `xenon build` → `xenon version`. Idempotent; no other system changes.
- `src/build.luau` plugin folder: `%LOCALAPPDATA%/Roblox/Plugins` on Windows, `~/Documents/Roblox/Plugins` otherwise.

## 5. Mapping rules (`src/mapping.luau`)

`default.project.json` tree: every node with `$path` becomes a root `{ path = {"Service", ...}, dir = <project dir>/<$path> }`. Nested nodes (e.g. `StarterPlayer.StarterPlayerScripts`) are walked. A root's directory children map under that instance path; the root itself is not created (services exist).

| Disk | Entry |
| --- | --- |
| `Name.server.luau` / `.server.lua` | script, class `Script` |
| `Name.client.luau` / `.client.lua` | script, class `LocalScript` |
| `Name.luau` / `.lua` | script, class `ModuleScript` |
| `Folder/init.<kind>.luau` | the folder is that script; other files are its children |
| `Folder/init.meta.json` | folder `className` (container) or meta for the init script |
| `Name.meta.json` | meta for sibling `Name`: `properties.Disabled = true` or `properties.Enabled = false` → `disabled = true` |
| source starting with `--disable` | `disabled = true` |
| `Folder/default.project.json` | nested project: the folder is the project's `tree` (`$path` relative to that folder, `$className`, child nodes). Checked before init files. Every Wally package in `_Index` uses this. |
| `Name.rbxm` / `.rbxmx` | model entry (tree from file) |
| `Name.model.json` | model entry (Rojo JSON model) |
| `Name.txt` | model entry: StringValue with `Value` = file text |
| `Name.json` / `Name.toml` | script entry, class `ModuleScript`, source = generated `return { ... }` |
| `*.meta.json`, `*.project.json` | never instances |
| anything else (`.md`, `.png`, no extension...) | ignored |
| `init.*` files | consumed by their folder, never their own entry |

Entry order: parents before children (server `/snapshot` sorts by path length, then key).

Script `.meta.json` / `init.meta.json` `properties`: `Disabled` (or `Enabled = false`) → `disabled`; `RunContext` (string) → `run_context`, applied by the plugin as `Enum.RunContext[name]` and compared like `Enabled`. Other properties are ignored.

### Entry shape (server side)

```lua
{
	key = "ReplicatedStorage/Modules/ui_kit", -- table.concat(path, "/")
	path = { "ReplicatedStorage", "Modules", "ui_kit" },
	class = "ModuleScript",      -- Studio ClassName to create
	-- exactly one of:
	source = "...",              -- script (LF line endings)
	folder = true,               -- container (Folder or init.meta className)
	model = { ...tree },         -- model (section 6)
	hash = "1234 98765",         -- checksum of source / raw file bytes; nil for folders
	disabled = false,            -- Script / LocalScript only; nil for ModuleScript and others
	file = "D:/.../ui_kit/init.luau",
}
```

## 6. Model tree format (`src/model.luau` ↔ plugin `build_node`)

```lua
node = {
	id = 1,                  -- unique within the tree, used by Ref values
	class = "Part",
	name = "Drop",
	props = { [PropertyName] = Value },   -- only values that differ from the class default
	attrs = { [AttributeName] = Value },
	tags = { "Tag" },
	children = { node, ... },
}
```

Value = array `{ "Type", ... }`:

| Type | Encoding | Decoded with |
| --- | --- | --- |
| string / number / boolean | `{ "string", v }` | v |
| Vector3 | `{ "Vector3", x, y, z }` | `Vector3.new` |
| Vector2 | `{ "Vector2", x, y }` | `Vector2.new` |
| Color3 | `{ "Color3", r, g, b }` (0-1) | `Color3.new` |
| UDim | `{ "UDim", scale, offset }` | `UDim.new` |
| UDim2 | `{ "UDim2", xs, xo, ys, yo }` | `UDim2.new` |
| CFrame | `{ "CFrame", 12 components }` | `CFrame.new(...)` |
| NumberRange | `{ "NumberRange", min, max }` | |
| Rect | `{ "Rect", minx, miny, maxx, maxy }` | |
| BrickColor | `{ "BrickColor", number }` | |
| EnumItem | `{ "EnumItem", "Material", "Glass" }` | `Enum[a][b]` |
| NumberSequence | `{ "NumberSequence", {{t, v, envelope}, ...} }` | |
| ColorSequence | `{ "ColorSequence", {{t, r, g, b}, ...} }` | |
| Font | `{ "Font", family, weightName, styleName }` | `Font.new` |
| Content | `{ "Content", "rbxassetid://..." }` | `Content.fromUri`, fallback to legacy property (`MeshContent`→`MeshId`, `XContent`→`X`) |
| Ref | `{ "Ref", id }` | set after the whole tree is built |

Rules:
- Properties come from Lune's reflection database: scriptability `ReadWrite` / `Custom`, plus every `Content` / `ContentId` property (asset fields are often "not scriptable"). Skipped: `Parent, Name, ClassName, Archivable, UniqueId, HistoryId, Capabilities, Sandboxed, SourceAssetId, Tags, Attributes, AttributesSerialize`.
- One root in a `.rbxm` → that instance renamed to the file name. Several roots → a Folder named after the file holding them.
- Refs to instances outside the tree are dropped.
- `MeshPart` with a mesh is created via `AssetService:CreateMeshPartAsync(Content.fromUri(uri))`, fallback `InsertService:CreateMeshPartAsync(uri, ...)`.
- Built model roots get attribute `xenon_hash = entry.hash`.

## 7. HTTP API (`src/server.luau`)

All responses are JSON. Errors: `{ "error": "..." }` with 400 / 404 / 500.

| Method + path | Request | Response |
| --- | --- | --- |
| `GET /info` | `?rescan=1` rescans first. Any request with `?plugin=1&applied=N&pending=0\|1&behind=0\|1&auto=0\|1&auto_apply=0\|1&conflicts=N&poll=S&place=ID&team=0\|1&busy=0\|1` (the plugin adds it to every poll) records the plugin state | `{ xenon (VERSION of the server; the plugin compares it with its own `version` script attribute, set by src/build.luau, and shows a difference in the widget title), name, placeIds: number[], version: number, session: string, scripts: number, folder, dirs: string[] (mapped folders, relative to folder), plugin }`. plugin = `{ connected (poll within 10 s + 2 × the plugin's poll interval), seconds_since_poll, applied_version, pending_review, skipped_changes, auto_accept, auto_apply, conflicts, place_id, team (connected in team mode), team_busy (something still on its way), last_sync_at (ISO, when applied_version last moved), conflicts / skipped_changes count scripts per key: a key clears when a later disk change to it applies or already matches, or on a full sync (Connect / server restart). in_sync = connected and no review pending and no skipped changes and conflicts == 0 and applied_version >= version }` |
| `GET /snapshot` | — | `{ version, session, roots: string[][], entries: PublicEntry[] }` (no sources/trees). PublicEntry has `data = true` for .json/.toml modules. |
| `POST /sources` | `{ keys: string[] }` | `{ [key]: string (script source) or table (model tree) }` |
| `POST /pull` | `{ dry: bool, items: [{ key, path, class, source?, has_children?, disabled? }] }` | `{ written: {key: file}, refused: {key: reason} }`. dry = decide only. Non-dry writes, then rescans. |
| `POST /studio` | `{ items: [{ key, kind: "conflict" \| "edited" \| "new", at?: unix seconds }] }` | `{ ok }`. Replaces the list behind `plugin.conflict_files` (`{ key, file?, disk_changed_at?, studio_changed_at? }`, no `file` = deleted on disk) and `plugin.studio_only_changes` (same + `kind`; not part of `in_sync`) in `/info`. `studio_changed_at` is when the plugin first saw that code, missing = already so on connect. Sent only when the list changes. |
| `POST /team` | `{ place, open: true }`, or `{ place, base?: {key: sig \| false}, backup?: [{key, source}], trash?: [{key, expect}], write?: [pull item + {hash, expect?, sig, run_context?}] }` | open → `{ base }` (emptied when `place` is 0 or not the stored one). Else `{ written, trashed, refused }`; a key in none of them changed on disk since `expect`, plan it again. Rescans before and after; a trashed file is reported as `remove` at once. 409 when the place was not opened. |
| `GET /changes?since=N` | — | `{ version, session, changes: Change[] }` or `{ version, session, resync: true, changes: [] }` when N is older than the log **or newer than `version`** (server restarted) |

```lua
PublicEntry = { key, path, class, hash?, disabled?, folder?, model? (true), source? , tree?, locked? }
-- locked: team mode may not write this file (Wally, nested project, .json / .toml, a $path straight at a file)
-- source / tree only inside /changes items (kind ~= "remove")
Change = { version: number, kind: "create" | "update" | "remove", entry: PublicEntry }
```

`version` increases by 1 per change and restarts at 0 with every `xenon serve` run. `session` is a new random id per run (`<os.time>-<random>`). The plugin stores the last seen version + session and asks `/changes?since=version`; a different session means "server restarted" → full resync.

## 8. Plugin algorithms (`plugin/xenon_plugin.luau`)

**apply_or_review(plan, needs_review):** the single decision point for full sync (needs_review = true) and live batches. Review only if needs_review and not `auto_accept` and there is something to apply; else apply (conflicts excluded) → "In sync" (status mentions kept conflicts).

**connect():** `GET /info` → place check (I6) → `full_sync()` (setting `connect_source = "server"`, default) or, for `"studio"`, `version = info.version` then `start_pull()` (the pull review, always waits for Write to disk) → start `poll_loop(loop_id)` (always, even if the first sync failed). `loop_id` bumps on connect/disconnect so an old loop exits.

**full_sync():** `GET /snapshot` → `plan_for(entries, live = false)` → nothing to do: "In sync"; else `show_review` (waits for Apply, I3).

**plan_for(entries, live):** for each entry (skip models if `sync_models` is off):
- not found in Studio → `create`
- model → if Studio instance has `xenon_hash` ≠ entry hash → `models_changed` (I5)
- folder → nothing
- Studio instance not a script or different ClassName → `skip`
- checksum or Enabled differs → `live` and Studio hash ≠ `known_hash[key]` and ≠ entry hash → `conflicts` (I4), or nothing when the entry hash still is `known_hash[key]` (only Studio changed); else `update`
- equal → remember `known_hash[key]`

**apply(plan):** fetch sources/trees for create+update in batches of 80 → one ChangeHistory recording (I7) → models: `build_model`; scripts: `ensure(path, class)` (creates missing ancestors as Folder, never removes), `ScriptEditorService:UpdateSourceAsync`, set `Enabled`.

**poll_loop():** every `poll_seconds` one request: `/info` while a plan waits for Apply (heartbeat only), else `/changes`. Request fails → Live indicator "Reconnecting…" (once). Server back after a drop, `session` changed, or `resync` → `full_sync` (replaces a pending plan). While pending nothing else happens. `remove` changes → `plan_removals` (I1), others → `plan_for(live = true)` → review if conflicts / auto_apply off / count > auto_apply_limit, else apply directly.

**Team mode** (`plugin/team.luau`; `team_sync` is set while such a connection is open; `full_sync()` → `team_open()`, `poll_loop` → `team_tick()`):
- State per script is a text `class|hash|on/off|RunContext` (modules: `class|hash`). `base` = state when disk and Studio last matched, saved per machine in `.xenon/team.json`.
- `scan(now)`: reads every script under the services (tracked with `DescendantAdded`, not by walking the place). A script counts after 1.5 s without a change (`SETTLE`), as deleted after 3 s away (`GONE`).
- `plan(now)`: disk == Studio → new base. Only Studio differs from base → `to_disk` / `trash`. Only disk differs → `to_studio` / `remove` (while not connected: a missing file is a conflict instead). Both → conflict, stays in `held` until one side returns to the base, both match, or `choose`. Things that can't be done sit in `refused` until either side changes. New Studio scripts need parents that are on disk or plain Folders, else they count as `studio_only`. Two scripts with one path are skipped.
- Models: created once; one that was in Studio before (`base = "model"`) and is gone is not created again. Folders are not synced on their own.
- `run(plan)`: files first, then Studio in one recording. A removed script with children becomes a Folder. Review Apply → `team.limit(fresh plan, shown plan)`, so only what was shown and is unchanged runs. Cancel → `hold` (rows to choose from).
- Echo: another machine's write shows up as disk == Studio, so nothing is sent back.

**UI states** (dot color / big line): off grey "Not connected"; busy blue "Connecting…" "Comparing…" "Applying…"; ok green "In sync" / "Skipped"; review yellow "N changes ready"; error red "Server not running" / "Lost the server" / "Wrong place" / "Apply failed". Primary button: Connect → Apply (with Cancel) → Disconnect.

**drift_tick():** normal mode, every `DRIFT_SCAN_SECONDS` (2) in the poll loop, also while a review waits. Reads every tracked script, `tree.drift(scripts, disk, known_hash, roots)` sorts them into conflicts / edited / new / behind / matched. `conflict_keys` is rebuilt from it, so a conflict ends when both sides match; when the Studio edit was undone (`behind`) the file is planned in. The result goes to `POST /studio` and the list (`EDITED`, `NO FILE`). A scan during which xenon wrote scripts is dropped (`writes`).

**start_pull():** `GET /snapshot` → every LuaSourceContainer under the root instances (first of duplicate keys only) → existing entry: skip if folder/model/data/same hash, skip if `known_hash` equals Studio (file is newer), conflict if Studio and file both changed since `known_hash`; new: keep only if parent key is a root, an entry (not model) or another new script (sets `has_children`), or every missing parent is a plain `Folder` up to a root / disk folder (sets `folder_parents`), else counted Studio-only. Items keep `instance` locally; `strip_instances` drops it before any POST → `POST /pull dry` → plan `{update = TO DISK, create = NEW FILE, conflicts, skip = refused with reason, pull = true}` → review (button "Write to disk"). **apply_pull():** re-reads `Source` now, sorted by depth, batches of 80 → `POST /pull` → `known_hash[key] = checksum(source)` for written ones. Diff page for pull rows is file (old) → Studio (new).

**plan_removals(plan, removed):** live `remove` changes (last change per key wins, so delete + re-create is an update) → `plan.remove` or `plan.conflicts` per I1. Counts toward the auto-apply limit like creates/updates. `apply` runs `tree.remove` first, deepest path first, then `tree.write`. Tested end to end in `tests/live_test.luau` (real server + tree module on a lune DataModel).

**open_diff(entry):** list rows for create/update/conflict scripts are buttons. Click → `POST /sources {keys=[key]}` → `diff.lines(studio Source or "", disk source)` → `diff.fold(…, 3)` → rows (red `-` = Studio now, green `+` = disk), max 600 rows, yields every 100. A newer click or Back cancels drawing (`diff_token`). Read-only: never changes Studio.

## 9. Settings (plugin)

Stored with `plugin:SetSetting("xenon_settings", table)`. Defined in `SETTING_LIST` (order = page order). Numbers are clamped to `min..max`.

| key | kind | default | range / meaning |
| --- | --- | --- | --- |
| `team_mode` | bool | false | two-way script sync (I14). Switching disconnects |
| `team_ask_deletes` | number | 10 | 0-5000, more files to the trash at once wait for Apply |
| `port` | number | 34872 | 1-65535, must match `xenon serve --port` |
| `auto_apply` | bool | true | apply small live batches without asking |
| `auto_apply_limit` | number | 20 | 1-5000, larger live batches wait for Apply |
| `auto_accept` | bool | false | — |
| `sync_deletes` | bool | true | — |
| `poll_seconds` | number | 0.5 | 0.1-10 |
| `sync_models` | bool | true | include `.rbxm` / `.model.json` / `.txt` entries |
| `log_output` | bool | true | print one line per applied batch |
| `icon_decal` | number | 57445653 | decal id; its `Texture` (image id) becomes the toolbar icon at startup |

## 10. How to extend

- **New file type:** add the suffix in `other_kind()` (`src/mapping.luau`), produce either a script entry (`push_script` with a `source_override`) or a model entry (`push_model` + a `model.from_*` builder). Add cases to `tests/wally_test.luau`. Update section 5 and the README table.
- **New value type in models:** add to `encode()` in `src/model.luau` and `decode()` in the plugin, same tag string. Update section 6.
- **New setting:** add one row to `SETTING_LIST` in the plugin; read it as `settings.<key>`. The settings page builds itself. Update section 9 and the README.
- **New endpoint:** add a branch in `handle()` in `src/server.luau`. Must not request deletions (I8; Team mode: trash only, I14). Update section 7.
- **New CLI command:** add a branch in `xenon.luau` MAIN and to `HELP`. Update section 4.
- After any plugin change: `xenon build`, restart Studio. After any change: `xenon test`.

## 11. Verified facts (measured on the Street Town game, 2026-11-06)

- 1,495 scripts, 437 containers; server first scan 1.4 s, cached rescan 0.5 s.
- Studio checksum of all 1,524 place scripts (9.2 MB): 0.14 s.
- Real `wally install` (vide 0.3.1, blood-engine 1.1.3, cmdr 1.13.1): scan 0.12 s, all package roots map to ModuleScripts, Blood Engine `Assets.rbxm` → 73-instance tree (91 KB JSON).
- In Studio: MeshPart created from `MeshContent` via AssetService, Trail `Attachment0` ref rewired, particle sequences/enums/attributes applied, no property failed.

## 12. Known limits / not implemented

- Pull is scripts only (no models / UI / properties), user-triggered. Two-way sync only in Team mode. No model deletes, folders only when empty (I1/I8). Files deleted while the server was down are not detected (full sync never deletes).
- Team mode has not been tried in a real Team Create session (only simulated). Two disk edits of one file within about a second on two machines: the later write wins in Studio, the other is in that machine's trash. With Drafts Mode on, script edits do not reach the others. Teammates' Wally packages, .json / .toml and models do not reach your files.
- Detection latency up to ~1.5 s (1 s server rescan + poll). Long-polling is the planned fix.
- `.md`, `.csv`, `.png` and other files are ignored. Terrain, unions (CSG) and binary data in models are not supported (same as Argon).
- Studio MCP `execute_luau` cannot reach localhost (Assistant HTTP allowlist), so the plugin can't be driven from MCP; test plugin logic by copying functions into an `execute_luau` call.
- Lune `task` is a module (`require("@lune/task")`), not a global. Lune instance wrappers are not stable table keys: compare with `==` (see `serialize_node`).

## 13. Glossary

- **entry:** one file-derived item (script, folder or model) with a `key`.
- **plan:** the plugin's diff result: `create`, `update`, `conflicts`, `skip`, `models_changed`.
- **nested project:** a folder containing `default.project.json`; the folder becomes that project's tree.
- **known_hash:** per-key checksum the plugin last saw or wrote; used to detect Studio edits (conflicts).
