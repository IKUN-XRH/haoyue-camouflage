<template>
  <div class="shield-page">
    <iframe
      ref="frameRef"
      class="shield-frame"
      src="./unified.html?embed=1"
      title="星盾控制台"
      scrolling="no"
      @load="syncHeight"
    ></iframe>
  </div>
</template>

<script setup lang="ts">
import { onMounted, onUnmounted, ref } from 'vue'

interface ShellExecResult {
  errno: number
  stdout: string
  stderr: string
}

const frameRef = ref<HTMLIFrameElement | null>(null)
let heightTimer: number | null = null

function normalizeExecOptions(options: unknown): string {
  if (typeof options === 'string') {
    try {
      const parsed = JSON.parse(options)
      return parsed && typeof parsed === 'object' ? options : '{}'
    } catch {
      return '{}'
    }
  }
  if (options && typeof options === 'object') return JSON.stringify(options)
  return '{}'
}

function execInTop(cmd: string, options?: unknown): Promise<ShellExecResult> {
  return new Promise((resolve, reject) => {
    const ksu = (window as unknown as {
      ksu?: { exec?: Function; getPackagesInfo?: (json: string) => string }
    }).ksu
    if (!ksu || typeof ksu.exec !== 'function') {
      reject(new Error('当前环境不是 KernelSU WebUI'))
      return
    }
    const w = window as unknown as Record<string, unknown>
    const id = `__dfshield_${Date.now()}_${Math.random().toString(36).slice(2)}`
    w[id] = (errno: number, stdout: string, stderr: string) => {
      delete w[id]
      resolve({ errno: errno | 0, stdout: stdout || '', stderr: stderr || '' })
    }
    try {
      ksu.exec(cmd, normalizeExecOptions(options), id)
    } catch (err) {
      delete w[id]
      reject(err)
    }
  })
}

// KeyMint 面板需要同步的 getPackagesInfo；在顶层调用 KSU 的同一接口后把 JSON 原样返回。
function getPackagesInTop(packagesJson: string): string {
  const ksu = (window as unknown as {
    ksu?: { getPackagesInfo?: (json: string) => string }
  }).ksu
  if (!ksu || typeof ksu.getPackagesInfo !== 'function') return '[]'
  try {
    const input = typeof packagesJson === 'string' ? packagesJson : JSON.stringify(packagesJson)
    const result = ksu.getPackagesInfo(input)
    return typeof result === 'string' ? result : JSON.stringify(result)
  } catch {
    return '[]'
  }
}

// 星盾控制台在 iframe 中运行；KSU 的 exec 回调只会在顶层 window 执行，
// 因此由 Vue 顶层页面注册回调并通过该桥把结果返回给 iframe。
;(window as unknown as Record<string, unknown>).__dfConsoleExec = execInTop
;(window as unknown as Record<string, unknown>).__dfConsoleGetPackages = getPackagesInTop

function syncHeight() {
  const frame = frameRef.value
  if (!frame) return
  try {
    const doc = frame.contentDocument
    if (!doc) return
    // 不能用 documentElement.scrollHeight：它会被 iframe 当前视口高度撑住，
    // 面板从长页面（如“应用”）切到短页面（如“设置”）时外框不会缩回，底部会出现大片空白。
    // 只按 body 的内容高度计算，才能增长也能收缩。
    const body = doc.body
    if (!body) return
    const height = Math.max(
      body.scrollHeight,
      body.offsetHeight,
      Math.ceil(body.getBoundingClientRect().height)
    )
    if (height > 0) {
      frame.style.height = `${Math.max(height, 420)}px`
    }
  } catch {
    // 跨域或页面正在切换时忽略，下一轮轮询继续
  }
}

onMounted(() => {
  syncHeight()
  heightTimer = window.setInterval(syncHeight, 300)
})

onUnmounted(() => {
  if (heightTimer !== null) {
    window.clearInterval(heightTimer)
    heightTimer = null
  }
  delete (window as unknown as Record<string, unknown>).__dfConsoleExec
  delete (window as unknown as Record<string, unknown>).__dfConsoleGetPackages
})
</script>

<style scoped>
.shield-page {
  width: 100%;
}

.shield-frame {
  display: block;
  width: 100%;
  min-height: calc(100dvh - 230px);
  border: 0;
  background: transparent;
}
</style>
