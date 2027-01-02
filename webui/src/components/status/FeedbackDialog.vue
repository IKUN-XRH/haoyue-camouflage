<template>
  <el-dialog
    v-model="visible"
    :title="tx.title"
    width="92%"
    :close-on-click-modal="false"
    :append-to-body="true"
    :destroy-on-close="true"
    :z-index="2001"
    class="feedback-dialog"
    modal-class="feedback-dialog-modal"
  >
    <div class="feedback-content">
      <div class="feedback-intro">
        <Info :size="18" class="feedback-intro-icon" />
        <p>{{ tx.intro }}</p>
      </div>
      <p class="feedback-privacy">{{ tx.privacy }}</p>

      <p v-if="error" class="feedback-error" role="alert">{{ error }}</p>

      <div class="feedback-types">
        <span class="feedback-label">{{ tx.type }}</span>
        <div class="type-pills" role="group" :aria-label="tx.type">
          <button
            v-for="opt in typeOptions"
            :key="opt.value"
            type="button"
            class="type-pill"
            :class="{ active: type === opt.value }"
            @click="selectType(opt.value)"
          >
            {{ opt.label }}
          </button>
        </div>
      </div>

      <label class="feedback-field" for="feedback-title">
        <span class="feedback-label">{{ tx.fieldTitle }} <em>*</em></span>
        <input
          id="feedback-title"
          v-model="title"
          class="feedback-input"
          type="text"
          maxlength="80"
          :placeholder="tx.fieldTitlePh"
          @input="onEdit"
        />
      </label>

      <label class="feedback-field" for="feedback-desc">
        <span class="feedback-label">{{ tx.fieldDesc }} <em>*</em></span>
        <textarea
          id="feedback-desc"
          v-model="description"
          class="feedback-input feedback-textarea"
          rows="3"
          maxlength="600"
          :placeholder="tx.fieldDescPh"
          @input="onEdit"
        ></textarea>
      </label>

      <label class="feedback-field" for="feedback-steps">
        <span class="feedback-label">{{ tx.fieldSteps }} <em>*</em></span>
        <textarea
          id="feedback-steps"
          v-model="steps"
          class="feedback-input feedback-textarea"
          rows="3"
          maxlength="600"
          :placeholder="tx.fieldStepsPh"
          @input="onEdit"
        ></textarea>
      </label>

      <div class="feedback-row">
        <label class="feedback-field" for="feedback-expected">
          <span class="feedback-label">{{ tx.fieldExpected }}</span>
          <textarea
            id="feedback-expected"
            v-model="expected"
            class="feedback-input feedback-textarea"
            rows="2"
            maxlength="300"
            :placeholder="tx.fieldExpectedPh"
            @input="onEdit"
          ></textarea>
        </label>
        <label class="feedback-field" for="feedback-actual">
          <span class="feedback-label">{{ tx.fieldActual }}</span>
          <textarea
            id="feedback-actual"
            v-model="actual"
            class="feedback-input feedback-textarea"
            rows="2"
            maxlength="300"
            :placeholder="tx.fieldActualPh"
            @input="onEdit"
          ></textarea>
        </label>
      </div>

      <label class="feedback-field" for="feedback-extra">
        <span class="feedback-label">{{ tx.fieldExtra }}</span>
        <textarea
          id="feedback-extra"
          v-model="extra"
          class="feedback-input feedback-textarea"
          rows="2"
          maxlength="300"
          :placeholder="tx.fieldExtraPh"
          @input="onEdit"
        ></textarea>
      </label>

      <div class="feedback-env">
        <div class="feedback-env-head">
          <span>{{ tx.envLabel }}</span>
          <span class="feedback-draft-note">{{ tx.draftNote }}</span>
        </div>
        <div class="feedback-env-grid">
          <div class="feedback-env-row">
            <span>{{ tx.envModule }}</span
            ><b>{{ env.module }}</b>
          </div>
          <div class="feedback-env-row">
            <span>{{ tx.envDevice }}</span
            ><b>{{ env.device }}</b>
          </div>
          <div class="feedback-env-row">
            <span>{{ tx.envAndroid }}</span
            ><b>{{ env.android }}</b>
          </div>
          <div class="feedback-env-row">
            <span>{{ tx.envWebView }}</span
            ><b>{{ env.webview }}</b>
          </div>
          <div class="feedback-env-row">
            <span>{{ tx.envTime }}</span
            ><b>{{ env.time }}</b>
          </div>
        </div>
      </div>

      <p v-if="isLong" class="feedback-hint">{{ tx.longHint }}</p>
      <p
        v-if="resultMessage"
        ref="resultRef"
        class="feedback-result"
        :class="{ 'is-error': resultFailed }"
        role="status"
      >
        {{ resultMessage }}
      </p>
    </div>

    <template #footer>
      <div class="feedback-footer">
        <button
          type="button"
          class="feedback-btn feedback-btn--ghost"
          :disabled="opening"
          @click="clearForm"
        >
          {{ tx.clear }}
        </button>
        <div class="feedback-footer-right">
          <button type="button" class="feedback-btn feedback-btn--ghost" @click="visible = false">
            {{ tx.close }}
          </button>
          <button
            type="button"
            class="feedback-btn feedback-btn--ghost"
            :disabled="opening"
            @click="copyFeedback"
          >
            <Copy :size="15" /> {{ tx.copy }}
          </button>
          <button
            type="button"
            class="feedback-btn feedback-btn--primary"
            :disabled="opening"
            @click="submit"
          >
            <Send :size="15" /> {{ opening ? tx.opening : tx.submit }}
          </button>
        </div>
      </div>
    </template>
  </el-dialog>
