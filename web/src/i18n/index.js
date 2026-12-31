import { createI18n } from 'vue-i18n'
import zhCN from './locales/zh-CN'
import zhTW from './locales/zh-TW'

const SUPPORTED_LOCALES = ['zh-CN', 'zh-TW']

// 从localStorage获取语言偏好，默认简体中文。旧版本的 en-US 自动回退到简体。
const getLocale = () => {
  const saved = localStorage.getItem('locale')
  if (saved && SUPPORTED_LOCALES.includes(saved)) {
    return saved
  }
  return 'zh-CN'
}

const i18n = createI18n({
  legacy: false, // 使用Composition API
  locale: getLocale(),
  fallbackLocale: 'zh-CN',
  messages: {
    'zh-CN': zhCN,
    'zh-TW': zhTW
  },
  globalInjection: true // 注入$t到所有组件
})

// 切换语言并保存到localStorage
export function setLocale(locale) {
  if (SUPPORTED_LOCALES.includes(locale)) {
    i18n.global.locale.value = locale
    localStorage.setItem('locale', locale)
  }
}

// 获取当前语言
export function getLocaleValue() {
  return i18n.global.locale.value
}

export default i18n
