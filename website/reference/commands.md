# Commands

| Command | What it does |
| --- | --- |
| `xenon init [folder]` | Makes a new project from the template |
| `xenon serve [project.json]` | Starts syncing. `--port N` uses another port |
| `xenon plugin` | Installs the Studio plugin |
| `xenon update` | Updates xenon and the plugin. `--check` only looks |
| `xenon status` | Shows what runs on the port and whether Studio is connected |
| `xenon sourcemap` | Writes `sourcemap.json` for luau-lsp. `--watch` keeps it current |
| `xenon version` | Prints the version |
| `xenon help` | Lists the commands |

## For scripts and AI tools

```
xenon status --wait --json
```

This waits until Studio has every file you saved, then prints the state as JSON. It exits with 1 after 30 seconds (change it with `--timeout S`), or when a conflict or a skipped change keeps Studio different from your files.
