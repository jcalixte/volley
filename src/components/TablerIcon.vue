<!-- Tabler icons: pass the `d` of each path, copied from tabler.io/icons; `filled` for the filled set. -->
<script setup lang="ts">
defineProps<{ paths: string[]; filled?: boolean }>()
</script>

<template>
  <svg
    viewBox="0 0 24 24"
    :fill="filled ? 'currentColor' : 'none'"
    :stroke="filled ? 'none' : 'currentColor'"
    stroke-width="2"
    stroke-linecap="round"
    stroke-linejoin="round"
    aria-hidden="true"
  >
    <path v-for="d in paths" :key="d" :d="d" />
  </svg>
</template>
