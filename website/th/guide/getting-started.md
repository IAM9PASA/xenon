# เริ่มต้นใช้งาน

Xenon มีสองส่วน คือโปรแกรมเล็กๆ ที่คอยดูโฟลเดอร์โปรเจกต์ กับ plugin ใน Studio ที่คุยกับโปรแกรมนั้น

## ติดตั้ง

ต้องมี [rokit](https://github.com/rojo-rbx/rokit) ก่อน แล้วรัน:

```
rokit add --global IAM9PASA/xenon
xenon plugin
```

`xenon plugin` จะติดตั้ง plugin ให้ Studio เสร็จแล้วปิดเปิด Studio ใหม่

ครั้งต่อไปที่อยากอัปเดต ใช้ `xenon update` คำสั่งเดียวได้ทั้งสองส่วน

::: tip ให้ทั้งทีมใช้เวอร์ชันเดียวกัน
รัน `rokit add IAM9PASA/xenon` (ไม่ใส่ `--global`) ในโฟลเดอร์เกม แล้ว commit ไฟล์ `rokit.toml` ใครรัน `rokit install` ก็จะได้เวอร์ชันเดียวกัน
:::

## สร้างโปรเจกต์

ถ้ามี `default.project.json` จาก Rojo หรือ Argon อยู่แล้ว ข้ามไปได้เลย

```
xenon init my-game
cd my-game
rokit install
```

`xenon init` ใช้ได้เฉพาะกับโฟลเดอร์ใหม่หรือโฟลเดอร์ว่าง จึงไม่มีทางเขียนทับอะไร

เปิด `default.project.json` แล้วใส่ place id ของเกมใน `placeIds` เพื่อไม่ให้ Xenon ซิงค์เข้าผิด place

## เชื่อมต่อ

1. ในโฟลเดอร์เกม รัน:
   ```
   xenon serve
   ```
   แล้วเปิดหน้าต่างนี้ค้างไว้
2. ใน Studio ไปที่แท็บ **Plugins** กด **Xenon** แล้วกด **Connect** ถ้า Studio ถามเรื่อง `localhost` ให้กดอนุญาต
3. ดูรายการ แล้วกด **Apply**

จากนี้ทุกไฟล์ที่บันทึกจะเข้า Studio เอง ถ้าจะหยุด กด **Ctrl+C** ในหน้าต่างที่รัน `xenon serve`

## อ่านต่อ

- ทำงานหลายคนใน place เดียว: [โหมดทีม](./team)
- ป้ายและปุ่มต่างๆ แปลว่าอะไร: [หน้าต่าง plugin](./plugin)
