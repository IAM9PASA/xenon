<script setup lang="ts">
import { onMounted, ref, useId, watch } from 'vue'
import { useData } from 'vitepress'

const props = defineProps<{ code: string }>()
const { isDark } = useData()
const id = 'm' + useId().replace(/[^a-zA-Z0-9]/g, '')
const svg = ref('')

async function draw() {
  const { default: mermaid } = await import('mermaid')
  await document.fonts.ready
  mermaid.initialize({ startOnLoad: false, theme: isDark.value ? 'dark' : 'neutral', fontFamily: getComputedStyle(document.body).fontFamily })
  svg.value = (await mermaid.render(id, decodeURIComponent(props.code))).svg
}

onMounted(draw)
watch(isDark, draw)
</script>

<template>
  <div class="mermaid-box" v-html="svg" />
</template>
