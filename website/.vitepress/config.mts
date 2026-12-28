import { defineConfig } from 'vitepress'

// english at /, thai at /th/. a page needs the same path in both.
const pages = {
  en: { base: '', start: 'Getting started', plugin: 'The plugin', team: 'Team mode', files: 'Files and Wally', safety: 'Safety rules', help: 'Troubleshooting', commands: 'Commands', guide: 'Guide', reference: 'Reference' },
  th: { base: '/th', start: 'เริ่มต้นใช้งาน', plugin: 'หน้าต่าง plugin', team: 'โหมดทีม', files: 'ไฟล์และ Wally', safety: 'กฎความปลอดภัย', help: 'แก้ปัญหา', commands: 'คำสั่งทั้งหมด', guide: 'คู่มือ', reference: 'อ้างอิง' },
}

function theme(t: typeof pages.en) {
  return {
    nav: [
      { text: t.guide, link: `${t.base}/guide/getting-started`, activeMatch: '/guide/' },
      { text: t.commands, link: `${t.base}/reference/commands` },
    ],
    sidebar: [
      {
        text: t.guide,
        items: [
          { text: t.start, link: `${t.base}/guide/getting-started` },
          { text: t.plugin, link: `${t.base}/guide/plugin` },
          { text: t.team, link: `${t.base}/guide/team` },
          { text: t.files, link: `${t.base}/guide/files` },
        ],
      },
      {
        text: t.reference,
        items: [
          { text: t.commands, link: `${t.base}/reference/commands` },
          { text: t.safety, link: `${t.base}/reference/safety` },
          { text: t.help, link: `${t.base}/reference/troubleshooting` },
        ],
      },
    ],
  }
}

// thai has no spaces between words: split with the browser's own dictionary so search finds them
function words(text: string): string[] {
  const out: string[] = []
  for (const part of new Intl.Segmenter('th', { granularity: 'word' }).segment(text)) {
    if (part.isWordLike) out.push(part.segment)
  }
  return out
}

export default defineConfig({
  title: 'Xenon',
  description: 'Safe file sync for Roblox Studio',
  base: '/xenon/', // https://iam9pasa.github.io/xenon/
  cleanUrls: true,
  srcExclude: ['README.md'],
  head: [['link', { rel: 'icon', type: 'image/svg+xml', href: '/xenon/icon.svg' }]],
  locales: {
    root: { label: 'English', lang: 'en', themeConfig: theme(pages.en) },
    th: {
      label: 'ไทย',
      lang: 'th',
      description: 'ซิงค์ไฟล์กับ Roblox Studio อย่างปลอดภัย',
      themeConfig: {
        ...theme(pages.th),
        outline: { label: 'ในหน้านี้' },
        docFooter: { prev: 'หน้าก่อน', next: 'หน้าถัดไป' },
        editLink: { pattern: 'https://github.com/IAM9PASA/xenon/edit/main/website/:path', text: 'แก้หน้านี้บน GitHub' },
        darkModeSwitchLabel: 'โหมดสี',
        sidebarMenuLabel: 'เมนู',
        returnToTopLabel: 'กลับขึ้นบน',
        langMenuLabel: 'เปลี่ยนภาษา',
      },
    },
  },
  themeConfig: {
    logo: '/icon.svg',
    socialLinks: [{ icon: 'github', link: 'https://github.com/IAM9PASA/xenon' }],
    editLink: { pattern: 'https://github.com/IAM9PASA/xenon/edit/main/website/:path', text: 'Edit this page on GitHub' },
    search: {
      provider: 'local',
      options: {
        // every word must match; no typo matching, it turns short thai words into other words
        miniSearch: { options: { tokenize: words }, searchOptions: { fuzzy: false, combineWith: 'AND' } },
        locales: {
          th: {
            translations: {
              button: { buttonText: 'ค้นหา', buttonAriaLabel: 'ค้นหา' },
              modal: { noResultsText: 'ไม่พบ', resetButtonTitle: 'ล้าง', footer: { selectText: 'เลือก', navigateText: 'เลื่อน', closeText: 'ปิด' } },
            },
          },
        },
      },
    },
  },
  markdown: {
    config(md) {
      // ```mermaid blocks are drawn in the browser (theme/Mermaid.vue)
      const fence = md.renderer.rules.fence!
      md.renderer.rules.fence = (tokens, i, ...rest) =>
        tokens[i].info.trim() === 'mermaid'
          ? `<Mermaid code="${encodeURIComponent(tokens[i].content)}" />`
          : fence(tokens, i, ...rest)

      // short code like --port stays on one line, long code may break anywhere (phones)
      const inline = md.renderer.rules.code_inline!
      md.renderer.rules.code_inline = (tokens, i, ...rest) => {
        tokens[i].attrJoin('class', tokens[i].content.length <= 14 ? 'short' : 'long')
        return inline(tokens, i, ...rest)
      }
    },
  },
})
