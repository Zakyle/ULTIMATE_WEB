<template>
  <AdaptiveSheet
    :show="show"
    title="替换文件"
    primary-text="替换"
    :primary-disabled="!picked"
    :busy="replacing"
    wide
    round
    position="bottom"
    :style="{ height: '88%' }"
    :close-on-click-overlay="!replacing"
    @update:show="emit('update:show', $event)"
    @primary="submit()"
  >
    <div class="replace-source">
      <van-nav-bar v-if="!desktopUi" title="替换文件" left-text="取消" @click-left="close" />
      <div class="replace-source__content">
        <p class="replace-source__hint">
          记录不变（评分、标签、清单、进度都留着），只换成新的文件。原来的文件不会删除，也不会再被同步进来。
        </p>

        <div v-if="parts.length > 1" class="replace-source__parts" role="radiogroup" aria-label="替换哪一部分">
          <button
            v-for="part in partOptions"
            :key="part.index"
            type="button"
            role="radio"
            class="replace-source__row"
            :class="{ 'is-on': part.index === episode }"
            :aria-checked="part.index === episode"
            @click="episode = part.index"
          >
            <span class="replace-source__name">{{ part.label }}</span>
          </button>
        </div>
        <div v-else-if="parts.length" class="replace-source__current">
          <span>现在的文件{{ parts[0].exists ? '' : '（已经不在了）' }}</span>
          <strong :title="parts[0].path">{{ parts[0].path }}</strong>
        </div>

        <div class="replace-source__bar">
          <button
            type="button"
            class="replace-source__up"
            :disabled="parent === null || browsing"
            @click="open(parent)"
          >上一级</button>
          <span class="replace-source__field" :class="{ 'f-textbox': desktopUi }">
            <input
              v-model="pathText"
              type="text"
              spellcheck="false"
              autocomplete="off"
              aria-label="电脑上的路径"
              placeholder="电脑上的路径，可以直接粘贴"
              @keydown.enter.stop.prevent="openTyped"
            >
          </span>
          <button type="button" class="replace-source__go" :disabled="browsing" @click="openTyped">打开</button>
        </div>

        <div class="replace-source__list" :aria-busy="browsing">
          <button
            v-if="folder && canPickFolder"
            type="button"
            class="replace-source__row replace-source__row--folder"
            :class="{ 'is-on': picked === folder }"
            @click="picked = folder"
          >
            <span class="replace-source__name">用当前这个文件夹</span>
            <span class="replace-source__meta">{{ folderHint }}</span>
          </button>
          <button v-for="dir in dirs" :key="dir.path" type="button" class="replace-source__row" @click="open(dir.path)">
            <span class="replace-source__name">{{ dir.name }}</span>
            <span class="replace-source__meta">文件夹 ›</span>
          </button>
          <button
            v-for="file in files"
            :key="file.path"
            type="button"
            class="replace-source__row"
            :class="{ 'is-on': picked === file.path }"
            @click="picked = file.path"
          >
            <span class="replace-source__name">{{ file.name }}</span>
            <span class="replace-source__meta">{{ formatSize(file.size) }} · {{ file.modified }}</span>
          </button>
          <p v-if="error" class="replace-source__empty">{{ error }}</p>
          <p v-else-if="!browsing && !dirs.length && !files.length" class="replace-source__empty">
            {{ contentType === 'video' ? '这里没有视频文件' : '这里没有子文件夹和压缩包' }}
          </p>
          <p v-if="truncated" class="replace-source__empty">东西太多，只列出了前面的；可以直接粘贴完整路径。</p>
        </div>

        <div v-if="askPassword" class="replace-source__bar">
          <span class="replace-source__field" :class="{ 'f-textbox': desktopUi }">
            <input
              v-model="password"
              type="text"
              autocomplete="off"
              aria-label="压缩包密码"
              :placeholder="askPassword"
              @keydown.enter.stop.prevent="submit()"
            >
          </span>
        </div>
        <div v-if="picked" class="replace-source__current">
          <span>换成</span>
          <strong :title="picked">{{ picked }}</strong>
        </div>
        <van-button
          v-if="!desktopUi"
          type="primary"
          block
          class="replace-source__submit"
          :disabled="!picked"
          :loading="replacing"
          @click="submit()"
        >
          替换
        </van-button>
      </div>
    </div>
  </AdaptiveSheet>
