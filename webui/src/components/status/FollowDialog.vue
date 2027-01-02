<template>
  <el-dialog
    v-model="visible"
    :title="t('status.follow.dialog_title')"
    width="90%"
    :close-on-click-modal="false"
    :append-to-body="true"
    :destroy-on-close="true"
    :z-index="2001"
    class="follow-dialog"
    modal-class="follow-dialog-modal"
  >
    <div class="follow-dialog-content">
      <div class="follow-row">
        <img :src="authorAvatar" alt="GitHub 头像" class="follow-avatar" />
        <div class="follow-row-body">
          <span class="follow-row-label">{{ t('status.follow.account') }}</span>
          <span class="follow-row-value">{{ AUTHOR_GITHUB }}</span>
        </div>
      </div>

      <div class="follow-row">
        <div class="follow-row-icon gradient-icon-4">
          <svg viewBox="0 0 24 24" role="img" width="20" height="20" aria-hidden="true">
            <path :d="siGithub.path" fill="currentColor" />
          </svg>
        </div>
        <div class="follow-row-body">
          <span class="follow-row-label">{{ t('status.follow.repository') }}</span>
          <button class="repo-link" type="button" @click="openExternalUrl(repositoryUrl)">
            <span class="brand-logo github-logo" aria-hidden="true">
              <svg viewBox="0 0 24 24" role="img">
                <path :d="siGithub.path" fill="currentColor" />
              </svg>
            </span>
            <span class="repo-link-text">
              <span>{{ t('status.follow.repository_action_primary') }}</span>
              <span>{{ t('status.follow.repository_action_secondary') }}</span>
            </span>
          </button>
        </div>
      </div>
    </div>

    <template #footer>
      <button type="button" class="dialog-cancel-btn" @click="visible = false">
        {{ t('common.close') }}
      </button>
    </template>
  </el-dialog>
</template>

<script setup lang="ts">
import { computed } from 'vue'
import { siGithub } from 'simple-icons'
import { AUTHOR_GITHUB, REPOSITORY_URL } from '../../constants/contact'
import authorAvatar from '../../assets/ikun-xrh.jpg'
import { useI18n } from '../../utils/i18n'
import { execCommand } from '../../utils/ksu'

const props = defineProps<{ modelValue: boolean }>()

const emit = defineEmits<{ 'update:modelValue': [boolean] }>()

const { t } = useI18n()

const visible = computed({
  get: () => props.modelValue,
  set: (val: boolean) => emit('update:modelValue', val),
})

const repositoryUrl = REPOSITORY_URL

function escapeShellArg(value: string) {
  return value.replace(/'/g, `'\\''`)
}

async function openExternalUrl(url: string, fallbackUrl: string = url) {
  try {
    await execCommand(
      `am start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d '${escapeShellArg(url)}' >/dev/null 2>&1`
    )
  } catch {
    window.open(fallbackUrl, '_blank', 'noopener,noreferrer')
  } finally {
    visible.value = false
  }
}
</script>

<style scoped>
.dialog-cancel-btn {
  padding: 0.5rem 1.25rem;
  border-radius: 0.5rem;
  border: 1px solid var(--border);
  background: transparent;
  color: var(--text);
  font-size: 0.875rem;
  cursor: pointer;
  -webkit-tap-highlight-color: transparent;
  user-select: none;
  -webkit-user-select: none;
}

.dialog-cancel-btn:active {
  transform: scale(0.97);
  opacity: 0.85;
}

.follow-dialog-content {
  display: flex;
  flex-direction: column;
  gap: 0.875rem;
}

.follow-row {
  display: flex;
  align-items: flex-start;
  gap: 0.875rem;
  padding: 1rem;
  background: var(--background);
  border-radius: 0.875rem;
}

.follow-row-icon {
  display: flex;
  align-items: center;
  justify-content: center;
  width: 40px;
  height: 40px;
  border-radius: 12px;
  flex-shrink: 0;
}

.gradient-icon-4 {
  background: linear-gradient(135deg, #64e9f5 0%, #9ff3fa 100%);
  color: white;
  box-shadow: 0 4px 12px rgba(168, 85, 247, 0.3);
}

.follow-row-body {
  display: flex;
  flex-direction: column;
  gap: 0.35rem;
  min-width: 0;
  flex: 1;
}

.follow-row-label {
  font-size: 0.875rem;
  color: var(--text-secondary);
}

.follow-row-value {
  font-size: 1rem;
  font-weight: 600;
  color: var(--text);
  word-break: break-word;
}

.follow-avatar {
  width: 48px;
  height: 48px;
  border-radius: 14px;
  object-fit: cover;
  flex-shrink: 0;
  display: block;
  box-shadow: 0 4px 12px rgba(14, 165, 233, 0.25);
}

.repo-link {
  display: inline-flex;
  align-items: center;
  gap: 0.45rem;
  width: fit-content;
  padding: 0.6rem 0.85rem;
  border-radius: 0.75rem;
  border: none;
  background: rgba(14, 165, 233, 0.12);
  color: var(--primary);
  font-size: 0.95rem;
  line-height: 1.5;
  text-decoration: none;
  word-break: break-all;
  cursor: pointer;
}

.repo-link-text {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  line-height: 1.35;
}

.brand-logo {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 1rem;
  height: 1rem;
  flex-shrink: 0;
}

.brand-logo svg {
  width: 100%;
  height: 100%;
}

.github-logo {
  color: currentColor;
}

@media (max-width: 520px) {
  .repo-link {
    width: 100%;
    justify-content: center;
  }

  .repo-link-text {
    align-items: center;
  }
}
</style>

<style>
.follow-dialog .el-dialog {
  background: rgba(255, 255, 255, 0.15) !important;
  backdrop-filter: blur(40px) saturate(150%) brightness(1.1);
  border: 1px solid rgba(255, 255, 255, 0.4);
  box-shadow: 0 8px 32px rgba(0, 0, 0, 0.15);
}

.follow-dialog-modal {
  backdrop-filter: blur(12px) saturate(120%) !important;
  background-color: rgba(0, 0, 0, 0.25) !important;
}

@media (prefers-color-scheme: dark) {
  .follow-dialog .el-dialog {
    background: rgba(20, 20, 20, 0.6) !important;
    backdrop-filter: blur(40px) saturate(150%) brightness(0.9);
    border: 1px solid rgba(255, 255, 255, 0.15);
    box-shadow: 0 8px 32px rgba(0, 0, 0, 0.5);
  }

  .follow-dialog-modal {
    backdrop-filter: blur(12px) saturate(120%) !important;
    background-color: rgba(0, 0, 0, 0.4) !important;
  }
}
</style>
