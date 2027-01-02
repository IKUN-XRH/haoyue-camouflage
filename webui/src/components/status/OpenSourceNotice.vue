<template>
  <aside class="open-note" role="note" :aria-label="nt.aria">
    <span class="open-note__badge">
      <HeartHandshake :size="14" />
      {{ nt.badge }}
    </span>
    <p class="open-note__text">{{ nt.text }}</p>
    <span class="open-note__actions">
      <button type="button" class="open-note__link" @click="openSource">
        <Code2 :size="13" />
        {{ nt.source }}
        <ExternalLink :size="11" />
      </button>
      <button type="button" class="open-note__feedback" @click="emit('feedback')">
        <MessageSquareText :size="13" />
        {{ nt.feedback }}
      </button>
    </span>
  </aside>
</template>

<script setup lang="ts">
import { Code2, ExternalLink, HeartHandshake, MessageSquareText } from '@lucide/vue'
import { toast } from 'kernelsu-alt'
import { REPOSITORY_URL } from '../../constants/contact'
import { useOpenSourceTexts } from '../../utils/noticeI18n'
import { execCommand } from '../../utils/ksu'

const emit = defineEmits<{ feedback: [] }>()
const nt = useOpenSourceTexts()

function escapeShellArg(value: string) {
  return value.replace(/'/g, `'\\''`)
}

async function openSource() {
  try {
    await execCommand(
      `am start -a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d '${escapeShellArg(REPOSITORY_URL)}' >/dev/null 2>&1`
    )
  } catch {
    try {
      window.open(REPOSITORY_URL, '_blank', 'noopener,noreferrer')
    } catch {
      toast(nt.value.aria)
    }
  }
}
</script>

<style scoped>
.open-note {
  display: flex;
  align-items: center;
  gap: 0.6rem;
  flex-wrap: wrap;
  padding: 0.52rem 0.7rem 0.52rem 0.8rem;
  border: 1px solid var(--border);
  border-radius: 0.8rem;
  background: linear-gradient(
    100deg,
    rgba(255, 176, 32, 0.11),
    rgba(53, 184, 203, 0.07) 62%,
    rgba(53, 184, 203, 0.03)
  );
  box-shadow:
    inset 3px 0 0 rgba(255, 176, 32, 0.8),
    0 4px 14px var(--shadow);
}

.open-note__badge {
  display: inline-flex;
  align-items: center;
  gap: 0.3rem;
  flex-shrink: 0;
  color: #9a5b00;
  font-size: 0.73rem;
  font-weight: 700;
  line-height: 1.45;
  letter-spacing: 0.01em;
  white-space: nowrap;
}

:global(html.dark) .open-note__badge {
  color: #ffd28a;
}

.open-note__text {
  flex: 1 1 21rem;
  min-width: 0;
  color: var(--text);
  font-size: 0.73rem;
  line-height: 1.55;
  opacity: 0.78;
}

.open-note__actions {
  display: inline-flex;
  align-items: center;
  gap: 0.3rem;
  flex-shrink: 0;
  margin-left: auto;
}

.open-note__link {
  display: inline-flex;
  align-items: center;
  gap: 0.2rem;
  padding: 0.28rem 0.38rem;
  border: 0;
  background: transparent;
  color: var(--primary);
  font-family: inherit;
  font-size: 0.7rem;
  font-weight: 600;
  line-height: 1.35;
  cursor: pointer;
  -webkit-tap-highlight-color: transparent;
}

:global(html.dark) .open-note__link {
  color: #67d9e4;
}

.open-note__feedback {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 0.28rem;
  min-height: 1.85rem;
  padding: 0 0.62rem;
  border: 1px solid rgba(14, 138, 150, 0.3);
  border-radius: 0.55rem;
  background: rgba(14, 138, 150, 0.08);
  color: var(--primary);
  font-family: inherit;
  font-size: 0.72rem;
  font-weight: 600;
  line-height: 1.3;
  cursor: pointer;
  -webkit-tap-highlight-color: transparent;
  transition:
    transform 0.12s ease,
    background-color 0.12s ease;
}

:global(html.dark) .open-note__feedback {
  border-color: rgba(100, 233, 245, 0.27);
  background: rgba(53, 184, 203, 0.13);
  color: #7ce6f0;
}

.open-note__feedback:active,
.open-note__link:active {
  transform: scale(0.97);
}

@media (max-width: 760px) {
  .open-note {
    align-items: flex-start;
  }

  .open-note__text {
    flex-basis: 100%;
    order: 3;
  }

  .open-note__actions {
    margin-left: auto;
  }
}
</style>
