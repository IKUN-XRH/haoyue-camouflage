import { computed } from 'vue'
import { useI18n, type Locale } from './i18n'

// 反馈功能独立文案，避免改动主 i18n 大文件；zh 作为结构基准，en/tr 必须保持同键。
const zh = {
  entryTitle: '问题反馈',
  entryValue: '提交到 GitHub',
  entryDesc: '技术问题 · 请写清现象与复现步骤',
  settingsTitle: '帮助与反馈',
  settingsLabel: '问题反馈',
  settingsDesc: '提交到项目 GitHub Issues，作者可在 GitHub 收件箱收到通知',
  settingsBtn: '去反馈',
  title: '问题反馈',
  intro:
    '请尽量反馈技术问题：描述越具体（现象、复现步骤、报错信息），越方便定位和修改。提交后会打开项目 GitHub Issue 页面，确认发布后作者会在 GitHub 收件箱收到通知。',
  privacy:
    '请勿填写账号密码、联系方式等隐私信息；自动附带的环境信息不含账号、序列号等。提交 Issue 需要登录 GitHub 账号。',
  type: '问题类型',
  typeBug: '功能异常 / Bug',
  typeCompatibility: '兼容性问题',
  typeSuggestion: '功能建议',
  typeOther: '其他技术问题',
  fieldTitle: '问题标题',
  fieldTitlePh: '一句话概括问题，例如：切换设置后星盾控制台底部出现空白',
  fieldDesc: '问题描述',
  fieldDescPh: '请具体描述遇到的技术问题：在哪个页面、做了什么、出现了什么现象',
  fieldSteps: '复现步骤',
  fieldStepsPh: '1. 打开…\n2. 点击…\n3. 出现…',
  fieldExpected: '预期结果',
  fieldExpectedPh: '正常情况应该是什么样',
  fieldActual: '实际结果 / 报错信息',
  fieldActualPh: '实际发生了什么，或日志里的报错内容',
  fieldExtra: '补充信息（可选）',
  fieldExtraPh: '日志、截图说明等；可在提交 Issue 后追加图片',
  envLabel: '自动附带的环境信息',
  envModule: '模块版本',
  envDevice: '设备',
  envAndroid: 'Android',
  envWebView: 'WebView',
  envTime: '反馈时间',
  unknown: '未获取到',
  submit: '打开 GitHub 提交',
  copy: '复制反馈内容',
  close: '关闭',
  clear: '清空',
  opening: '正在打开 GitHub…',
  opened:
    '已打开 GitHub。请检查内容并点击 Submit new issue 提交；提交后作者会在 GitHub 收件箱收到通知。',
  clipboardOpened: '内容较长，已复制到剪贴板；已打开发起页面，请在正文粘贴后再提交。',
  copied: '已复制反馈内容，可粘贴到 GitHub Issue 中提交。',
  copyFailed: '复制失败，请长按选择文本手动复制。',
  openFailed: '未能打开 GitHub，请点击“复制反馈内容”后手动前往 GitHub 提交。',
  longHint:
    '当前内容较长：提交时会自动复制全文到剪贴板，并在 GitHub 页面填入简短说明；请把剪贴板内容粘贴到正文后再提交。',
  errorTitle: '请填写问题标题',
  errorDesc: '请尽量具体地描述问题（至少 8 个字）',
  errorSteps: '请填写复现步骤（至少 5 个字）',
  draftNote: '输入内容会自动保存在本机',
  clipboardBodyPrefix: '反馈内容较长，已复制到系统剪贴板。请在提交前把完整反馈内容粘贴到此处。\n\n',
}

export type FeedbackTexts = typeof zh

const en: FeedbackTexts = {
  entryTitle: 'Feedback',
  entryValue: 'Send to GitHub',
  entryDesc: 'Technical issues · Include symptoms and steps',
  settingsTitle: 'Help & Feedback',
  settingsLabel: 'Feedback',
  settingsDesc: 'Submits to project GitHub Issues; the author sees it in GitHub notifications',
  settingsBtn: 'Feedback',
  title: 'Feedback',
  intro:
    'Please focus on technical issues. The clearer you describe the symptoms, reproduction steps and errors, the easier it is to investigate and fix. Submitting opens the project GitHub Issue page; once posted, the author receives it in their GitHub inbox.',
  privacy:
    'Do not include passwords, contact details, or other private data. GitHub login is required to submit. Auto-attached environment info contains no account, contact details, or serial number.',
  type: 'Issue type',
  typeBug: 'Bug / malfunction',
  typeCompatibility: 'Compatibility',
  typeSuggestion: 'Feature request',
  typeOther: 'Other technical issue',
  fieldTitle: 'Issue title',
  fieldTitlePh: 'Summarize the issue in one sentence',
  fieldDesc: 'Description',
  fieldDescPh: 'Describe the technical issue: which page, what you did, and what happened',
  fieldSteps: 'Steps to reproduce',
  fieldStepsPh: '1. Open…\n2. Tap…\n3. See…',
  fieldExpected: 'Expected result',
  fieldExpectedPh: 'What should have happened',
  fieldActual: 'Actual result / error',
  fieldActualPh: 'What actually happened, or the error from the logs',
  fieldExtra: 'Additional info (optional)',
  fieldExtraPh: 'Logs, screenshot notes, etc. You can attach images after opening the issue',
  envLabel: 'Auto-attached environment',
  envModule: 'Module',
  envDevice: 'Device',
  envAndroid: 'Android',
  envWebView: 'WebView',
  envTime: 'Time',
  unknown: 'Unavailable',
  submit: 'Open GitHub to submit',
  copy: 'Copy feedback',
  close: 'Close',
  clear: 'Clear',
  opening: 'Opening GitHub…',
  opened:
    'GitHub opened. Check the content and click "Submit new issue"; the author will receive it in GitHub notifications.',
  clipboardOpened:
    'The feedback is long and was copied to the clipboard. Paste it into the issue body before submitting.',
  copied: 'Feedback copied; paste it into a GitHub Issue to submit.',
  copyFailed: 'Copy failed. Long-press to select the text and copy manually.',
  openFailed: 'Could not open GitHub. Tap "Copy feedback" and submit it on GitHub manually.',
  longHint:
    'The content is long: the full text will be copied to the clipboard and a short note will be prefilled on GitHub. Paste the copied text into the issue body before submitting.',
  errorTitle: 'Please enter an issue title',
  errorDesc: 'Please describe the issue in more detail (at least 8 characters)',
  errorSteps: 'Please enter the steps to reproduce (at least 5 characters)',
  draftNote: 'Your input is saved on this device automatically',
  clipboardBodyPrefix:
    'This feedback is long and has been copied to the system clipboard. Paste the full feedback here before submitting.\n\n',
}