</template>

<script setup>
/**
 * 详情页「更多 → 替换文件」：在电脑的文件夹里选一个新文件（漫画也可以选文件夹），记录不动，只换来源。
 * 换好后 emit('replaced', result)，页面自己重新加载；去掉了重复条目时广播 MISSING_CLEANED_EVENT，列表跟着刷新。
 */
import { computed, ref, watch } from 'vue'
import AdaptiveSheet from '@/components/common/AdaptiveSheet.vue'
import { desktopUi } from '@/desktop/desktopUi'
// 只为了 .f-textbox 的样式
import '@/desktop/ui/FTextBox.vue'
import { localLibraryApi, MISSING_CLEANED_EVENT } from '@/api/localLibrary'
import { showConfirmDialog, showFailToast, showSuccessToast } from '@/composables/vantFeedback'

const props = defineProps({
  show: { type: Boolean, default: false },
  /** 'comic' | 'video' */
  contentType: { type: String, required: true },
  itemId: { type: String, default: '' }
})
const emit = defineEmits(['update:show', 'replaced'])

const parts = ref([])
/** 0：全部 */
const episode = ref(0)
const folder = ref('')
const parent = ref(null)
const pathText = ref('')
const dirs = ref([])
const files = ref([])
const truncated = ref(false)
const picked = ref('')
const browsing = ref(false)
const replacing = ref(false)
const error = ref('')
const password = ref('')
const askPassword = ref('')

const partOptions = computed(() => [
  { index: 0, label: `全部 ${parts.value.length} 个分P` },
  ...parts.value.map(part => ({ index: part.index, label: `只换 P${part.index} ${part.name}${part.exists ? '' : '（已经不在了）'}` }))
])
const canPickFolder = computed(() => props.contentType === 'comic' || files.value.length > 0)
const folderHint = computed(() => (props.contentType === 'video'
  ? `${files.value.length} 个视频，按文件名排成分P`
  : '里面的图片和压缩包都算这一本'))

watch(() => props.show, (visible) => { if (visible) void start() })
watch(picked, () => {
  password.value = ''
  askPassword.value = ''
})

async function start() {
  parts.value = []
  episode.value = 0
  picked.value = ''
  let from = ''
  try {
    const { data } = await localLibraryApi.getSource(props.contentType, props.itemId)
    parts.value = data.parts || []
    from = data.start_dir || ''
  } catch (reason) {
    showFailToast(reason?.message || '读取当前文件失败')
    close()
    return
  }
  await open(from)
}

let opening = 0

async function open(path) {
  const turn = ++opening
  browsing.value = true
  error.value = ''
  try {
    const { data } = await localLibraryApi.browse(props.contentType, path || '')
    if (turn !== opening) return
    folder.value = data.path
    pathText.value = data.path
    parent.value = data.parent
    dirs.value = data.dirs
    files.value = data.files
    truncated.value = data.truncated
    picked.value = ''
  } catch (reason) {
    if (turn === opening) error.value = reason?.message || '打不开这个文件夹'
  } finally {
    if (turn === opening) browsing.value = false
  }
}

