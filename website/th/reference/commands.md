# คำสั่งทั้งหมด

| คำสั่ง | ทำอะไร |
| --- | --- |
| `xenon init [folder]` | สร้างโปรเจกต์ใหม่จาก template |
| `xenon serve [project.json]` | เริ่มซิงค์ ใส่ `--port N` ถ้าจะใช้ port อื่น |
| `xenon plugin` | ติดตั้ง plugin ให้ Studio |
| `xenon plugin --headless --port N` | สร้าง `xenon-headless.rbxm` ซึ่งเป็น plugin ที่เชื่อมต่อเอง ดู[ด้านล่าง](#headless) |
| `xenon update` | อัปเดต xenon และ plugin ถ้าใส่ `--check` จะแค่ดูว่ามีของใหม่ไหม |
| `xenon commit "ข้อความ"` | commit ทุกไฟล์แล้ว push ใช้ได้แม้เพื่อน push ไปก่อน ดู[โหมดทีม](/th/guide/team) ถ้าใส่ `--check` จะแค่ดู ถ้าใส่ `--mine` จะใช้ของคุณในไฟล์ที่มันหยุด |
| `xenon status` | ดูว่ามีอะไรรันอยู่ที่ port นี้ และ Studio เชื่อมต่ออยู่ไหม พร้อมรายชื่อไฟล์ที่ชนและสคริปต์ที่แก้แค่ใน Studio |
| `xenon sourcemap` | สร้าง `sourcemap.json` ให้ luau-lsp ใส่ `--watch` เพื่ออัปเดตตลอด |
| `xenon version` | แสดงเวอร์ชัน |
| `xenon help` | แสดงรายการคำสั่ง |

## สำหรับสคริปต์และ AI

```
xenon status --wait --json
```

คำสั่งนี้รอจน Studio ได้ทุกไฟล์ที่บันทึกแล้ว จึงแสดงสถานะเป็น JSON จะจบด้วย exit code 1 เมื่อครบ 30 วินาที (เปลี่ยนได้ด้วย `--timeout S`) หรือเมื่อมี conflict หรือรายการที่ถูกข้าม ทำให้ Studio ไม่ตรงกับไฟล์

ใน `plugin` มีสองรายการที่บอกชื่อสคริปต์:

| รายการ | มีอะไร |
| --- | --- |
| `conflict_files` | แก้ทั้งใน Studio และในไฟล์ |
| `studio_only_changes` | มีแค่ใน Studio ค่า `kind` เป็น `edited` หรือ `new` ถ้ายังไม่มีไฟล์ รายการนี้ไม่มีผลกับ `in_sync` |

แต่ละรายการมี `key`, `file`, `disk_changed_at` และ `studio_changed_at` เวลาฝั่ง Studio คือตอนที่ plugin เห็นการแก้ จึงไม่มีค่านี้ถ้าแก้ไว้ก่อนเชื่อมต่อ

## ใช้แบบไม่มีหน้าต่าง {#headless}

Studio ที่รันแบบไม่มีหน้าต่าง (เช่น RuStudio headless) ไม่มีใครกด Connect ให้ ไฟล์ plugin นี้จึงเชื่อมต่อเอง:

```
xenon plugin --headless --port 34872
rustudio --headless --no-render --no-ui --plugin xenon-headless.rbxm
```

plugin นี้ใส่ทุกการเปลี่ยนแปลงโดยไม่ถาม และไม่แตะการตั้งค่าของ plugin ที่ติดตั้งไว้ ให้ใส่ port ของโปรเจกต์ที่ต้องการ อย่าวางไฟล์นี้ในโฟลเดอร์ Plugins ไม่อย่างนั้นมันจะเชื่อมต่อทุก place ที่เปิด
