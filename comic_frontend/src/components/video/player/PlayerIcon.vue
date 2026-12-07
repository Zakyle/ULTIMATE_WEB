<template>
  <svg
    viewBox="0 0 24 24"
    fill="none"
    stroke="currentColor"
    stroke-width="2"
    stroke-linecap="round"
    stroke-linejoin="round"
    aria-hidden="true"
    v-html="ICONS[name] || ''"
  />
</template>

<script setup>
// 播放器用到的线性图标（24×24，描边 2），风格对齐常见的移动端播放器
defineProps({ name: { type: String, required: true } })

const FILL = 'fill="currentColor" stroke="none"'
const ICONS = {
  play: `<path d="M7.5 4.8v14.4L19.5 12z" ${FILL}/>`,
  pause: `<rect x="6.5" y="5" width="3.8" height="14" rx="1.2" ${FILL}/><rect x="13.7" y="5" width="3.8" height="14" rx="1.2" ${FILL}/>`,
  prev: '<path d="M18 5.5 9 12l9 6.5z"/><path d="M6 5.5v13"/>',
  next: '<path d="M6 5.5 15 12l-9 6.5z"/><path d="M18 5.5v13"/>',
  back10: '<path d="M4.5 12a7.5 7.5 0 1 0 2.2-5.3"/><path d="M4 3.8v3.6h3.6"/>',
  fwd10: '<path d="M19.5 12a7.5 7.5 0 1 1-2.2-5.3"/><path d="M20 3.8v3.6h-3.6"/>',
  close: '<path d="M6 6l12 12M18 6 6 18"/>',
  arrowLeft: '<path d="M15 5l-7 7 7 7"/>',
  chevron: '<path d="M9.5 6l6 6-6 6"/>',
  cast: '<path d="M3 17.5a3.5 3.5 0 0 1 3.5 3.5"/><path d="M3 13.5A7.5 7.5 0 0 1 10.5 21"/><path d="M3 9.6V6a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-5"/><path d="M3 21h.01"/>',
  aspect: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M7 12.5V9h3.5M17 11.5V15h-3.5"/>',
  rotate: '<path d="M3.5 12a8.5 8.5 0 0 1 14.5-6"/><path d="M18.5 2.8V6.5h-3.7"/><path d="M20.5 12a8.5 8.5 0 0 1-14.5 6"/><path d="M5.5 21.2V17.5h3.7"/>',
  pip: `<rect x="2.5" y="4.5" width="19" height="15" rx="2.5"/><rect x="12" y="11.5" width="7" height="5.5" rx="1" ${FILL}/>`,
  camera: '<path d="M4 8.5A2.5 2.5 0 0 1 6.5 6h1.8l1.4-2h4.6l1.4 2h1.8A2.5 2.5 0 0 1 20 8.5v8a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 16.5z"/><circle cx="12" cy="12.5" r="3.2"/>',
  speed: '<path d="M4.2 17.5a9 9 0 1 1 15.6 0"/><path d="m12 13 4.5-4.5"/><circle cx="12" cy="13" r="1.4" fill="currentColor"/>',
  music: `<path d="M9 18V5.5l10-2v12" /><circle cx="6.5" cy="18" r="2.6" ${FILL}/><circle cx="16.5" cy="15.5" r="2.6" ${FILL}/>`,
  subtitle: '<rect x="3" y="5" width="18" height="14" rx="2.5"/><path d="M7 12h3M13 12h4M7 15.5h7M16.5 15.5H17"/>',
  more: `<circle cx="12" cy="12" r="9.5"/><circle cx="7.8" cy="12" r="1.3" ${FILL}/><circle cx="12" cy="12" r="1.3" ${FILL}/><circle cx="16.2" cy="12" r="1.3" ${FILL}/>`,
  lock: '<rect x="5" y="10.5" width="14" height="10" rx="2.5"/><path d="M8 10.5V8a4 4 0 0 1 8 0v2.5"/><path d="M12 14.5v2.5"/>',
  unlock: '<rect x="5" y="10.5" width="14" height="10" rx="2.5"/><path d="M8 10.5V8a4 4 0 0 1 7.6-1.7"/><path d="M12 14.5v2.5"/>',
  playlist: '<path d="M4 6h11M4 12h11M4 18h7"/><path d="M17 14.5v6l4.5-3z" fill="currentColor"/>',
  fullscreen: '<path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"/>',
  exitFullscreen: '<path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5"/>',
  mini: '<rect x="3" y="5" width="13" height="10" rx="2"/><path d="M13 19h6a2 2 0 0 0 2-2v-5"/><path d="M18 3.5l2.5 2.5M20.5 3.5 18 6"/>',
  volume: `<path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z" ${FILL}/><path d="M15.5 9a4 4 0 0 1 0 6"/><path d="M18.5 6.5a7.5 7.5 0 0 1 0 11"/>`,
  volumeLow: `<path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z" ${FILL}/><path d="M15.5 9a4 4 0 0 1 0 6"/>`,
  mute: `<path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z" ${FILL}/><path d="M16 9.5l5 5M21 9.5l-5 5"/>`,
  brightness: '<circle cx="12" cy="12" r="4"/><path d="M12 2.5v2M12 19.5v2M4.6 4.6 6 6M18 18l1.4 1.4M2.5 12h2M19.5 12h2M4.6 19.4 6 18M18 6l1.4-1.4"/>',
  forward: `<path d="M3.5 6v12l8-6z" ${FILL}/><path d="M12 6v12l8-6z" ${FILL}/>`,
  backward: `<path d="M20.5 6v12l-8-6z" ${FILL}/><path d="M12 6v12l-8-6z" ${FILL}/>`,
  info: '<circle cx="12" cy="12" r="9.5"/><path d="M12 11v5.5"/><path d="M12 7.6h.01"/>',
  loop: '<path d="M17 2.5 20.5 6 17 9.5"/><path d="M3.5 11V9.5A3.5 3.5 0 0 1 7 6h13.5"/><path d="M7 21.5 3.5 18 7 14.5"/><path d="M20.5 13v1.5a3.5 3.5 0 0 1-3.5 3.5H3.5"/>',
  loopOne: '<path d="M17 2.5 20.5 6 17 9.5"/><path d="M3.5 11V9.5A3.5 3.5 0 0 1 7 6h13.5"/><path d="M7 21.5 3.5 18 7 14.5"/><path d="M20.5 13v1.5a3.5 3.5 0 0 1-3.5 3.5H3.5"/><path d="M11 10.8l1.3-.8v4.2"/>',
  order: '<path d="M4 6h9M4 12h9M4 18h5"/><path d="M18 4.5v15"/><path d="M14.5 16 18 19.5 21.5 16"/>',
  playOnce: '<path d="M4 12h12"/><path d="M11.5 7.5 16 12l-4.5 4.5"/><path d="M20 5.5v13"/>',
  skip: '<path d="M4 6v12"/><path d="M8 6.5 15 12l-7 5.5z"/><path d="M19 6v12"/>',
  enhance: '<path d="M12 3l1.8 4.7L18.5 9.5l-4.7 1.8L12 16l-1.8-4.7L5.5 9.5l4.7-1.8z"/><path d="M18.5 15.5l.8 2 2 .8-2 .8-.8 2-.8-2-2-.8 2-.8z"/>',
  picture: '<rect x="3" y="4.5" width="18" height="15" rx="2.5"/><path d="M3.5 16.5 9 11l4 4 2.5-2.5 5 5"/><circle cx="15.5" cy="9" r="1.6"/>',
  timer: '<circle cx="12" cy="13" r="8"/><path d="M12 9v4.5l2.5 1.5"/><path d="M9.5 2.5h5"/>',
  settings: '<path d="M4 7h10M18 7h2M4 17h4M12 17h8"/><circle cx="16" cy="7" r="2.2"/><circle cx="10" cy="17" r="2.2"/>',
  check: '<path d="M5 12.5 10 17.5 19.5 7"/>',
  external: '<path d="M14 4h6v6"/><path d="M20 4l-9 9"/><path d="M18 14v4.5a1.5 1.5 0 0 1-1.5 1.5h-11A1.5 1.5 0 0 1 4 18.5v-11A1.5 1.5 0 0 1 5.5 6H10"/>',
  file: '<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5"/><path d="M9 13h6M9 17h4"/>'
}
</script>