/** 粘贴的可能是文件夹，也可能直接是文件 */
async function openTyped() {
  const typed = pathText.value.trim().replace(/^["']|["']$/g, '')
  if (/\.[a-z0-9]{2,5}$/i.test(typed)) {
    const slash = Math.max(typed.lastIndexOf('\\'), typed.lastIndexOf('/'))
    const name = typed.slice(slash + 1).toLowerCase()
    if (slash > 0) {
      const dir = typed.slice(0, slash)
      await open(dir.endsWith(':') ? `${dir}\\` : dir)
      const file = files.value.find(item => item.name.toLowerCase() === name)
      if (file) {
        picked.value = file.path
        return
      }
    }
  }
  await open(typed)
}

async function submit(confirm = false) {
  if (!picked.value || replacing.value) return
  replacing.value = true
  let result
  try {
    const response = await localLibraryApi.replaceSource({
      contentType: props.contentType,
      id: props.itemId,
      path: picked.value,
      episodeIndex: episode.value,
      password: password.value,
      confirm
    })
    result = response.data
  } catch (reason) {
    showFailToast(reason?.message || '替换失败')
    return
  } finally {
    replacing.value = false
  }
  if (result.password_required) {
    askPassword.value = result.password_required.message
    return
  }
  if (result.duplicates?.length) {
    const lines = result.duplicates.map(item => (item.keeps_parts
      ? `「${item.title}」去掉这个分P`
      : `「${item.title}」从库里去掉（文件不动）`))
    try {
      await showConfirmDialog({
        title: '这个文件已经在库里了',
        message: `继续的话归到当前这一条：\n${lines.join('\n')}`,
        messageAlign: 'left',
        confirmButtonText: '继续替换'
      })
    } catch {
      return
    }
    await submit(true)
    return
  }
  close()
  showSuccessToast(props.contentType === 'comic' ? `已替换，共 ${result.pages} 页` : '已替换')
  if (result.removed_ids?.length) {
    window.dispatchEvent(new CustomEvent(MISSING_CLEANED_EVENT, { detail: { contentType: props.contentType, result } }))
  }
  emit('replaced', result)
}

function formatSize(bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB']
  let value = Number(bytes) || 0
  let unit = 0
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024
    unit += 1
  }
  return `${value >= 100 || unit < 2 ? Math.round(value) : value.toFixed(1)} ${units[unit]}`
}

function close() {
  emit('update:show', false)
}
</script>

<style scoped>
.replace-source {
  height: 100%;
  display: flex;
  flex-direction: column;
  text-align: left;
}

.replace-source__content {
  flex: 1;
  min-height: 0;
  display: flex;
  flex-direction: column;
  gap: 12px;
  padding: 16px;
}

.adaptive-sheet .replace-source__content { padding: 0; }

.replace-source__hint,
.replace-source__empty {
  margin: 0;
  color: var(--text-tertiary);
  font-size: 13px;
  line-height: 1.6;
}

.replace-source__empty { padding: 16px 4px; text-align: center; }

.replace-source__current {
  display: flex;
  gap: 10px;
  align-items: baseline;
  font-size: 13px;
}

.replace-source__current span { flex-shrink: 0; color: var(--text-tertiary); }
.replace-source__current strong { min-width: 0; font-weight: 600; color: var(--text-primary); overflow-wrap: anywhere; }

.replace-source__parts,
.replace-source__list {
  display: grid;
  align-content: start;
  gap: 6px;
  overflow-y: auto;
}

.replace-source__parts { max-height: 26%; flex-shrink: 0; }
.replace-source__list { flex: 1; min-height: 120px; }
.replace-source__list[aria-busy='true'] { opacity: 0.55; }
.adaptive-sheet .replace-source__parts { max-height: 150px; }
.adaptive-sheet .replace-source__list { flex: none; height: min(320px, 38vh); }

.replace-source__bar { display: flex; gap: 8px; }

.replace-source__field { flex: 1; min-width: 0; }

.replace-source__field:not(.f-textbox) input {
  width: 100%;
  box-sizing: border-box;
  padding: 0 12px;
  height: 38px;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-1);
  color: var(--text-primary);
  /* 小于 16px 时 iOS 点输入框会把整页放大 */
  font: inherit;
  font-size: 16px;
  outline: none;
}

.replace-source__field:not(.f-textbox) input:focus {
  border-color: var(--brand-500);
  box-shadow: none;
}

.replace-source__up,
.replace-source__go,
.replace-source__row {
  appearance: none;
  border: 1px solid var(--border-soft);
  border-radius: var(--radius-md);
  background: var(--surface-1);
  color: var(--text-primary);
  font: inherit;
  cursor: pointer;
}

.replace-source__up,
.replace-source__go { padding: 0 12px; display: inline-flex; align-items: center; flex-shrink: 0; }
.replace-source__up:disabled,
.replace-source__go:disabled { opacity: 0.45; cursor: default; }

.replace-source__row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  min-height: 42px;
  padding: 8px 12px;
  text-align: left;
}

.replace-source__row:hover { border-color: var(--accent, var(--van-primary-color)); }
.replace-source__row.is-on {
  border-color: var(--accent, var(--van-primary-color));
  box-shadow: inset 0 0 0 1px var(--accent, var(--van-primary-color));
}

.replace-source__name { min-width: 0; overflow-wrap: anywhere; }
.replace-source__row--folder .replace-source__name { font-weight: 600; }
.replace-source__meta { flex-shrink: 0; color: var(--text-tertiary); font-size: 12px; }
.replace-source__submit { flex-shrink: 0; }
</style>