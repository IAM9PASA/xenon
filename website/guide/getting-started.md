# Getting started

Xenon has two parts: a small program that watches your project folder, and a Studio plugin that talks to it.

## Install

You need [rokit](https://github.com/rojo-rbx/rokit). Then:

```
rokit add --global IAM9PASA/xenon
xenon plugin
```

`xenon plugin` puts the plugin into Studio. Restart Studio afterwards.

Later, `xenon update` updates both.

::: tip One version for the whole team
Run `rokit add IAM9PASA/xenon` (without `--global`) inside the game folder and commit `rokit.toml`. Everyone who runs `rokit install` gets the same version.
:::

## Make a project

Skip this if you already have a `default.project.json` from Rojo or Argon.

```
xenon init my-game
cd my-game
rokit install
```

`xenon init` only works in a new or empty folder, so it can't overwrite anything.

Open `default.project.json` and put your place id into `placeIds`. Xenon then refuses to sync into any other place.

## Connect

1. In the game folder, run:
   ```
   xenon serve
   ```
   Leave that window open.
2. In Studio, open the **Plugins** tab, click **Xenon**, then **Connect**. If Studio asks to allow `localhost`, allow it.
3. Look through the list and press **Apply**.

From now on every file you save shows up in Studio. To stop, press **Ctrl+C** in the `xenon serve` window.

## Next

- Several people in one place: [Team mode](./team)
- What the tags and buttons mean: [The plugin](./plugin)
