# The plugin

The dot and the big line say what is going on. The sentence below says what to do next.

| Dot | Meaning |
| --- | --- |
| Grey | Not connected |
| Green | In sync |
| Yellow | Something waits for you |
| Red | Something is wrong, for example `xenon serve` stopped |

The window title shows the version, for example `Xenon 0.14.0`. If `xenon serve` is another version, it shows both: `Xenon 0.14.0  ·  server 0.13.0`. Run `xenon update`, then restart Studio and `xenon serve`.

## The list

| Tag | What happens on Apply |
| --- | --- |
| `NEW` | The script is created in Studio |
| `UPDATE` | The script in Studio gets the code from your file |
| `DELETE` | The file was deleted, so the script goes too. Ctrl+Z brings it back |
| `CONFLICT` | Edited in Studio and on disk. Nothing happens to it. It ends by itself when both are the same again |
| `EDITED` | Edited only in Studio. Your file does not have it yet: use **Pull from Studio** |
| `NO FILE` | A script that is only in Studio. **Pull from Studio** makes the file |
| `KEPT` | A model file changed. Models are never replaced: delete it in Studio to get the new one |
| `SKIPPED` | Studio has something else with that name |

Click a script to see its diff. **Back** returns to the list.

## Auto

**Auto ON** applies everything without asking, also right after Connect. Conflicts are still left alone.

::: warning Reopening Studio with Auto ON
After Studio closes, the plugin no longer knows which scripts were edited there. On the next Connect those edits look like an old version, and Auto replaces them with your files. Use **Pull from Studio** before you close Studio, or turn Auto off and check the diffs on Connect.
:::

## Pull from Studio

This copies scripts from Studio into your files, when you ask for it:

1. Press **Pull from Studio**.
2. Check the list. `TO DISK` overwrites a file, `NEW FILE` makes one.
3. Press **Write to disk**, then look at `git diff`.

Pull never deletes or renames a file. Scripts inside models, UI and Wally packages are skipped.

If you want this to happen by itself, in both directions, use [Team mode](./team).

## Settings

| Setting | Default | What it does |
| --- | --- | --- |
| Auto-accept | Off | Same as the **Auto** button |
| On Connect, take data from | Server | **Server**: your files go into Studio. **Studio**: Studio's scripts go into your files. Not used in Team mode |
| Team mode | Off | Two-way sync, see [Team mode](./team) |
| Team: ask above this many deletes | 10 | More scripts than this deleted in Studio at once wait for Apply |
| Server port | 34872 | Must match `xenon serve --port` |
| Apply small changes automatically | On | Off: every change waits for Apply |
| Ask first above this many changes | 20 | Bigger batches wait for Apply |
| Check for changes every (seconds) | 0.5 | Lower is faster and costs a bit more |
| Remove scripts deleted on disk | On | Off: deleted files stay in Studio. Not used in Team mode |
| Sync models | On | `.rbxm`, `.model.json` and `.txt` files |
| Print changes in Output | On | One line per batch |