</template>

<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, reactive, ref, watch } from 'vue'
import { Copy, Info, Send } from '@lucide/vue'
import { useConfigStore } from '../../stores/config'
import { useFeedbackTexts } from '../../utils/feedbackI18n'
import { useI18n } from '../../utils/i18n'
import { REPOSITORY_URL } from '../../constants/contact'
import { execCommand } from '../../utils/ksu'

type IssueType = 'bug' | 'compatibility' | 'suggestion' | 'other'

const props = defineProps<{ modelValue: boolean }>()
const emit = defineEmits<{ 'update:modelValue': [boolean] }>()

const configStore = useConfigStore()
const { locale } = useI18n()
const tx = useFeedbackTexts()

const visible = computed({
  get: () => props.modelValue,
  set: (val: boolean) => emit('update:modelValue', val),
})

const DRAFT_KEY = 'device_spoof_feedback_draft_v1'
const MAX_PREFILL_URL_LENGTH = 6500
const TYPE_PREFIX: Record<IssueType, string> = {
  bug: 'Bug',
  compatibility: 'Compat',
  suggestion: 'Feature',
  other: 'Feedback',
}

const type = ref<IssueType>('bug')
const title = ref('')
const description = ref('')
const steps = ref('')
const expected = ref('')
const actual = ref('')
const extra = ref('')
const error = ref('')
const resultMessage = ref('')
const resultFailed = ref(false)
const resultRef = ref<HTMLElement | null>(null)
const opening = ref(false)

const env = reactive({
  module: '--',
  device: '--',
  android: '--',
  webview: '--',
  time: '--',
})

const typeOptions = computed(() => [
  { value: 'bug' as const, label: tx.value.typeBug },
  { value: 'compatibility' as const, label: tx.value.typeCompatibility },
  { value: 'suggestion' as const, label: tx.value.typeSuggestion },
  { value: 'other' as const, label: tx.value.typeOther },
])

const typeLabel = computed(
  () => typeOptions.value.find((opt) => opt.value === type.value)?.label ?? ''
)

