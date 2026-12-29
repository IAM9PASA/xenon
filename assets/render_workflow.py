# Draws the "a day with the team" picture of the docs, Thai and English.
# Usage: python3 assets/render_workflow.py   (needs node + playwright, Pillow, and `npm ci` in website/ for the font)
import base64
import os
import re
import subprocess
import tempfile

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONT = ROOT + '/website/node_modules/@fontsource/noto-sans-thai/files/noto-sans-thai-%s-%s-normal.woff2'
RANGES = {'thai': 'U+0E01-0E5B,U+200C-200D,U+25CC', 'latin': 'U+0000-00FF,U+2000-206F'}

EN = {
    'ทำงาน 3 คนใน place เดียวด้วย Xenon': 'Three people, one place, with Xenon',
    'แก้ที่ไหนก็ได้ ทุกคนได้เหมือนกัน แล้วใครก็ commit ขึ้น GitHub ได้': 'Edit anywhere, everyone gets it, and anyone can commit to GitHub',
    '1  ใครต่อกับอะไร': '1  What connects to what',
    'เครื่องของ A': "A's computer", 'เครื่องของ B': "B's computer", 'เครื่องของ C': "C's computer",
    'เปิด xenon serve และ plugin ไว้': 'xenon serve and the plugin are running',
    'ไฟล์สคริปต์': 'script files',
    'place เดียวของทีม (Team Create)': "The team's one place (Team Create)",
    'สคริปต์ โมเดล UI และแมพ อยู่ที่นี่ที่เดียว': 'Scripts, models, UI and the map all live here',
    'สคริปต์ซิงค์สองทาง ไม่กี่วินาที': 'scripts sync both ways, in seconds',
    '2  ตัวอย่างหนึ่งวันทำงาน': '2  A day of work',
    'B แก้โค้ดร้านค้า': 'B edits the shop', 'A วางแมพใน Studio': 'A builds the map', 'C แก้ร้านค้าต่อ': 'C edits the shop too',
    'แก้ shop.luau': 'edits shop.luau', 'ใน VS Code แล้วกดบันทึก': 'in VS Code, and saves',
    'ได้ไฟล์ใหม่เอง': 'gets the new file', 'ไม่ต้องกดอะไร': 'nothing to press',
    'สคริปต์อัปเดต': 'script updated', 'ทุกคนเห็นใน Studio': 'everyone sees it',
    'วางแมพ ตกแต่ง UI': 'builds map and UI', 'ใน Studio ตามปกติ': 'in Studio, as always',
    'แมพอัปเดต': 'map updated', 'ผ่าน Team Create': 'by Team Create',
    'เห็นแมพใน Studio': 'sees it in Studio', 'ไม่ลงเป็นไฟล์': 'not turned into files',
    'xenon commit "ร้านค้า"': 'xenon commit "shop"', 'รวมโค้ดที่ B แก้ไปด้วย': "B's code goes along",
    'commit ที่ 1': 'commit 1', 'ชื่อ A': 'by A',
    'แก้ shop.luau ต่อ': 'edits shop.luau', 'บรรทัดเดียวกันก็ได้': 'even the same line',
    'xenon commit "ลดราคา"': 'xenon commit "sale"', 'ไม่ต้อง pull ก่อน': 'no pull first',
    'commit ที่ 2': 'commit 2', 'ชื่อ C ต่อจากของ A': "by C, on top of A's",
    '3  จำแค่นี้พอ': '3  All you need to remember',
    'A commit': 'A commits', 'C commit': 'C commits',
    'ทำแบบนี้': 'Do this', 'เริ่มงาน: xenon serve แล้วกด Connect': 'Start: xenon serve, then Connect',
    'แก้โค้ดใน VS Code หรือ Studio ก็ได้': 'Edit code in VS Code or in Studio', 'จบงาน: xenon commit "ทำอะไรไป"': 'Finish: xenon commit "what changed"',
    'ถ้าเจอแบบนี้': 'If you see this', 'CONFLICT: กดแถวสีแดง แล้วเลือก': 'CONFLICT: click the red row and pick',
    'Use Studio หรือ Use my file': 'Use Studio or Use my file', 'commit หยุด: ทำตามที่มันบอก': 'Commit stopped: do what it says',
    'อย่าทำแบบนี้': "Don't do this", 'git pull ตอนเชื่อมต่ออยู่': 'git pull while connected',
    'สลับ branch ตอนเชื่อมต่ออยู่': 'switch branches while connected', 'เปิด Drafts Mode ใน Studio': 'turn on Drafts Mode in Studio',
    'ไฟล์ .json .toml และ Wally ไม่ส่งผ่าน place แต่ส่งกันผ่าน GitHub เครื่องอื่นได้ของใหม่ตอนรัน xenon commit': '.json, .toml and Wally files do not travel through the place but through GitHub: xenon commit brings in the new ones.',
}
THAI = re.compile('[\u0e00-\u0e7f]')


