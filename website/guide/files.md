# Files and Wally

`default.project.json` says which folder belongs to which place in the game. The rules are the same as in Rojo and Argon.

## What becomes what

| On disk | In Studio |
| --- | --- |
| `Name.server.luau` | Script |
| `Name.client.luau` | LocalScript |
| `Name.luau` | ModuleScript |
| `Folder/init.server.luau` | The folder itself is the script, the other files are its children |
| `Name.rbxm`, `Name.rbxmx` | The model inside |
| `Name.model.json` | Instances described in JSON |
| `Name.json`, `Name.toml` | ModuleScript that returns the data |
| `Name.txt` | StringValue |
| `Folder/default.project.json` | A nested project, as every Wally package has |

## Script properties

Put them in `Name.meta.json` next to the script (or `init.meta.json` inside its folder):

```json
{
  "properties": {
    "Disabled": true,
    "RunContext": "Client"
  }
}
```

A script whose first line is `--disable` starts disabled too.

To make a folder something else than a Folder, use `init.meta.json`:

```json
{ "className": "ScreenGui" }
```

## Wally

Map Wally's folders in `default.project.json` and run `wally install`:

```json
"ReplicatedStorage": {
  "Packages": { "$path": "Packages" }
},
"ServerScriptService": {
  "ServerPackages": { "$path": "ServerPackages" }
}
```

`require(ReplicatedStorage.Packages.vide)` then works. Xenon never writes into package folders.
