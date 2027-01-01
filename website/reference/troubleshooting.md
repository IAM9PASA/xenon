# Troubleshooting

| You see | Do this |
| --- | --- |
| **Server not running** | Run `xenon serve` in the game folder. The port in Settings must match |
| **Reconnecting…** | `xenon serve` stopped. Start it again, the plugin catches up by itself |
| `port 34872 is already in use` | Another `xenon serve` is running. Close it, or use `--port` |
| `server 0.13.0` in the window title | The plugin and `xenon serve` are different versions. Run `xenon update`, then restart Studio and `xenon serve` |
| **Wrong place** | This place is not in `placeIds` in `default.project.json` |
| **Different project** | The server was started in another game folder |
| `xenon` is not recognized | Open a new terminal. If it stays, install [rokit](https://github.com/rojo-rbx/rokit) again |
| `CONFLICT` does not go away | Studio and the file still differ. Click the row for the diff and make both the same, or undo the edit in Studio to take the file |
| **only in Studio**, `EDITED` or `NO FILE` | Someone edited in Studio. **Pull from Studio** writes it to your files |
| Many `SKIPPED` rows | Studio has something else with that name, for example a Folder where you have a script |
| A model shows `KEPT` | Delete it in Studio, Xenon creates the new one |

## Team mode

| You see | What it means |
| --- | --- |
| `package or data file: only changed on disk` | A teammate has another version. Get the files through git and run `wally install` |
| `two scripts with this name in Studio` | Xenon can't tell them apart. Rename one |
| `only on this computer` | The file exists here but not in the place. **Use my file** adds it, **Use Studio** moves it to the trash |
| `a file with that name already exists` | A folder or file on disk is in the way. Rename or move it |
| A script never becomes a file | It is inside a model or UI, or its folder is not mapped |
| A file has disappeared | Look in `.xenon/trash` in the game folder |
