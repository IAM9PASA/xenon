# Safety rules

These hold in the normal mode:

1. **Only what you deleted is deleted.** A script goes only when its file was deleted while you were connected and nobody edited the script in Studio. Connecting never deletes.
2. **A file must stay away for about 5 seconds** before it counts as deleted, so `wally install` is not a mass delete.
3. **You see it first.** The first sync and batches above 20 changes wait for Apply.
4. **Edited on both sides means hands off.** Conflicts are never applied.
5. **Models are only created**, never replaced or removed.
6. **Place lock.** With `placeIds` set, Xenon refuses other places.
7. **Ctrl+Z** undoes a sync in one step.

[Team mode](../guide/team) goes further, because it also changes your files:

- A file that goes away moves to `.xenon/trash`.
- A file with work that exists only on your computer is copied there before it is replaced.
- Many deletes at once always ask, also with Auto on.
- Right before writing, Xenon checks that the script or file is still the one it compared. If not, it starts over.
- Wally packages and `.json` / `.toml` files are never written.