const envBlock = computed(() => {
  const t = tx.value
  return [
    `- ${t.envModule}: ${env.module}`,
    `- ${t.envDevice}: ${env.device}`,
    `- ${t.envAndroid}: ${env.android}`,
    `- ${t.envWebView}: ${env.webview}`,
    `- ${t.envTime}: ${env.time}`,
  ].join('\n')
})

const issueTitle = computed(() => `[${TYPE_PREFIX[type.value]}] ${title.value.trim()}`)

const issueBody = computed(() => {
  const t = tx.value
  const parts = [
    `### ${t.type}\n${typeLabel.value}`,
    `### ${t.fieldDesc}\n${description.value.trim()}`,
  ]
  if (steps.value.trim()) parts.push(`### ${t.fieldSteps}\n${steps.value.trim()}`)
  if (expected.value.trim()) parts.push(`### ${t.fieldExpected}\n${expected.value.trim()}`)
  if (actual.value.trim()) parts.push(`### ${t.fieldActual}\n${actual.value.trim()}`)
  if (extra.value.trim()) parts.push(`### ${t.fieldExtra}\n${extra.value.trim()}`)
  parts.push(`### ${t.envLabel}\n${envBlock.value}`)
  return parts.join('\n\n')
})

const issuesNewUrl = `${REPOSITORY_URL}/issues/new`

const fullIssueUrl = computed(
  () =>
    `${issuesNewUrl}?title=${encodeURIComponent(issueTitle.value)}&body=${encodeURIComponent(issueBody.value)}`
)
const isLong = computed(() => fullIssueUrl.value.length > MAX_PREFILL_URL_LENGTH)

const submissionUrl = computed(() => {
  if (!isLong.value) return fullIssueUrl.value
  const shortBody = `${tx.value.clipboardBodyPrefix}${envBlock.value}`
  return `${issuesNewUrl}?title=${encodeURIComponent(issueTitle.value)}&body=${encodeURIComponent(shortBody)}`
})

function formatTime() {
  try {
    return new Intl.DateTimeFormat(locale.value === 'zh' ? 'zh-CN' : locale.value, {
      dateStyle: 'medium',
      timeStyle: 'short',
    }).format(new Date())
  } catch {
    return new Date().toLocaleString()
  }
}

function parseUserAgent() {
  const ua = navigator.userAgent || ''
  const android = ua.match(/Android\s+([\d.]+)/i)?.[1]
  const device = ua.match(/Android[^;]*;\s*([^;)]+?)(?:\s+Build\/|\s*\))/i)?.[1]
  const chrome = ua.match(/Chrome\/([\d.]+)/i)?.[1]
  return {
    android: android ? `Android ${android}` : tx.value.unknown,
    device: device?.trim() || tx.value.unknown,
    webview: chrome ? `Chrome ${chrome}` : tx.value.unknown,
  }
}

let envPromise: Promise<void> | null = null

async function loadEnv() {
  const ua = parseUserAgent()
  env.module = configStore.moduleVersion || tx.value.unknown
  env.device = ua.device
  env.android = ua.android
  env.webview = ua.webview
  env.time = formatTime()
  try {
    // 仅收集机型/系统/WebView 等排障必需信息；不读取账号、邮箱、序列号。
    const out = await execCommand(
      'getprop ro.product.manufacturer; getprop ro.product.model; getprop ro.build.version.release; getprop ro.build.version.sdk'
    )
    const [maker, model, release, sdk] = out.split('\n').map((line) => line.trim())
    if (maker || model) env.device = [maker, model].filter(Boolean).join(' ')
    if (release) env.android = sdk ? `${release} (SDK ${sdk})` : release
  } catch {
    // 非 KernelSU WebUI 或 getprop 不可用时保留 UA 解析结果
  }
  env.time = formatTime()
}

function ensureEnv() {
  if (!envPromise) envPromise = loadEnv()
  return envPromise
}

ensureEnv()