const tr: FeedbackTexts = {
  entryTitle: 'Geri Bildirim',
  entryValue: "GitHub'a gönder",
  entryDesc: 'Teknik sorunlar · Belirti ve adımları yazın',
  settingsTitle: 'Yardım ve Geri Bildirim',
  settingsLabel: 'Geri Bildirim',
  settingsDesc: "Proje GitHub Issues'a gönderilir; yazar GitHub bildirimlerinde görür",
  settingsBtn: 'Geri bildirim',
  title: 'Geri Bildirim',
  intro:
    'Lütfen teknik sorunlara odaklanın. Belirtileri, yeniden üretme adımlarını ve hataları ne kadar net yazarsanız incelemek ve düzeltmek o kadar kolay olur. Gönderince proje GitHub Issue sayfası açılır; yayınladıktan sonra yazar GitHub gelen kutusunda bildirim alır.',
  privacy:
    'Şifre, iletişim bilgisi veya diğer gizli bilgileri yazmayın. Göndermek için GitHub hesabı gerekir. Otomatik eklenen ortam bilgilerinde hesap veya seri numarası yoktur.',
  type: 'Sorun türü',
  typeBug: 'Hata / arıza',
  typeCompatibility: 'Uyumluluk',
  typeSuggestion: 'Özellik isteği',
  typeOther: 'Diğer teknik sorun',
  fieldTitle: 'Sorun başlığı',
  fieldTitlePh: 'Sorunu tek cümleyle özetleyin',
  fieldDesc: 'Açıklama',
  fieldDescPh: 'Teknik sorunu anlatın: hangi sayfa, ne yaptınız, ne oldu',
  fieldSteps: 'Yeniden üretme adımları',
  fieldStepsPh: '1. Açın…\n2. Dokunun…\n3. Görün…',
  fieldExpected: 'Beklenen sonuç',
  fieldExpectedPh: 'Normalde ne olmalıydı',
  fieldActual: 'Gerçek sonuç / hata',
  fieldActualPh: 'Gerçekte ne oldu veya günlükteki hata',
  fieldExtra: 'Ek bilgi (isteğe bağlı)',
  fieldExtraPh:
    'Günlükler, ekran görüntüsü notları vb. Sorunu açtıktan sonra görsel ekleyebilirsiniz',
  envLabel: 'Otomatik eklenen ortam bilgisi',
  envModule: 'Modül',
  envDevice: 'Cihaz',
  envAndroid: 'Android',
  envWebView: 'WebView',
  envTime: 'Zaman',
  unknown: 'Alınamadı',
  submit: "GitHub'da aç ve gönder",
  copy: 'Geri bildirimi kopyala',
  close: 'Kapat',
  clear: 'Temizle',
  opening: 'GitHub açılıyor…',
  opened:
    "GitHub açıldı. İçeriği kontrol edip 'Submit new issue' düğmesine basın; yazar GitHub bildirimlerinde görür.",
  clipboardOpened: 'Geri bildirim uzun ve panoya kopyalandı. Sorun gövdesine yapıştırıp gönderin.',
  copied: 'Geri bildirim kopyalandı; GitHub Issue içine yapıştırarak gönderin.',
  copyFailed: 'Kopyalanamadı. Metni uzun basıp seçerek elle kopyalayın.',
  openFailed: "GitHub açılamadı. 'Geri bildirimi kopyala' düğmesine basıp GitHub'da elle gönderin.",
  longHint:
    'İçerik uzun: gönderirken tam metin panoya kopyalanır ve GitHub sayfasına kısa bir not yazılır. Göndermeden önce panodaki metni sorun gövdesine yapıştırın.',
  errorTitle: 'Lütfen sorun başlığı yazın',
  errorDesc: 'Lütfen sorunu daha ayrıntılı yazın (en az 8 karakter)',
  errorSteps: 'Lütfen yeniden üretme adımlarını yazın (en az 5 karakter)',
  draftNote: 'Girdikleriniz bu cihazda otomatik kaydedilir',
  clipboardBodyPrefix:
    'Bu geri bildirim uzun olduğu için sistem panosuna kopyalandı. Göndermeden önce tam geri bildirimi buraya yapıştırın.\n\n',
}

const feedbackTexts: Record<Locale, FeedbackTexts> = { zh, en, tr }

export function useFeedbackTexts() {
  const { locale } = useI18n()
  return computed<FeedbackTexts>(() => feedbackTexts[locale.value] ?? feedbackTexts.zh)
}
