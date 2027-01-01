# หน้าต่าง plugin

จุดสีกับข้อความตัวใหญ่บอกว่าตอนนี้เป็นอย่างไร ประโยคข้างล่างบอกว่าต้องทำอะไรต่อ

| จุดสี | ความหมาย |
| --- | --- |
| เทา | ยังไม่ได้เชื่อมต่อ |
| เขียว | ตรงกันแล้ว |
| เหลือง | มีเรื่องรอให้คุณตัดสินใจ |
| แดง | มีปัญหา เช่น `xenon serve` หยุดทำงาน |

ชื่อหน้าต่างบอกเวอร์ชัน เช่น `Xenon 0.14.0` ถ้า `xenon serve` เป็นคนละเวอร์ชันจะแสดงทั้งคู่ เช่น `Xenon 0.14.0  ·  server 0.13.0` ให้รัน `xenon update` แล้วเปิด Studio กับ `xenon serve` ใหม่

## รายการ

| ป้าย | เมื่อกด Apply |
| --- | --- |
| `NEW` | สร้างสคริปต์ใหม่ใน Studio |
| `UPDATE` | สคริปต์ใน Studio เปลี่ยนเป็นโค้ดจากไฟล์ |
| `DELETE` | ไฟล์ถูกลบ สคริปต์จึงถูกลบด้วย กด Ctrl+Z เพื่อเอากลับมาได้ |
| `CONFLICT` | แก้ทั้งใน Studio และในไฟล์ จะไม่ถูกแตะ และหายไปเองเมื่อสองฝั่งตรงกัน |
| `EDITED` | แก้ใน Studio อย่างเดียว ไฟล์ยังไม่มีการแก้นี้ ให้กด **Pull from Studio** |
| `NO FILE` | สคริปต์ที่มีแค่ใน Studio กด **Pull from Studio** เพื่อสร้างไฟล์ |
| `KEPT` | ไฟล์โมเดลเปลี่ยน แต่ Xenon ไม่เขียนทับโมเดล ถ้าอยากได้ตัวใหม่ให้ลบตัวเก่าใน Studio |
| `SKIPPED` | ใน Studio มีของชนิดอื่นใช้ชื่อนี้อยู่ |

กดที่สคริปต์เพื่อดู diff แล้วกด **Back** เพื่อกลับ

## Auto

**Auto ON** คือใส่ทุกอย่างให้เลยโดยไม่ถาม รวมถึงตอนเพิ่งกด Connect แต่ conflict ยังคงไม่ถูกแตะ

::: warning เปิด Studio ใหม่ตอน Auto ON
เมื่อปิด Studio แล้ว plugin จะจำไม่ได้ว่าสคริปต์ไหนถูกแก้ใน Studio พอ Connect ครั้งถัดไปจะเห็นเป็นเวอร์ชันเก่า และ Auto จะเอาไฟล์มาทับ ให้กด **Pull from Studio** ก่อนปิด Studio หรือปิด Auto แล้วดู diff ตอน Connect
:::

## Pull from Studio

ใช้คัดลอกสคริปต์จาก Studio ลงไฟล์ เมื่อคุณสั่ง:

1. กด **Pull from Studio**
2. ดูรายการ `TO DISK` คือเขียนทับไฟล์เดิม `NEW FILE` คือสร้างไฟล์ใหม่
3. กด **Write to disk** แล้วตรวจด้วย `git diff`

Pull ไม่ลบและไม่เปลี่ยนชื่อไฟล์ ส่วนสคริปต์ในโมเดล UI และแพ็กเกจ Wally จะถูกข้าม

ถ้าอยากให้ทำเองทั้งสองทาง ใช้ [โหมดทีม](./team)

## Settings

| ชื่อใน Settings | ค่าเริ่มต้น | ทำอะไร |
| --- | --- | --- |
| Auto-accept | Off | เหมือนปุ่ม **Auto** |
| On Connect, take data from | Server | **Server** คือเอาไฟล์เข้า Studio **Studio** คือเอาสคริปต์ใน Studio ลงไฟล์ โหมดทีมไม่ใช้ค่านี้ |
| Team mode | Off | ซิงค์สองทาง ดู [โหมดทีม](./team) |
| Team: ask above this many deletes | 10 | ถ้ามีสคริปต์ถูกลบใน Studio พร้อมกันเกินจำนวนนี้ จะถามก่อน |
| Server port | 34872 | ต้องตรงกับ `xenon serve --port` |
| Apply small changes automatically | On | ถ้าปิด ทุกการเปลี่ยนแปลงต้องรอกด Apply |
| Ask first above this many changes | 20 | ถ้าเปลี่ยนพร้อมกันเกินจำนวนนี้ จะถามก่อน |
| Check for changes every (seconds) | 0.5 | ยิ่งน้อยยิ่งเร็ว แต่กินเครื่องขึ้นเล็กน้อย |
| Remove scripts deleted on disk | On | ถ้าปิด ลบไฟล์แล้วสคริปต์ใน Studio จะยังอยู่ โหมดทีมไม่ใช้ค่านี้ |
| Sync models | On | ไฟล์ `.rbxm` `.model.json` และ `.txt` |
| Print changes in Output | On | แสดงใน Output ครั้งละหนึ่งบรรทัด |
