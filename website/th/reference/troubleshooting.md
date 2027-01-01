# แก้ปัญหา

| สิ่งที่เห็น | วิธีแก้ |
| --- | --- |
| **Server not running** | รัน `xenon serve` ในโฟลเดอร์เกม และเช็กว่า port ใน Settings ตรงกัน |
| **Reconnecting…** | `xenon serve` หยุดทำงาน เปิดใหม่แล้ว plugin จะตามทันเอง |
| `port 34872 is already in use` | มี `xenon serve` อีกตัวเปิดอยู่ ปิดตัวนั้น หรือใช้ `--port` |
| ชื่อหน้าต่างมี `server 0.13.0` | plugin กับ `xenon serve` คนละเวอร์ชัน รัน `xenon update` แล้วเปิด Studio กับ `xenon serve` ใหม่ |
| **Wrong place** | place นี้ไม่อยู่ใน `placeIds` ของ `default.project.json` |
| **Different project** | server ถูกเปิดจากโฟลเดอร์เกมอื่น |
| ระบบไม่รู้จักคำสั่ง `xenon` | เปิด terminal ใหม่ ถ้ายังไม่หาย ให้ติดตั้ง [rokit](https://github.com/rojo-rbx/rokit) อีกครั้ง |
| `CONFLICT` ไม่หายไป | Studio กับไฟล์ยังต่างกัน กดที่แถวเพื่อดู diff แล้วทำให้ตรงกัน หรือย้อนการแก้ใน Studio ถ้าจะใช้ของในไฟล์ |
| ขึ้น **only in Studio**, `EDITED` หรือ `NO FILE` | มีคนแก้ใน Studio กด **Pull from Studio** เพื่อเขียนลงไฟล์ |
| มี `SKIPPED` เยอะ | ใน Studio มีของชนิดอื่นใช้ชื่อนั้น เช่น เป็น Folder แต่ในเครื่องเป็นสคริปต์ |
| โมเดลขึ้น `KEPT` | ลบโมเดลนั้นใน Studio แล้ว Xenon จะสร้างตัวใหม่ให้ |

## โหมดทีม

| สิ่งที่เห็น | ความหมาย |
| --- | --- |
| `package or data file: only changed on disk` | เพื่อนใช้คนละเวอร์ชัน เอาไฟล์มาทาง git แล้วรัน `wally install` |
| `two scripts with this name in Studio` | มีสคริปต์ชื่อซ้ำกัน Xenon แยกไม่ออก ให้เปลี่ยนชื่อตัวหนึ่ง |
| `only on this computer` | ไฟล์นี้มีในเครื่องคุณแต่ไม่มีใน place เลือก **Use my file** เพื่อเพิ่มเข้าไป หรือ **Use Studio** เพื่อย้ายไฟล์ไปถังขยะ |
| `a file with that name already exists` | มีโฟลเดอร์หรือไฟล์อื่นขวางอยู่ ให้เปลี่ยนชื่อหรือย้ายออก |
| สคริปต์ไม่ยอมกลายเป็นไฟล์ | สคริปต์อยู่ในโมเดลหรือ UI หรือโฟลเดอร์นั้นไม่ได้ map ไว้ |
| ไฟล์หายไป | ดูใน `.xenon/trash` ในโฟลเดอร์เกม |
