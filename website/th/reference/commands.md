# คำสั่งทั้งหมด

| คำสั่ง | ทำอะไร |
| --- | --- |
| `xenon init [folder]` | สร้างโปรเจกต์ใหม่จาก template |
| `xenon serve [project.json]` | เริ่มซิงค์ ใส่ `--port N` ถ้าจะใช้ port อื่น |
| `xenon plugin` | ติดตั้ง plugin ให้ Studio |
| `xenon update` | อัปเดต xenon และ plugin ถ้าใส่ `--check` จะแค่ดูว่ามีของใหม่ไหม |
| `xenon commit "ข้อความ"` | commit ทุกไฟล์แล้ว push ใช้ได้แม้เพื่อน push ไปก่อน ดู[โหมดทีม](/th/guide/team) ถ้าใส่ `--check` จะแค่ดู ถ้าใส่ `--mine` จะใช้ของคุณในไฟล์ที่มันหยุด |
| `xenon status` | ดูว่ามีอะไรรันอยู่ที่ port นี้ และ Studio เชื่อมต่ออยู่ไหม |
| `xenon sourcemap` | สร้าง `sourcemap.json` ให้ luau-lsp ใส่ `--watch` เพื่ออัปเดตตลอด |
| `xenon version` | แสดงเวอร์ชัน |
| `xenon help` | แสดงรายการคำสั่ง |

## สำหรับสคริปต์และ AI

```
xenon status --wait --json
```

คำสั่งนี้รอจน Studio ได้ทุกไฟล์ที่บันทึกแล้ว จึงแสดงสถานะเป็น JSON จะจบด้วย exit code 1 เมื่อครบ 30 วินาที (เปลี่ยนได้ด้วย `--timeout S`) หรือเมื่อมี conflict หรือรายการที่ถูกข้าม ทำให้ Studio ไม่ตรงกับไฟล์