function escapeShellArg(value: string) {
  return value.replace(/'/g, `'\\''`)
}

async function launchUrl(url: string) {
  try {
    await execCommand(
      `am start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d '${escapeShellArg(url)}' >/dev/null 2>&1`
    )
    return true
  } catch {
    try {
      window.open(url, '_blank', 'noopener,noreferrer')
      return true
    } catch {
      return false
    }
  }
}

async function copyText(text: string) {
  try {
    if (navigator.clipboard && window.isSecureContext) {
      await navigator.clipboard.writeText(text)
      return true
    }
  } catch {
    // 继续尝试 execCommand 兜底
  }
  try {
    const area = document.createElement('textarea')
    area.value = text
    area.setAttribute('readonly', '')
    area.style.position = 'fixed'
    area.style.top = '-1000px'
    area.style.opacity = '0'
    document.body.appendChild(area)
    area.focus()
    area.select()
    area.setSelectionRange(0, text.length)
    const ok = document.execCommand('copy')
    document.body.removeChild(area)
    return ok
  } catch {
    return false
  }
}

function onEdit() {
  error.value = ''
  resultMessage.value = ''
  resultFailed.value = false
}

function selectType(value: IssueType) {
  onEdit()
  type.value = value
}

function fail(message: string, id: string) {
  error.value = message
  resultMessage.value = ''
  resultFailed.value = false
  const el = document.getElementById(id)
  if (el) {
    el.scrollIntoView({ block: 'center', behavior: 'smooth' })
    ;(el as HTMLInputElement).focus({ preventScroll: true })
  }
}

async function showResult(message: string, failed = false) {
  resultMessage.value = message
  resultFailed.value = failed
  await nextTick()
  resultRef.value?.scrollIntoView({ block: 'nearest', behavior: 'smooth' })
}
async function submit() {
  if (opening.value) return
  if (!title.value.trim()) {
    fail(tx.value.errorTitle, 'feedback-title')
    return
  }
  if (description.value.trim().length < 8) {
    fail(tx.value.errorDesc, 'feedback-desc')
    return
  }
  if (steps.value.trim().length < 5) {
    fail(tx.value.errorSteps, 'feedback-steps')
    return
  }

  opening.value = true
  error.value = ''
  resultMessage.value = ''
  resultFailed.value = false
  try {
    await ensureEnv()
    env.time = formatTime()
    if (configStore.moduleVersion) env.module = configStore.moduleVersion
    const long = isLong.value
    let copied = false
    if (long) copied = await copyText(issueBody.value)
    const opened = await launchUrl(submissionUrl.value)
    if (!opened) {
      await showResult(tx.value.openFailed, true)
      return
    }
    if (long) {
      await showResult(
        copied ? tx.value.clipboardOpened : `${tx.value.opened} ${tx.value.copyFailed}`,
        !copied
      )
    } else {
      await showResult(tx.value.opened)
    }
  } finally {
    opening.value = false
  }
}

async function copyFeedback() {
  const ok = await copyText(issueBody.value)
  error.value = ''
  await showResult(ok ? tx.value.copied : tx.value.copyFailed, !ok)
}

function applyDraft() {
  try {
    const raw = localStorage.getItem(DRAFT_KEY)
    if (!raw) return
    const draft = JSON.parse(raw) as Partial<Record<string, string>>
    if (['bug', 'compatibility', 'suggestion', 'other'].includes(draft.type || '')) {
      type.value = draft.type as IssueType
    }
    title.value = draft.title || ''
    description.value = draft.description || ''
    steps.value = draft.steps || ''
    expected.value = draft.expected || ''
    actual.value = draft.actual || ''
    extra.value = draft.extra || ''
  } catch {
    // 本地草稿损坏时忽略，不影响提交
  }
}

let draftTimer: ReturnType<typeof setTimeout> | null = null

function saveDraft() {
  try {
    localStorage.setItem(
      DRAFT_KEY,
      JSON.stringify({
        type: type.value,
        title: title.value,
        description: description.value,
        steps: steps.value,
        expected: expected.value,
        actual: actual.value,
        extra: extra.value,
      })
    )
  } catch {
    // localStorage 不可用时忽略
  }
}

function scheduleDraftSave() {
  if (draftTimer) clearTimeout(draftTimer)
  draftTimer = setTimeout(saveDraft, 250)
}

function clearForm() {
  type.value = 'bug'
  title.value = ''
  description.value = ''
  steps.value = ''
  expected.value = ''
  actual.value = ''
  extra.value = ''
  error.value = ''
  resultMessage.value = ''
  resultFailed.value = false
  try {
    localStorage.removeItem(DRAFT_KEY)
  } catch {
    // ignore
  }
}

applyDraft()

watch([type, title, description, steps, expected, actual, extra], scheduleDraftSave)

onBeforeUnmount(() => {
  if (draftTimer) clearTimeout(draftTimer)
  saveDraft()
})
</script>

<style scoped>
.feedback-content {
  display: flex;
  flex-direction: column;
  gap: 0.85rem;
  max-height: 68vh;
  overflow-y: auto;
  padding: 2px;
  -webkit-overflow-scrolling: touch;
}

.feedback-intro {
  display: flex;
  align-items: flex-start;
  gap: 0.55rem;
  padding: 0.75rem 0.85rem;
  border: 1px solid rgba(53, 184, 203, 0.28);
  border-radius: 0.75rem;
  background: rgba(53, 184, 203, 0.1);
}

.feedback-intro-icon {
  flex-shrink: 0;
  margin-top: 2px;
  color: var(--primary);
}

.feedback-intro p {
  font-size: 0.88rem;
  line-height: 1.55;
  color: var(--text);
}

.feedback-privacy {
  margin: 0 0.15rem;
  font-size: 0.78rem;
  line-height: 1.55;
  color: var(--text-secondary);
}

.feedback-error,
.feedback-result {
  padding: 0.6rem 0.75rem;
  border-radius: 0.65rem;
  font-size: 0.84rem;
  line-height: 1.5;
}

.feedback-error {
  color: #ffb4b4;
  background: rgba(239, 68, 68, 0.14);
  border: 1px solid rgba(239, 68, 68, 0.35);
}

.feedback-result {
  color: var(--text);
  background: rgba(48, 209, 88, 0.12);
  border: 1px solid rgba(48, 209, 88, 0.3);
}

.feedback-result.is-error {
  color: #ffd0a6;
  background: rgba(255, 176, 32, 0.13);
  border-color: rgba(255, 176, 32, 0.35);
}

.feedback-types {
  display: flex;
  flex-direction: column;
  gap: 0.45rem;
}

.feedback-label {
  display: inline-flex;
  align-items: center;
  gap: 0.25rem;
  font-size: 0.86rem;
  font-weight: 600;
  color: var(--text);
}

.feedback-label em {
  color: #ffb020;
  font-style: normal;
}

.type-pills {
  display: flex;
  flex-wrap: wrap;
  gap: 0.45rem;
}

.type-pill {
  padding: 0.42rem 0.8rem;
  border: 1px solid var(--border);
  border-radius: 999px;
  background: var(--background);
  color: var(--text-secondary);
  font-size: 0.8rem;
  line-height: 1.3;
  cursor: pointer;
  -webkit-tap-highlight-color: transparent;
}

.type-pill.active {
  border-color: var(--primary);
  background: var(--primary);
  color: #fff;
  font-weight: 600;
}

.feedback-field {
  display: flex;
  flex-direction: column;
  gap: 0.4rem;
  min-width: 0;
}

.feedback-input {
  width: 100%;
  border: 1px solid var(--border);
  border-radius: 0.65rem;
  background: var(--background);
  color: var(--text);
  padding: 0.62rem 0.72rem;
  font-family: inherit;
  font-size: 0.88rem;
  line-height: 1.5;
  outline: none;
  transition:
    border-color 0.18s ease,
    box-shadow 0.18s ease;
}

.feedback-input::placeholder {
  color: var(--text-secondary);
  opacity: 0.72;
}

.feedback-input:focus {
  border-color: var(--primary);
  box-shadow: 0 0 0 2px rgba(53, 184, 203, 0.16);
}

.feedback-textarea {
  resize: vertical;
  min-height: 3.2rem;
}

.feedback-row {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 0.75rem;
}

.feedback-env {
  padding: 0.7rem 0.8rem;
  border: 1px solid var(--border);
  border-radius: 0.75rem;
  background: rgba(53, 184, 203, 0.06);
}

.feedback-env-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.5rem;
  flex-wrap: wrap;
  margin-bottom: 0.45rem;
  font-size: 0.8rem;
  font-weight: 600;
  color: var(--text);
}

.feedback-draft-note {
  font-size: 0.7rem;
  font-weight: 400;
  color: var(--text-secondary);
}

.feedback-env-grid {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 0.28rem 1rem;
}

.feedback-env-row {
  display: flex;
  gap: 0.4rem;
  min-width: 0;
  font-size: 0.74rem;
  line-height: 1.45;
}

.feedback-env-row span {
  flex-shrink: 0;
  color: var(--text-secondary);
}

.feedback-env-row b {
  color: var(--text);
  font-weight: 500;
  overflow-wrap: anywhere;
}

.feedback-hint {
  font-size: 0.78rem;
  line-height: 1.5;
  color: #ffd08a;
  padding: 0 0.15rem;
}

.feedback-footer {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.5rem;
  flex-wrap: wrap;
}

.feedback-footer-right {
  display: flex;
  align-items: center;
  gap: 0.5rem;
  flex-wrap: wrap;
  justify-content: flex-end;
  margin-left: auto;
}

.feedback-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 0.35rem;
  min-height: 2.3rem;
  padding: 0 0.9rem;
  border: 1px solid var(--border);
  border-radius: 0.65rem;
  background: transparent;
  color: var(--text);
  font-family: inherit;
  font-size: 0.82rem;
  line-height: 1.3;
  cursor: pointer;
  -webkit-tap-highlight-color: transparent;
}

.feedback-btn:active {
  transform: scale(0.98);
}

.feedback-btn:disabled {
  opacity: 0.55;
  cursor: default;
}

.feedback-btn--primary {
  border-color: var(--primary);
  background: var(--primary);
  color: #fff;
  font-weight: 600;
}

.feedback-btn--ghost {
  background: var(--background);
}

@media (max-width: 700px) {
  .feedback-row,
  .feedback-env-grid {
    grid-template-columns: 1fr;
  }

  .feedback-footer {
    align-items: stretch;
  }

  .feedback-footer-right {
    width: 100%;
  }

  .feedback-footer-right .feedback-btn {
    flex: 1 1 auto;
  }
}
</style>

<style>
.feedback-dialog {
  max-width: 860px;
}

.feedback-dialog .el-dialog {
  background: var(--card-bg) !important;
  border: 1px solid var(--border);
  border-radius: 20px !important;
  box-shadow: 0 18px 50px rgba(0, 0, 0, 0.35);
}

.feedback-dialog .el-dialog__header {
  padding: 18px 20px 8px;
  margin-right: 0;
}

.feedback-dialog .el-dialog__title {
  color: var(--text);
  font-size: 1.15rem;
  font-weight: 700;
}

.feedback-dialog .el-dialog__headerbtn {
  top: 10px;
  right: 10px;
  width: 36px;
  height: 36px;
}

.feedback-dialog .el-dialog__headerbtn .el-dialog__close {
  color: var(--text-secondary);
  font-size: 20px;
}

.feedback-dialog .el-dialog__body {
  padding: 6px 20px 4px;
  color: var(--text);
}

.feedback-dialog .el-dialog__footer {
  padding: 12px 20px 18px;
}

.feedback-dialog-modal {
  background-color: rgba(2, 8, 12, 0.55) !important;
  backdrop-filter: blur(6px);
}
</style>
