<script setup lang="ts">
import { onMounted, onUnmounted, ref, useId, watch } from 'vue'
import { useData } from 'vitepress'

const props = defineProps<{ code: string }>()
const { isDark } = useData()
const id = 'm' + useId().replace(/[^a-zA-Z0-9]/g, '')
const svg = ref('')

// on a phone a left-to-right chart shrinks until nobody can read it: draw it top-down there
let phone: MediaQueryList | undefined

async function draw() {
  const { default: mermaid } = await import('mermaid')
  await document.fonts.ready
  mermaid.initialize({ startOnLoad: false, theme: isDark.value ? 'dark' : 'neutral', fontFamily: getComputedStyle(document.body).fontFamily,
    flowchart: phone?.matches ? { nodeSpacing: 14, rankSpacing: 60, padding: 8 } : {},
  })
  const code = decodeURIComponent(props.code)
  svg.value = (await mermaid.render(id, phone?.matches ? code.replace(/^flowchart LR/, 'flowchart TB') : code)).svg
}

onMounted(() => {
  phone = matchMedia('(max-width: 640px)')
  phone.addEventListener('change', draw)
  draw()
})
onUnmounted(() => phone?.removeEventListener('change', draw))
watch(isDark, draw)
</script>

<template>
  <div class="mermaid-box" v-html="svg" />
</template>
