# ไฟล์และ Wally

`default.project.json` เป็นตัวบอกว่าโฟลเดอร์ไหนไปอยู่ตรงไหนในเกม กฎเหมือน Rojo และ Argon

## ไฟล์แบบไหนกลายเป็นอะไร

| ในเครื่อง | ใน Studio |
| --- | --- |
| `Name.server.luau` | Script |
| `Name.client.luau` | LocalScript |
| `Name.luau` | ModuleScript |
| `Folder/init.server.luau` | ตัวโฟลเดอร์เองเป็นสคริปต์ ไฟล์อื่นข้างในเป็นลูก |
| `Name.rbxm`, `Name.rbxmx` | โมเดลที่อยู่ในไฟล์ |
| `Name.model.json` | instance ที่เขียนเป็น JSON |
| `Name.json`, `Name.toml` | ModuleScript ที่ return ข้อมูลนั้น |
| `Name.txt` | StringValue |
| `Folder/default.project.json` | โปรเจกต์ซ้อน แบบที่แพ็กเกจ Wally ทุกตัวมี |

## คุณสมบัติของสคริปต์

ใส่ใน `Name.meta.json` ข้างสคริปต์ (หรือ `init.meta.json` ในโฟลเดอร์ของมัน):

```json
{
  "properties": {
    "Disabled": true,
    "RunContext": "Client"
  }
}
```

ถ้าบรรทัดแรกของสคริปต์คือ `--disable` สคริปต์ก็จะถูกปิดไว้เหมือนกัน

ถ้าอยากให้โฟลเดอร์เป็นอย่างอื่นที่ไม่ใช่ Folder ใช้ `init.meta.json`:

```json
{ "className": "ScreenGui" }
```

## Wally

map โฟลเดอร์ของ Wally ใน `default.project.json` แล้วรัน `wally install`:

```json
"ReplicatedStorage": {
  "Packages": { "$path": "Packages" }
},
"ServerScriptService": {
  "ServerPackages": { "$path": "ServerPackages" }
}
```

จากนั้น `require(ReplicatedStorage.Packages.vide)` จะใช้ได้เลย Xenon ไม่เขียนอะไรลงในโฟลเดอร์แพ็กเกจ
