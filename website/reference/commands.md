# Commands

| Command | What it does |
| --- | --- |
| `xenon init [folder]` | Makes a new project from the template |
| `xenon serve [project.json]` | Starts syncing. `--port N` uses another port |
| `xenon plugin` | Installs the Studio plugin |
| `xenon plugin --headless --port N` | Writes `xenon-headless.rbxm`, a plugin that connects by itself. See [below](#without-a-window) |
| `xenon update` | Updates xenon and the plugin. `--check` only looks |
| `xenon commit "message"` | Commits everything and pushes, also when a teammate pushed first. See [Team mode](/guide/team#git-with-team-mode). `--check` only looks, `--mine` keeps your version where it stopped |
| `xenon status` | Shows what runs on the port and whether Studio is connected. Lists conflicts and scripts edited only in Studio |
| `xenon sourcemap` | Writes `sourcemap.json` for luau-lsp. `--watch` keeps it current |
| `xenon version` | Prints the version |
| `xenon help` | Lists the commands |

## For scripts and AI tools

```
xenon status --wait --json
```

This waits until Studio has every file you saved, then prints the state as JSON. It exits with 1 after 30 seconds (change it with `--timeout S`), or when a conflict or a skipped change keeps Studio different from your files.

Two lists under `plugin` name the scripts:

| List | What is in it |
| --- | --- |
| `conflict_files` | Edited in Studio and on disk |
| `studio_only_changes` | Only in Studio. `kind` is `edited`, or `new` when there is no file. It does not change `in_sync` |

Each item has `key`, `file`, `disk_changed_at` and `studio_changed_at`. The Studio time is when the plugin saw the edit, so it is missing for an edit made before it connected.

## Without a window

For a Studio that runs without a window (such as RuStudio headless), nobody can press Connect. This plugin file connects by itself:

```
xenon plugin --headless --port 34872
rustudio --headless --no-render --no-ui --plugin xenon-headless.rbxm
```

It applies every change without asking and leaves the settings of your installed plugin alone. Pass the port of the project you want. Do not put the file in the Plugins folder, or it connects in every place you open.
