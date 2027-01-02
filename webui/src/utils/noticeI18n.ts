import { computed } from 'vue'
import { useI18n, type Locale } from './i18n'

// 主页开源公告独立三语文案；zh 为结构基准。
const zh = {
  aria: '免费开源与反馈提醒',
  badge: '免费开源 · 非盈利 · 请勿倒卖',
  text: '本模块由作者免费开源提供，从未授权任何付费售卖；如果你是花钱买到的，说明卖家并非作者，请认准 GitHub 官方仓库。欢迎使用与反馈。',
  source: '源码',
  feedback: '反馈问题',
}

export type NoticeTexts = typeof zh

const en: NoticeTexts = {
  aria: 'Open-source notice and feedback',
  badge: 'FREE & OPEN SOURCE · NON-PROFIT · NOT FOR SALE',
  text: 'Provided free and open source by the author; no paid resale is authorized. If you paid for it, the seller is not the author — use the official GitHub repository. Use and feedback are welcome.',
  source: 'Source',
  feedback: 'Feedback',
}

const tr: NoticeTexts = {
  aria: 'Açık kaynak ve geri bildirim notu',
  badge: 'ÜCRETSİZ VE AÇIK KAYNAK · KÂR AMAÇSIZ · SATILAMAZ',
  text: 'Yazar tarafından ücretsiz ve açık kaynak olarak sunulur; ücretli satışa izin verilmemiştir. Bunun için ödeme yaptıysanız satıcı yazar değildir — resmi GitHub deposunu kullanın. Kullanım ve geri bildirim memnuniyetle karşılanır.',
  source: 'Kaynak',
  feedback: 'Geri bildirim',
}

const noticeTexts: Record<Locale, NoticeTexts> = { zh, en, tr }

export function useOpenSourceTexts() {
  const { locale } = useI18n()
  return computed<NoticeTexts>(() => noticeTexts[locale.value] ?? noticeTexts.zh)
}
