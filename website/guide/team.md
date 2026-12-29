# Team mode

Everyone works in **one Team Create place**. Someone adds, edits or deletes a script, and everybody has it: in Studio and in their files. Git is there to save versions you can go back to.

::: warning New, try it on a copy first
Team mode and `xenon commit` are experimental. They came with 0.11.0 and pass automated tests with three simulated computers, but have not been used in a real Team Create session yet. Start with a copy of your place.
:::

```mermaid
flowchart LR
  A["Person 1<br/>files + xenon"] <--> P["One shared place<br/>Team Create"]
  B["Person 2<br/>files + xenon"] <--> P
  C["Person 3<br/>files + xenon"] <--> P
  A -->|"xenon commit"| G["GitHub<br/>version history"]
```

## A day with the team

Filled boxes are what someone does. White boxes happen by themselves. Click the picture to see it full size.

<div class="wide-picture">

[![Three people in one place: B edits a script and everyone gets it, A commits, C edits the same script and commits on top](/workflow-en.png)](/xenon/workflow-en.png){target="_blank"}

</div>

## Set it up

Do this once:

1. Make a copy of the place, turn on Team Create, and invite the team.
2. If `placeIds` in `default.project.json` is not empty, add the copy's place id.
3. Check that **Drafts Mode is off**: Studio → **File** → **Experience Settings**. With drafts on, script edits stay on one computer until they are committed. It is off by default.

On every computer:

1. Run `xenon update`, then restart Studio. Everyone needs 0.11.0 or newer.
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

Anyone can save the team's work to GitHub, with one command in the game folder:

```
xenon commit "shop: new item list"
```

It commits **every** changed file and pushes. The scripts your teammates changed since the last commit are in it too, because you have them. The commit carries your name.

::: danger Use this instead of git pull
Don't run `git pull` or switch branches while connected. Git doesn't know that Team mode already brought you the same scripts, so it can report a conflict and write `<<<<<<<` lines into your files. Xenon would then send those to the whole team.
:::

If someone pushed before you, the command sorts it out by itself:

| File | What happens |
| --- | --- |
| Scripts in mapped folders | You already have your teammate's version. Yours goes on top |
| `.json`, `.toml`, Wally, other files | GitHub's changes are brought in and merged with yours |

If a file would undo a teammate's work, or you both changed the same line of a data file, it **stops and changes nothing**. It lists the files and what to do. When your version is the right one, run it again with `--mine`.

`xenon commit --check` only shows what would be committed.

To go back to an older version, run `git restore --source=<commit> src` while connected, and press **Apply** if Xenon asks. The place and everyone's files follow. Then `xenon commit "back to ..."`.

Git holds only scripts and files. Models and UI have their own history in Studio: **File → Version History**.