def tr(s, lang):
    return s if lang == 'th' else EN[s] if THAI.search(s) else EN.get(s, s)


def b64(path):
    with open(path, 'rb') as f:
        return base64.b64encode(f.read()).decode()


def page(lang):
    logo = b64(ROOT + '/assets/xenon_icon.svg')
    A,B,C,P,G='#5b46d6','#0f8a6d','#c2571a','#2563a8','#24292f'
    o=[]
    def t(x,y,s,size=17,fill='#24212e',w=400,a='start'): o.append(f'<text x="{x}" y="{y}" font-size="{size}" fill="{fill}" font-weight="{w}" text-anchor="{a}">{tr(s, lang)}</text>')
    def box(x,y,w,h,fill='#fff',stroke='#d8d4e3',r=14,sw=1.5): o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" stroke="{stroke}" stroke-width="{sw}"/>')
    def line(d,c,both=False,dash=False,w=3): o.append(f'<path d="{d}" fill="none" stroke="{c}" stroke-width="{w}" marker-end="url(#m{c[1:]})" {"marker-start=%surl(#m%s)%s"%(chr(34),c[1:],chr(34)) if both else ""} {"stroke-dasharray=%s7 6%s"%(chr(34),chr(34)) if dash else ""}/>')
    def person(cx,cy,l,c,r=24):
        o.append(f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="{c}"/>'); t(cx,cy+8,l,22,'#fff',700,'middle')
    W,H=1600,1705
    o.append(f'<image href="data:image/svg+xml;base64,{logo}" x="60" y="42" width="64" height="64"/>')
    t(142,72,'ทำงาน 3 คนใน place เดียวด้วย Xenon',34,w=700); t(142,102,'แก้ที่ไหนก็ได้ ทุกคนได้เหมือนกัน แล้วใครก็ commit ขึ้น GitHub ได้',19,'#5d5870')
    # ---- 1 overview
    t(60,165,'1  ใครต่อกับอะไร',24,w=700)
    xs=[60,570,1080]
    for x,l,c in zip(xs,'ABC',(A,B,C)):
        box(x,190,460,150); person(x+44,234,l,c)
        t(x+84,229,f'เครื่องของ {l}',20,w=700); t(x+84,254,'เปิด xenon serve และ plugin ไว้',16,'#5d5870')
        for i,(n,s) in enumerate((('VS Code','ไฟล์สคริปต์'),('Roblox Studio','Team Create'))):
            box(x+20+i*215,276,205,50,'#f6f4fb','#e2deee',10); t(x+122+i*215,297,n,15,w=700,a='middle'); t(x+122+i*215,317,s,14,'#5d5870',a='middle')
    box(400,430,800,92,'#eaf2fb',P,16,2)
    t(800,468,'place เดียวของทีม (Team Create)',22,P,700,'middle'); t(800,498,'สคริปต์ โมเดล UI และแมพ อยู่ที่นี่ที่เดียว',17,a='middle')
    line('M290 346 C290 400 440 390 500 424',P,True); line('M800 346 V424',P,True); line('M1310 346 C1310 400 1160 390 1100 424',P,True)
    t(816,392,'สคริปต์ซิงค์สองทาง ไม่กี่วินาที',16,P,600)
    # ---- 2 day
    T=600
    t(60,T-15,'2  ตัวอย่างหนึ่งวันทำงาน',24,w=700)
    lanes=[('A',A),('B',B),('C',C),('place',P),('GitHub',G)]
    ly=[T+95+i*140 for i in range(5)]
    top=T+15; 
    box(60,top,1480,745,'#fff','#d8d4e3',16)
    cols=[(190,'10:00','B แก้โค้ดร้านค้า'),(460,'10:20','A วางแมพใน Studio'),(730,'11:00','A commit'),(1000,'11:30','C แก้ร้านค้าต่อ'),(1270,'11:35','C commit')]
    cw=230
    for i,(x,h,s) in enumerate(cols):
        if i%2==0: o.append(f'<rect x="{x}" y="{top+1}" width="{255 if i==4 else 270}" height="743" fill="#faf9fd"/>')
        t(x+cw/2+5,top+30,h,15,'#5d5870',600,'middle')
        t(x+cw/2+5,top+54,s,18,w=700,a='middle')
    for (n,c),y in zip(lanes,ly):
        cy=y+42
        if len(n)==1: person(118,cy,n,c)
        else:
            box(74,cy-22,96,44,c,c,10); t(122,cy+6,n,17,'#fff',700,'middle')
        o.append(f'<line x1="180" y1="{cy}" x2="1530" y2="{cy}" stroke="#e6e2f0" stroke-width="2"/>')
    def card(col,lane,l1,l2,c,strong=False):
        x=cols[col][0]+10;y=ly[lane]
        box(x,y+8,cw-10,68,c if strong else '#fff',c,12,2)
        f='#fff' if strong else '#24212e'
        o.append(f'<text x="{x+(cw-10)/2}" y="{y+37}" font-size="{16}" fill="{f}" font-weight="700" text-anchor="middle">{tr(l1, lang)}</text>')
        t(x+(cw-10)/2,y+61,l2,15,f if strong else '#5d5870',a='middle')
    def v(col,a,b,c,dx=0,dash=False):
        x=cols[col][0]+cw/2+5+dx
        ya,yb=(ly[a]+78,ly[b]+3) if b>a else (ly[a]+6,ly[b]+81)
        line(f'M{x} {ya} V{yb}',c,dash=dash,w=2.5)
    # col0: B -> place -> A,C
    card(0,1,'แก้ shop.luau','ใน VS Code แล้วกดบันทึก',B,True)
    card(0,0,'ได้ไฟล์ใหม่เอง','ไม่ต้องกดอะไร',A); card(0,2,'ได้ไฟล์ใหม่เอง','ไม่ต้องกดอะไร',C); card(0,3,'สคริปต์อัปเดต','ทุกคนเห็นใน Studio',P)
    # route B->place on far left side, place->A and C
    def side(col,a,b,c,off,right=False):
        x0=cols[col][0]; e=x0+ (cw if right else 10); s=e+(off if right else -off)
        ya=ly[a]+42;yb=ly[b]+42
        line(f'M{e+(2 if right else -2)} {ya} H{s} V{yb} H{e+(7 if right else -7)}',c,w=2.5)
    side(0,1,3,B,13); v(0,3,2,P); side(0,3,0,P,13,True)
    # col1
    card(1,0,'วางแมพ ตกแต่ง UI','ใน Studio ตามปกติ',A,True); card(1,3,'แมพอัปเดต','ผ่าน Team Create',P); side(1,0,3,A,13)
    card(1,1,'เห็นแมพใน Studio','ไม่ลงเป็นไฟล์',B); card(1,2,'เห็นแมพใน Studio','ไม่ลงเป็นไฟล์',C); v(1,3,2,P); side(1,3,1,P,13,True)
    # col2
    card(2,0,'xenon commit "ร้านค้า"','รวมโค้ดที่ B แก้ไปด้วย',A,True); card(2,4,'commit ที่ 1','ชื่อ A',G,True); v(2,0,4,A)
    # col3
    card(3,2,'แก้ shop.luau ต่อ','บรรทัดเดียวกันก็ได้',C,True); card(3,3,'สคริปต์อัปเดต','ทุกคนเห็นใน Studio',P); v(3,2,3,C)
    card(3,0,'ได้ไฟล์ใหม่เอง','ไม่ต้องกดอะไร',A); card(3,1,'ได้ไฟล์ใหม่เอง','ไม่ต้องกดอะไร',B); side(3,3,0,P,13,True); side(3,3,1,P,13,True)
    # col4
    card(4,2,'xenon commit "ลดราคา"','ไม่ต้อง pull ก่อน',C,True); card(4,4,'commit ที่ 2','ชื่อ C ต่อจากของ A',G,True); v(4,2,4,C)
    line(f'M{cols[2][0]+cw+4} {ly[4]+42} H{cols[4][0]+4}',G,w=2.5)
    # ---- 3 rules
    R=1425
    t(60,R-10,'3  จำแค่นี้พอ',24,w=700)
    cards=[('ทำแบบนี้','#0f8a6d','#edf8f4',['เริ่มงาน: xenon serve แล้วกด Connect','แก้โค้ดใน VS Code หรือ Studio ก็ได้','จบงาน: xenon commit "ทำอะไรไป"']),
    ('ถ้าเจอแบบนี้','#a65a00','#fff6e8',['CONFLICT: กดแถวสีแดง แล้วเลือก','Use Studio หรือ Use my file','commit หยุด: ทำตามที่มันบอก']),
    ('อย่าทำแบบนี้','#b3261e','#fdeeed',['git pull ตอนเชื่อมต่ออยู่','สลับ branch ตอนเชื่อมต่ออยู่','เปิด Drafts Mode ใน Studio'])]
    for i,(h,c,bg,ls) in enumerate(cards):
        x=60+i*500; box(x,R+12,480,178,bg,c,16,1.5); t(x+26,R+50,h,21,c,700)
        for j,s in enumerate(ls):
            if not (i==1 and j==1): o.append(f'<circle cx="{x+32}" cy="{R+80+j*34}" r="4" fill="{c}"/>')
            t(x+48,R+86+j*34,s,18)
    t(60,1670,'ไฟล์ .json .toml และ Wally ไม่ส่งผ่าน place แต่ส่งกันผ่าน GitHub เครื่องอื่นได้ของใหม่ตอนรัน xenon commit',17,'#5d5870')
    mk=''.join(f'<marker id="m{c[1:]}" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="{c}"/></marker>' for c in (A,B,C,P,G))
    css = ''.join(
        '@font-face{font-family:"Noto Sans Thai";font-weight:%s;src:url(data:font/woff2;base64,%s);unicode-range:%s}' % (w, b64(FONT % (r, w)), RANGES[r])
        for r in RANGES for w in (400, 600, 700)
    )
    return f'''<meta charset="utf-8"><style>{css} body{{margin:0;background:#f3f1f9}} text{{font-family:"Noto Sans Thai",sans-serif}}</style>
<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><defs>{mk}</defs>{"".join(o)}</svg>'''


SHOT = """const { chromium } = require('playwright');
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1600, height: 1705 }, deviceScaleFactor: 2 });
  await page.goto('file://' + process.argv[1]);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: process.argv[2] });
  await browser.close();
})()"""

for lang in ('th', 'en'):
    with tempfile.TemporaryDirectory() as tmp:
        with open(tmp + '/page.html', 'w') as f:
            f.write(page(lang))
        subprocess.run(['node', '-e', SHOT, tmp + '/page.html', tmp + '/shot.png'], check=True)
        target = f'{ROOT}/website/public/workflow-{lang}.png'
        Image.open(tmp + '/shot.png').convert('RGB').quantize(256, dither=0).save(target, optimize=True)
        print(target, os.path.getsize(target) // 1024, 'KB')
