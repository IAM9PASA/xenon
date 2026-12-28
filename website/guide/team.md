# Team mode

Everyone works in **one Team Create place**. Someone adds, edits or deletes a script, and everybody has it: in Studio and in their files. Git is there to save versions you can go back to.

::: warning New, try it on a copy first
Team mode is not in a release yet. It passes automated tests with three simulated computers, but it has not been used in a real Team Create session. Start with a copy of your place.
:::

```mermaid
flowchart LR
  A["Person 1<br/>files + xenon"] <--> P["One shared place<br/>Team Create"]
  B["Person 2<br/>files + xenon"] <--> P
  C["Person 3<br/>files + xenon"] <--> P
  A -->|"commit + push"| G["GitHub<br/>version history"]
```

## Set it up

Do this once:

1. Make a copy of the place, turn on Team Create, and invite the team.
2. If `placeIds` in `default.project.json` is not empty, add the copy's place id.
3. Check that **Drafts Mode is off**: Studio → **File** → **Experience Settings**. With drafts on, script edits stay on one computer until they are committed. It is off by default.

On every computer:

1. Run `xenon serve` in the game folder.
2. In the plugin, open **Settings** and turn on **Team mode**.
3. Press **Connect**. The first time you see a list: the place wins, and your files are changed to match it. Press **Apply**.

After that there is nothing to press. When you connect again later, Xenon remembers where you left off and brings in both what the team changed and what you changed.

## What is shared

| What | How it travels |
| --- | --- |
| Models, parts, UI, terrain | Team Create, as always. They are not turned into files |
| Scripts in mapped folders | Team Create and Xenon: in Studio and in everyone's files |
| Scripts inside models or UI | Team Create only, they are not turned into files |
| Wally packages, `.json`, `.toml` | Files go into Studio, but not into your teammates' files. Share these with git |

Typing in Studio is written to files about two seconds after you pause.

## When two people change the same script

If the script changed in Studio **and** in your file, Xenon touches neither. You see **1 to choose** and a red `CONFLICT` row. Click it, look at the diff, and pick:

- **Use Studio**: your file is replaced
- **Use my file**: the script in Studio is replaced, for everyone

Either way the version that lost is kept in the trash folder.

Two people typing in the same script inside Studio is handled by Studio itself.

::: warning Same script, same second
If two people save the same file on disk within about a second of each other, the later one wins in Studio. The other version is kept in that person's trash folder.
:::

## Deleting, and getting things back

Files are never deleted for good. They move to `.xenon/trash/<date and time>/` in the game folder, with the same path as before. To get one back, copy it to where it was.

If more than 10 scripts disappear from Studio at once, every computer asks first. **Cancel** keeps the files and lets you choose: **Use my file** puts the scripts back for everyone.

The `.xenon` folder belongs to one computer. Git ignores it by itself.

## Git with Team mode

Everyone's files are the same, so **one person** commits:

```
git add -A
git commit -m "shop: new item list"
git push
```

The others don't pull and don't switch branches while they are connected. That would change many files at once, and Xenon would send them to the whole team (it asks first above 20 changes).

To go back to an older version, the same person runs `git restore --source=<commit> src` while connected, and presses **Apply** if Xenon asks. The place and everyone's files follow.

Git holds only scripts and files. Models and UI have their own history in Studio: **File → Version History**.
