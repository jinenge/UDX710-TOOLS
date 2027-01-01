<script setup>
import { ref, provide, onMounted, onUnmounted, computed, watch, nextTick } from 'vue'
import { useI18n } from 'vue-i18n'
import SystemMonitor from './components/SystemMonitor.vue'
import NetworkManager from './components/NetworkManager.vue'
import JinenWifi from './components/JinenWifi.vue'
import AdvancedNetwork from './components/AdvancedNetwork.vue'
import SmsManager from './components/SmsManager.vue'
import TrafficStats from './components/TrafficStats.vue'
import BatteryManager from './components/BatteryManager.vue'
import SystemSettings from './components/SystemSettings.vue'
import SystemUpdate from './components/SystemUpdate.vue'
import ATDebug from './components/ATDebug.vue'
import WebTerminal from './components/WebTerminal.vue'
import UsbMode from './components/UsbMode.vue'
import ApnConfig from './components/ApnConfig.vue'
import PluginStore from './components/PluginStore.vue'
import NetworkInterface from './components/NetworkInterface.vue'
import RatholeManager from './components/RatholeManager.vue'
import IPv6Proxy from './components/IPv6Proxy.vue'
import GlobalToast from './components/GlobalToast.vue'
import GlobalConfirm from './components/GlobalConfirm.vue'
import UpdateNotification from './components/UpdateNotification.vue'
import SecuritySetup from './components/SecuritySetup.vue'
import ForgotPasswordModal from './components/ForgotPasswordModal.vue'
import { isLoggedIn, authGetStatus, clearAuthToken, authLogin, getSecurityStatus } from './composables/useApi'
import { useToast } from './composables/useToast'
import { startTraditionalConversion, stopTraditionalConversion } from './utils/traditional'
import { solarToLunar } from './utils/lunar'
import logoUrl from './assets/logo.png'

// i18n
const { t, locale } = useI18n()
const { success, error: showError } = useToast()

// 登录状态
const isAuthenticated = ref(false)
const authChecking = ref(true)
const showLoginModal = ref(false)

// 密保状态
const securitySet = ref(false)
const securityChecking = ref(true)

// 登录表单
const loginPassword = ref('')
const rememberPassword = ref(false)
const loggingIn = ref(false)
const showPassword = ref(false)
const showForgotModal = ref(false)

// 检查登录状态
async function checkAuthStatus() {
  authChecking.value = true
  try {
    // 先检查本地是否有token
    if (!isLoggedIn()) {
      isAuthenticated.value = false
      showLoginModal.value = true
      // 检查是否有保存的密码
      const savedPassword = localStorage.getItem('saved_password')
      if (savedPassword) {
        loginPassword.value = savedPassword
        rememberPassword.value = true
      }
      return
    }
    // 验证token是否有效
    const status = await authGetStatus()
    isAuthenticated.value = status.logged_in === true
    if (!isAuthenticated.value) {
      clearAuthToken()
      showLoginModal.value = true
      // 检查是否有保存的密码
      const savedPassword = localStorage.getItem('saved_password')
      if (savedPassword) {
        loginPassword.value = savedPassword
        rememberPassword.value = true
      }
    } else {
      // 登录成功后检查密保状态
      await checkSecurityStatus()
    }
  } catch (err) {
    console.error('Auth check error:', err)
    isAuthenticated.value = false
    clearAuthToken()
    showLoginModal.value = true
  } finally {
    authChecking.value = false
  }
}

// 检查密保状态
async function checkSecurityStatus() {
  securityChecking.value = true
  try {
    const res = await getSecurityStatus()
    securitySet.value = res.status === 'ok' && res.data?.is_set === true
  } catch (e) {
    console.error('Security check error:', e)
    securitySet.value = false
  } finally {
    securityChecking.value = false
  }
}

// 密保设置完成处理
function handleSecuritySetup() {
  securitySet.value = true
  success(t('security.setupSuccess'))
  fetchSystemInfo()
  startRefreshInterval()
}

// 处理登录
async function handleLogin() {
  if (!loginPassword.value) {
    showError(t('auth.enterPassword'))
    return
  }
  
  loggingIn.value = true
  try {
    const result = await authLogin(loginPassword.value)
    if (result.ok && result.data.token) {
      isAuthenticated.value = true
      showLoginModal.value = false
      window.dispatchEvent(new CustomEvent('auth-success'))
      success(t('auth.loginSuccess'))

      // 处理记住密码
      if (rememberPassword.value) {
        localStorage.setItem('saved_password', loginPassword.value)
      } else {
        localStorage.removeItem('saved_password')
      }
      
      // 登录成功后检查密保状态
      await checkSecurityStatus()
      if (securitySet.value) {
        fetchSystemInfo()
        startRefreshInterval()
      }
    } else {
      showError(result.data?.error || t('auth.wrongPassword'))
    }
  } catch (err) {
    showError(t('auth.loginFailed') + ': ' + err.message)
  } finally {
    loggingIn.value = false
  }
}

// 登录成功处理（兼容旧接口）
async function handleLoginSuccess() {
  isAuthenticated.value = true
  showLoginModal.value = false
  window.dispatchEvent(new CustomEvent('auth-success'))
  // 登录成功后检查密保状态
  await checkSecurityStatus()
  if (securitySet.value) {
    fetchSystemInfo()
    startRefreshInterval()
  }
}

// 登出处理
function handleLogout() {
  clearAuthToken()
  localStorage.removeItem('saved_password')
  isAuthenticated.value = false
  showLoginModal.value = true
  loginPassword.value = ''
  rememberPassword.value = false
  stopRefreshInterval()
}

// 密码重置成功处理
function handlePasswordResetSuccess() {
  showForgotModal.value = false
  showLoginModal.value = true
  loginPassword.value = 'admin'
}

// 跳转到更新页面
function handleGoUpdate() {
  activeMenu.value = 'update'
}

// 监听401事件
function handleAuthRequired() {
  isAuthenticated.value = false
  showLoginModal.value = true
}

// 语言菜单与切换：只保留简体中文、繁体中文
const langMenuOpen = ref(false)

function changeLocale(newLocale) {
  if (!['zh-CN', 'zh-TW'].includes(newLocale)) return
  locale.value = newLocale
  localStorage.setItem('locale', newLocale)
  langMenuOpen.value = false
}

watch(locale, (newLocale) => {
  if (newLocale === 'zh-TW') {
    startTraditionalConversion()
  } else {
    stopTraditionalConversion()
  }
}, { immediate: true })

// 当前激活的菜单
const activeMenu = ref('monitor')
const sidebarCollapsed = ref(false)
const validMenuIds = ref([])

// 移动端适配
const isMobile = ref(false)
const sidebarOpen = ref(false)

// 主题模式：true=深色(深夜模式), false=浅色(白天模式)
const isDark = ref(true)

// 初始化主题
function initTheme() {
  const saved = localStorage.getItem('theme')
  if (saved) {
    isDark.value = saved === 'dark'
  } else {
    // 默认深色模式（深夜模式）
    isDark.value = true
  }
  applyTheme()
}

// 应用主题到DOM
function applyTheme() {
  if (isDark.value) {
    document.documentElement.classList.add('dark')
  } else {
    document.documentElement.classList.remove('dark')
  }
}

// 切换主题
function toggleTheme() {
  isDark.value = !isDark.value
  localStorage.setItem('theme', isDark.value ? 'dark' : 'light')
  applyTheme()
}

// 提供主题状态给子组件
provide('isDark', isDark)

function checkMobile() {
  isMobile.value = window.innerWidth < 768
  if (isMobile.value) {
    sidebarCollapsed.value = true
    sidebarOpen.value = false
  }
}

// 滚动穿透处理
function lockBodyScroll(lock) {
  if (lock) {
    document.body.classList.add('body-lock')
  } else {
    document.body.classList.remove('body-lock')
  }
}

function toggleSidebar() {
  if (isMobile.value) {
    sidebarOpen.value = !sidebarOpen.value
    lockBodyScroll(sidebarOpen.value)
  } else {
    sidebarCollapsed.value = !sidebarCollapsed.value
  }
}

function handleMenuClick(menuId) {
  activeMenu.value = menuId
  if (isMobile.value) {
    sidebarOpen.value = false
    lockBodyScroll(false)
  }
}

// 顶部实时时钟：公历、星期、农历
const now = ref(new Date())
let clockTimer = null
const weekNames = ['星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六']
const clockTime = computed(() => {
  const d = now.value
  const pad = (n) => String(n).padStart(2, '0')
  return `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`
})
const clockDate = computed(() => {
  const d = now.value
  return `${d.getFullYear()}年${d.getMonth() + 1}月${d.getDate()}日`
})
const clockWeek = computed(() => weekNames[now.value.getDay()])
const lunarDate = computed(() => {
  const d = now.value
  try {
    return solarToLunar(d.getFullYear(), d.getMonth() + 1, d.getDate()).text
  } catch (err) {
    return '农历读取中'
  }
})

// 系统信息数据
const systemInfo = ref({})
const loading = ref(false)
const lastUpdate = ref('')

provide('systemInfo', systemInfo)
provide('loading', loading)

// 菜单配置 - 使用i18n key
const menuItems = [
  { id: 'monitor', labelKey: 'menu.monitor', icon: 'fa-tachometer-alt', color: 'from-blue-500 to-cyan-400' },
  { id: 'network', labelKey: 'menu.network', icon: 'fa-network-wired', color: 'from-purple-500 to-pink-400' },
  { id: 'jinenwifi', label: 'WiFi管理', labelKey: 'menu.jinenwifi', icon: 'fa-wifi', color: 'from-indigo-500 to-violet-500' },
  { id: 'netif', labelKey: 'menu.netif', icon: 'fa-ethernet', color: 'from-teal-500 to-cyan-400' },
  { id: 'apn', labelKey: 'menu.apn', icon: 'fa-globe', color: 'from-teal-500 to-cyan-400' },
  { id: 'advanced', labelKey: 'menu.advanced', icon: 'fa-tower-cell', color: 'from-cyan-500 to-blue-500' },
  { id: 'sms', labelKey: 'menu.sms', icon: 'fa-envelope', color: 'from-emerald-500 to-teal-400' },
  { id: 'traffic', labelKey: 'menu.traffic', icon: 'fa-chart-area', color: 'from-green-500 to-emerald-400' },
  { id: 'battery', labelKey: 'menu.battery', icon: 'fa-battery-half', color: 'from-yellow-500 to-amber-400' },
  { id: 'rathole', labelKey: 'menu.rathole', icon: 'fa-shield-alt', color: 'from-indigo-500 to-violet-400' },
  { id: 'ipv6proxy', labelKey: 'menu.ipv6proxy', icon: 'fa-network-wired', color: 'from-cyan-500 to-blue-400' },
  { id: 'update', labelKey: 'menu.update', icon: 'fa-cloud-download-alt', color: 'from-violet-500 to-purple-400' },
  { id: 'at', labelKey: 'menu.at', icon: 'fa-terminal', color: 'from-cyan-500 to-teal-400' },
  { id: 'terminal', labelKey: 'menu.terminal', icon: 'fa-desktop', color: 'from-slate-500 to-gray-400' },
  { id: 'usb', labelKey: 'menu.usb', icon: ['fab', 'usb'], color: 'from-purple-500 to-pink-400' },
  { id: 'plugins', labelKey: 'menu.plugins', icon: 'fa-puzzle-piece', color: 'from-violet-500 to-purple-400' },
  { id: 'settings', labelKey: 'menu.settings', icon: 'fa-sliders-h', color: 'from-orange-500 to-amber-400' }
]

validMenuIds.value = menuItems.map(item => item.id)
// 进恩哥版默认固定打开系统监控，不继承旧 hash，避免刷新后停在其他页面。
activeMenu.value = 'monitor'
window.history.replaceState(null, '', '#/monitor')

const navScrollRef = ref(null)
function scrollActiveNavIntoView() {
  nextTick(() => {
    const container = navScrollRef.value
    const active = container?.querySelector('.jinen-nav-item.is-active')
    if (!container || !active) return
    const targetLeft = active.offsetLeft - container.clientWidth / 2 + active.clientWidth / 2
    container.scrollTo({ left: Math.max(0, targetLeft), behavior: 'smooth' })
  })
}

watch(activeMenu, (menuId) => {
  const nextHash = `#/${menuId}`
  if (window.location.hash !== nextHash) {
    window.history.replaceState(null, '', nextHash)
  }
  scrollActiveNavIntoView()
})

// 获取系统信息
async function fetchSystemInfo() {
  if (!isAuthenticated.value) return
  loading.value = true
  try {
    const token = localStorage.getItem('auth_token')
    const headers = token ? { 'Authorization': `Bearer ${token}` } : {}
    const response = await fetch('/api/info', { headers })
    if (!response.ok) {
      if (response.status === 401) {
        // Token失效，触发重新登录
        isAuthenticated.value = false
        localStorage.removeItem('auth_token')
        return
      }
      throw new Error('获取失败')
    }
    systemInfo.value = await response.json()
    lastUpdate.value = new Date().toLocaleTimeString()
  } catch (error) {
    console.error('获取系统信息错误:', error)
  } finally {
    loading.value = false
  }
}

// 提供登出函数给子组件
provide('handleLogout', handleLogout)

let refreshInterval = null

function startRefreshInterval() {
  if (refreshInterval) return
  refreshInterval = setInterval(fetchSystemInfo, 30000)
}

function stopRefreshInterval() {
  if (refreshInterval) {
    clearInterval(refreshInterval)
    refreshInterval = null
  }
}

onMounted(async () => {
  clockTimer = setInterval(() => {
    now.value = new Date()
  }, 1000)
  // 移动端检测
  checkMobile()
  window.addEventListener('resize', checkMobile)
  // 初始化主题
  initTheme()
  // 监听401事件
  window.addEventListener('auth-required', handleAuthRequired)
  
  // 检查登录状态
  await checkAuthStatus()
  setTimeout(scrollActiveNavIntoView, 300)

  // 如果已登录且密保已设置，开始获取系统信息
  if (isAuthenticated.value && securitySet.value) {
    fetchSystemInfo()
    startRefreshInterval()
  }
})
onUnmounted(() => {
  stopRefreshInterval()
  if (clockTimer) clearInterval(clockTimer)
  window.removeEventListener('resize', checkMobile)
  window.removeEventListener('auth-required', handleAuthRequired)
})
</script>

<template>
  <!-- 加载状态 -->
  <div v-if="authChecking" class="min-h-screen bg-gradient-to-br from-slate-50 via-blue-50/40 to-indigo-50/30 dark:from-slate-900 dark:via-slate-800 dark:to-slate-900 flex items-center justify-center">
    <div class="text-center">
      <div class="w-16 h-16 mx-auto mb-4 rounded-2xl bg-gradient-to-br from-blue-500 to-cyan-400 flex items-center justify-center shadow-lg shadow-blue-500/30 animate-pulse">
        <font-awesome-icon icon="wifi" class="text-white text-2xl" />
      </div>
      <p class="text-slate-500 dark:text-white/50">{{ t('common.loading') }}</p>
    </div>
  </div>

  <!-- 主界面 -->
  <div v-else class="jinen-app min-h-screen transition-all duration-500">
    
    <!-- 登录弹窗遮罩 -->
    <Transition name="modal-backdrop">
      <div 
        v-if="showLoginModal"
        class="fixed inset-0 z-[100] flex items-center justify-center p-4"
      >
        <!-- 毛玻璃背景 -->
        <div class="absolute inset-0 bg-slate-900/60 dark:bg-black/70 backdrop-blur-md"></div>
        
        <!-- 登录弹窗 -->
        <Transition name="modal-content">
          <div 
            v-if="showLoginModal"
            class="relative w-full max-w-md"
          >
            <!-- 弹窗卡片 -->
            <div class="bg-white/95 dark:bg-slate-800/95 backdrop-blur-xl rounded-3xl shadow-2xl shadow-black/20 border border-white/20 dark:border-white/10 overflow-hidden">
              <!-- 内容区 -->
              <div class="p-8">
                <!-- Logo -->
                <div class="text-center mb-8">
                  <img :src="logoUrl" alt="进恩哥系统 Logo" class="w-20 h-20 mx-auto mb-4 rounded-2xl object-cover bg-white p-1 shadow-xl shadow-fuchsia-500/30" />
                  <h1 class="text-2xl font-bold text-slate-900 dark:text-white">{{ t('header.title') }}</h1>
                  <p class="text-slate-500 dark:text-white/50 mt-1">{{ t('auth.welcomeBack') }}</p>
                </div>
                
                <!-- 登录表单 -->
                <form @submit.prevent="handleLogin" class="space-y-6">
                  <!-- 密码输入 -->
                  <div>
                    <label class="block text-slate-600 dark:text-white/60 text-sm font-medium mb-2">
                      <font-awesome-icon icon="lock" class="mr-2" />
                      {{ t('auth.password') }}
                    </label>
                    <div class="relative">
                      <input 
                        :type="showPassword ? 'text' : 'password'" 
                        v-model="loginPassword"
                        :placeholder="t('auth.enterPassword')"
                        class="w-full px-4 py-4 pr-12 bg-slate-100 dark:bg-white/10 border-2 border-transparent rounded-xl text-slate-900 dark:text-white placeholder-slate-400 dark:placeholder-white/30 focus:border-blue-500 focus:bg-white dark:focus:bg-white/5 transition-all text-lg"
                        autofocus
                      >
                      <button 
                        type="button"
                        @click.stop.prevent="showPassword = !showPassword"
                        class="absolute right-3 top-1/2 -translate-y-1/2 w-10 h-10 flex items-center justify-center text-slate-400 dark:text-white/30 hover:text-slate-600 dark:hover:text-white/60 z-10 select-none"
                        tabindex="-1"
                      >
                        <span class="relative w-5 h-5 flex items-center justify-center">
                          <font-awesome-icon icon="eye" class="absolute transition-all duration-200" :class="showPassword ? 'opacity-0 scale-75' : 'opacity-100 scale-100'" />
                          <font-awesome-icon icon="eye-slash" class="absolute transition-all duration-200" :class="showPassword ? 'opacity-100 scale-100' : 'opacity-0 scale-75'" />
                        </span>
                      </button>
                    </div>
                  </div>
                  
                  <!-- 记住密码 -->
                  <label class="flex items-center cursor-pointer group">
                    <div class="relative">
                      <input 
                        type="checkbox" 
                        v-model="rememberPassword"
                        class="sr-only peer"
                      >
                      <div class="w-5 h-5 bg-slate-200 dark:bg-white/10 rounded-md border-2 border-slate-300 dark:border-white/20 peer-checked:bg-blue-500 peer-checked:border-blue-500 transition-all flex items-center justify-center">
                        <font-awesome-icon 
                          v-if="rememberPassword" 
                          icon="check" 
                          class="text-white text-xs"
                        />
                      </div>
                    </div>
                    <span class="ml-3 text-slate-600 dark:text-white/60 text-sm group-hover:text-slate-900 dark:group-hover:text-white/80 transition-colors">
                      {{ t('auth.rememberPassword') || '记住密码' }}
                    </span>
                  </label>
                  
                  <!-- 登录按钮 -->
                  <button 
                    type="submit"
                    :disabled="loggingIn || !loginPassword"
                    class="w-full py-4 bg-gradient-to-r from-blue-500 to-cyan-400 text-white font-bold text-lg rounded-xl hover:shadow-lg hover:shadow-blue-500/30 hover:scale-[1.02] active:scale-[0.98] transition-all disabled:opacity-50 disabled:cursor-not-allowed disabled:hover:scale-100 disabled:hover:shadow-none"
                  >
                    <font-awesome-icon 
                      :icon="loggingIn ? 'spinner' : 'sign-in-alt'" 
                      :class="loggingIn ? 'animate-spin' : ''"
                      class="mr-2"
                    />
                    {{ loggingIn ? t('auth.loggingIn') : t('auth.login') }}
                  </button>
                </form>
                
                <!-- 忘记密码链接 -->
                <div class="mt-4 text-center">
                  <button 
                    type="button" 
                    @click="showLoginModal = false; showForgotModal = true"
                    class="text-blue-500 hover:text-blue-400 text-sm inline-flex items-center gap-2 transition-colors"
                  >
                    <font-awesome-icon icon="question-circle" />
                    {{ t('auth.forgotPassword') }}
                  </button>
                </div>
              </div>
              
              <!-- 底部提示 -->
              <div class="px-8 py-4 bg-slate-50 dark:bg-white/5 border-t border-slate-200 dark:border-white/10">
                <p class="text-center text-slate-500 dark:text-white/40 text-sm">
                  <font-awesome-icon icon="shield-alt" class="mr-1" />
                  {{ t('auth.loginToContinue') }}
                </p>
              </div>
            </div>
          </div>
        </Transition>
      </div>
    </Transition>
    
    <!-- 忘记密码弹窗 -->
    <ForgotPasswordModal 
      v-if="showForgotModal" 
      @close="showForgotModal = false; showLoginModal = true"
      @reset-success="handlePasswordResetSuccess"
    />
    
    <!-- 顶部品牌栏 -->
    <header class="jinen-topbar">
      <div class="jinen-brand">
        <img :src="logoUrl" alt="进恩哥系统 Logo" class="jinen-logo" />
        <div class="min-w-0">
          <h1 class="jinen-title">进恩哥系统</h1>
          <p class="jinen-subtitle">WIFI管理控制台</p>
        </div>
      </div>

      <div class="jinen-clock-center" aria-label="当前日期时间和农历">
        <div class="jinen-clock-main">
          <strong>{{ clockTime }}</strong>
          <span>{{ clockDate }} · {{ clockWeek }}</span>
        </div>
        <div class="jinen-clock-lunar">
          <i class="fas fa-moon"></i>
          <span>{{ lunarDate }}</span>
        </div>
      </div>

      <div class="jinen-actions">
        <div class="jinen-status-pill">
          <span class="w-2 h-2 rounded-full animate-pulse" :class="loading ? 'bg-yellow-300' : 'bg-emerald-300'"></span>
          <span class="hidden sm:inline">{{ loading ? t('common.syncing') : t('common.connected') }}</span>
        </div>
        <div class="relative">
          <button @click="langMenuOpen = !langMenuOpen" class="jinen-icon-btn" title="切换语言">
            <font-awesome-icon icon="globe" />
          </button>
          <div v-if="langMenuOpen" class="fixed inset-0 z-40" @click="langMenuOpen = false"></div>
          <div v-if="langMenuOpen" class="absolute right-0 z-50 mt-2 w-36 overflow-hidden rounded-xl border border-white/10 bg-slate-900/95 py-1 shadow-2xl backdrop-blur">
            <button @click="changeLocale('zh-CN')"
              class="flex w-full items-center justify-between px-4 py-2.5 text-left text-sm text-white/85 transition hover:bg-white/10"
              :class="{ 'bg-indigo-500/20 text-white': locale === 'zh-CN' }">
              简体中文
              <i v-if="locale === 'zh-CN'" class="fas fa-check text-xs text-indigo-300"></i>
            </button>
            <button @click="changeLocale('zh-TW')"
              class="flex w-full items-center justify-between px-4 py-2.5 text-left text-sm text-white/85 transition hover:bg-white/10"
              :class="{ 'bg-indigo-500/20 text-white': locale === 'zh-TW' }">
              繁體中文
              <i v-if="locale === 'zh-TW'" class="fas fa-check text-xs text-indigo-300"></i>
            </button>
          </div>
        </div>
        <button @click="toggleTheme" class="jinen-icon-btn" :title="isDark ? t('settings.lightMode') : t('settings.darkMode')">
          <font-awesome-icon :icon="isDark ? 'sun' : 'moon'" />
        </button>
        <button @click="fetchSystemInfo" :disabled="loading" class="jinen-icon-btn" :title="`刷新系统信息${lastUpdate ? '（上次：' + lastUpdate + '）' : ''}`">
          <font-awesome-icon icon="sync-alt" :class="{ 'animate-spin': loading }" />
        </button>
      </div>
    </header>

    <!-- 横向功能导航 -->
    <nav class="jinen-nav" aria-label="功能导航">
      <div ref="navScrollRef" class="jinen-nav-scroll">
        <button
          v-for="item in menuItems"
          :key="item.id"
          @click="handleMenuClick(item.id)"
          class="jinen-nav-item"
          :class="{ 'is-active': activeMenu === item.id }"
          :title="item.label || t(item.labelKey)"
          :aria-label="item.label || t(item.labelKey)"
          :aria-current="activeMenu === item.id ? 'page' : undefined"
        >
          <span
            class="jinen-nav-icon"
            :class="activeMenu === item.id ? `bg-gradient-to-br ${item.color} shadow-lg` : 'bg-white/10'"
          >
            <font-awesome-icon :icon="Array.isArray(item.icon) ? item.icon : item.icon.replace('fa-', '')" />
          </span>
          <span class="jinen-nav-label">{{ item.label || t(item.labelKey) }}</span>
        </button>

        <a
          href="https://github.com/jinenge/UDX710-TOOLS"
          target="_blank"
          rel="noopener noreferrer"
          class="jinen-nav-item jinen-github"
          :title="t('header.openSource')"
          :aria-label="t('header.openSource')"
        >
          <span class="jinen-nav-icon bg-white/10">
            <font-awesome-icon :icon="['fab', 'github']" />
          </span>
          <span class="jinen-nav-label">{{ t('header.openSource') }}</span>
        </a>
      </div>
    </nav>

    <!-- 主内容区 -->
    <main class="jinen-main">
      <div class="jinen-page-heading">
        <div>
          <h2>{{ t(menuItems.find(m => m.id === activeMenu)?.labelKey) }}</h2>
          <p>{{ t('header.realtimeMonitor') }}</p>
        </div>
      </div>

      <!-- 内容区域 -->
      <div class="p-3 md:p-6">
        <!-- 密保设置优先显示 -->
        <SecuritySetup 
          v-if="!securitySet && !securityChecking"
          @setup-complete="handleSecuritySetup"
        />
        <!-- 正常内容区 -->
        <Transition v-else name="fade" mode="out-in">
          <SystemMonitor v-if="activeMenu === 'monitor'" key="monitor" @navigate="handleMenuClick" />
          <NetworkManager v-else-if="activeMenu === 'network'" key="network" />
          <JinenWifi v-else-if="activeMenu === 'jinenwifi'" key="jinenwifi" />
          <AdvancedNetwork v-else-if="activeMenu === 'advanced'" key="advanced" />
          <SmsManager v-else-if="activeMenu === 'sms'" key="sms" />
          <TrafficStats v-else-if="activeMenu === 'traffic'" key="traffic" />
          <BatteryManager v-else-if="activeMenu === 'battery'" key="battery" />
          <RatholeManager v-else-if="activeMenu === 'rathole'" key="rathole" />
          <IPv6Proxy v-else-if="activeMenu === 'ipv6proxy'" key="ipv6proxy" />
          <SystemUpdate v-else-if="activeMenu === 'update'" key="update" />
          <ATDebug v-else-if="activeMenu === 'at'" key="at" />
          <WebTerminal v-else-if="activeMenu === 'terminal'" key="terminal" />
          <UsbMode v-else-if="activeMenu === 'usb'" key="usb" />
          <ApnConfig v-else-if="activeMenu === 'apn'" key="apn" />
          <NetworkInterface v-else-if="activeMenu === 'netif'" key="netif" />
          <PluginStore v-else-if="activeMenu === 'plugins'" key="plugins" />
          <SystemSettings v-else-if="activeMenu === 'settings'" key="settings" />
        </Transition>
      </div>
    </main>
    <GlobalToast />
    <GlobalConfirm />
    <!-- 更新通知弹窗 -->
    <UpdateNotification v-if="isAuthenticated" @go-update="handleGoUpdate" />
  </div>
</template>

<style>
.fade-enter-active {
  transition: all 0.4s cubic-bezier(0.4, 0, 0.2, 1);
}
.fade-leave-active {
  transition: all 0.25s cubic-bezier(0.4, 0, 0.2, 1);
}
.fade-enter-from {
  opacity: 0;
  transform: translateX(16px) scale(0.98);
}
.fade-leave-to {
  opacity: 0;
  transform: translateX(-16px) scale(0.98);
}

/* 登录弹窗动画 */
.modal-backdrop-enter-active {
  transition: all 0.3s ease-out;
}
.modal-backdrop-leave-active {
  transition: all 0.2s ease-in;
}
.modal-backdrop-enter-from,
.modal-backdrop-leave-to {
  opacity: 0;
}

.modal-content-enter-active {
  transition: all 0.4s cubic-bezier(0.34, 1.56, 0.64, 1);
}
.modal-content-leave-active {
  transition: all 0.2s ease-in;
}
.modal-content-enter-from {
  opacity: 0;
  transform: scale(0.9) translateY(20px);
}
.modal-content-leave-to {
  opacity: 0;
  transform: scale(0.95) translateY(-10px);
}

/* 隐藏浏览器原生密码显示按钮 */
input[type="password"]::-ms-reveal,
input[type="password"]::-ms-clear {
  display: none;
}
input[type="password"]::-webkit-credentials-auto-fill-button,
input[type="password"]::-webkit-clear-button {
  display: none;
}
/* Edge/Chrome 密码眼睛按钮 */
input::-ms-reveal {
  display: none;
}

/* 进恩哥七彩炫酷主题 */
.jinen-app {
  position: relative;
  color: #0f172a;
  background:
    radial-gradient(circle at 8% -10%, rgba(236, 72, 153, 0.20), transparent 34%),
    radial-gradient(circle at 88% 0%, rgba(6, 182, 212, 0.20), transparent 32%),
    radial-gradient(circle at 50% 110%, rgba(139, 92, 246, 0.18), transparent 38%),
    linear-gradient(135deg, #f8fafc 0%, #eef2ff 46%, #fdf2f8 100%);
  background-attachment: fixed;
}

.dark .jinen-app {
  color: #e5e7eb;
  background:
    radial-gradient(circle at 8% -10%, rgba(236, 72, 153, 0.24), transparent 34%),
    radial-gradient(circle at 88% 0%, rgba(6, 182, 212, 0.22), transparent 32%),
    radial-gradient(circle at 50% 110%, rgba(139, 92, 246, 0.26), transparent 40%),
    linear-gradient(135deg, #020617 0%, #111827 48%, #1e1b4b 100%);
  background-attachment: fixed;
}

.jinen-app::before {
  content: "";
  position: fixed;
  inset: -20%;
  z-index: 0;
  pointer-events: none;
  background: conic-gradient(from 0deg, #ff3b8d, #ff9f1c, #facc15, #22c55e, #06b6d4, #6366f1, #d946ef, #ff3b8d);
  opacity: 0.10;
  filter: blur(72px);
  animation: jinenHue 22s linear infinite;
}

.jinen-topbar,
.jinen-nav,
.jinen-main {
  position: relative;
  z-index: 1;
}

.jinen-topbar {
  position: sticky;
  top: 0;
  z-index: 40;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  min-height: 76px;
  padding: 12px 20px;
  border-bottom: 1px solid rgba(15, 23, 42, 0.08);
  background: linear-gradient(90deg, rgba(255, 59, 141, 0.14), rgba(255, 159, 28, 0.12), rgba(34, 197, 94, 0.10), rgba(6, 182, 212, 0.14), rgba(99, 102, 241, 0.14), rgba(217, 70, 239, 0.14));
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
}

.dark .jinen-topbar {
  border-bottom-color: rgba(255, 255, 255, 0.10);
  background: linear-gradient(90deg, rgba(255, 59, 141, 0.20), rgba(255, 159, 28, 0.14), rgba(34, 197, 94, 0.12), rgba(6, 182, 212, 0.18), rgba(99, 102, 241, 0.20), rgba(217, 70, 239, 0.20));
}

.jinen-brand {
  display: flex;
  align-items: center;
  gap: 12px;
  min-width: 0;
  flex: 1 1 0;
}

.jinen-logo {
  width: 48px;
  height: 48px;
  flex: 0 0 auto;
  border-radius: 16px;
  object-fit: cover;
  background: #fff;
  padding: 3px;
  box-shadow: 0 10px 28px rgba(99, 102, 241, 0.28), 0 0 0 2px rgba(255, 255, 255, 0.55);
}

.jinen-title {
  margin: 0;
  font-size: clamp(20px, 2.4vw, 27px);
  line-height: 1.1;
  font-weight: 900;
  letter-spacing: 0.04em;
  background: linear-gradient(90deg, #ff3b8d, #ff9f1c, #facc15, #22c55e, #06b6d4, #6366f1, #d946ef, #ff3b8d);
  background-size: 320% 100%;
  -webkit-background-clip: text;
  background-clip: text;
  color: transparent;
  animation: jinenText 7s linear infinite;
  white-space: nowrap;
}

.jinen-subtitle {
  margin: 3px 0 0;
  font-size: 12px;
  font-weight: 700;
  letter-spacing: 0.18em;
  color: #64748b;
  white-space: nowrap;
}

.dark .jinen-subtitle {
  color: rgba(226, 232, 240, 0.62);
}

.jinen-actions {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 8px;
  flex: 1 1 0;
  min-width: 0;
}

.jinen-clock-center {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 12px;
  flex: 0 1 auto;
  min-width: 0;
  padding: 7px 14px;
  border: 1px solid rgba(255, 255, 255, 0.42);
  border-radius: 16px;
  background: linear-gradient(135deg, rgba(255,255,255,.72), rgba(255,255,255,.38));
  box-shadow: 0 10px 28px rgba(15, 23, 42, .10), inset 0 1px 0 rgba(255,255,255,.65);
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
}

.dark .jinen-clock-center {
  border-color: rgba(255,255,255,.12);
  background: linear-gradient(135deg, rgba(15,23,42,.62), rgba(30,27,75,.42));
  box-shadow: 0 12px 30px rgba(0,0,0,.24), inset 0 1px 0 rgba(255,255,255,.08);
}

.jinen-clock-main {
  display: flex;
  flex-direction: column;
  align-items: center;
  line-height: 1.15;
  white-space: nowrap;
}

.jinen-clock-main strong {
  font-size: 20px;
  font-weight: 950;
  letter-spacing: .08em;
  font-variant-numeric: tabular-nums;
  background: linear-gradient(90deg, #db2777, #d97706, #0891b2, #4f46e5);
  background-size: 260% 100%;
  -webkit-background-clip: text;
  background-clip: text;
  color: transparent;
  animation: jinenText 7s linear infinite;
}

.jinen-clock-main span {
  margin-top: 2px;
  font-size: 11px;
  font-weight: 800;
  color: #64748b;
  white-space: nowrap;
}

.dark .jinen-clock-main span {
  color: rgba(226,232,240,.66);
}

.jinen-clock-lunar {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding-left: 12px;
  border-left: 1px solid rgba(100,116,139,.22);
  font-size: 12px;
  font-weight: 850;
  color: #7c3aed;
  white-space: nowrap;
}

.dark .jinen-clock-lunar {
  color: #c4b5fd;
  border-left-color: rgba(255,255,255,.12);
}

.jinen-clock-lunar i {
  color: #f59e0b;
  font-size: 11px;
}

.jinen-status-pill,
.jinen-icon-btn,
.jinen-time {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  border: 1px solid rgba(15, 23, 42, 0.08);
  background: rgba(255, 255, 255, 0.66);
  box-shadow: 0 8px 22px rgba(15, 23, 42, 0.08);
  backdrop-filter: blur(14px);
}

.dark .jinen-status-pill,
.dark .jinen-icon-btn,
.dark .jinen-time {
  border-color: rgba(255, 255, 255, 0.10);
  background: rgba(15, 23, 42, 0.48);
  box-shadow: 0 8px 22px rgba(0, 0, 0, 0.18);
}

.jinen-status-pill {
  gap: 7px;
  height: 38px;
  padding: 0 12px;
  border-radius: 12px;
  font-size: 13px;
  font-weight: 700;
  color: #475569;
}

.dark .jinen-status-pill {
  color: rgba(226, 232, 240, 0.78);
}

.jinen-icon-btn {
  width: 38px;
  height: 38px;
  border-radius: 12px;
  color: #475569;
  cursor: pointer;
  transition: transform .2s ease, box-shadow .2s ease, color .2s ease;
}

.jinen-icon-btn:hover {
  transform: translateY(-2px);
  color: #6d28d9;
  box-shadow: 0 12px 26px rgba(124, 58, 237, 0.22);
}

.dark .jinen-icon-btn {
  color: #cbd5e1;
}

.jinen-time {
  flex-direction: column;
  align-items: flex-start;
  gap: 1px;
  min-width: 112px;
  height: 38px;
  padding: 0 12px;
  border-radius: 12px;
}

.jinen-time span {
  font-size: 10px;
  color: #94a3b8;
  line-height: 1;
}

.jinen-time strong {
  font-size: 12px;
  color: #334155;
  line-height: 1.2;
  font-variant-numeric: tabular-nums;
}

.dark .jinen-time strong {
  color: #e2e8f0;
}

.jinen-nav {
  position: sticky;
  top: 76px;
  z-index: 39;
  padding: 10px 16px;
  border-bottom: 1px solid rgba(15, 23, 42, 0.08);
  background: rgba(255, 255, 255, 0.76);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
}

.dark .jinen-nav {
  border-bottom-color: rgba(255, 255, 255, 0.08);
  background: rgba(15, 23, 42, 0.72);
}

.jinen-nav-scroll {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 6px;
  overflow: visible;
  padding: 2px 2px 6px;
  scrollbar-width: none;
}

.jinen-nav-scroll::-webkit-scrollbar {
  display: none;
}

.jinen-nav-item {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 7px;
  flex: 0 0 auto;
  width: auto;
  min-width: 0;
  max-width: none;
  height: 38px;
  padding: 5px 12px 5px 6px;
  overflow: visible;
  border: 1px solid transparent;
  border-radius: 12px;
  color: #475569;
  background: rgba(255,255,255,.42);
  font-size: 13px;
  font-weight: 850;
  white-space: nowrap;
  cursor: pointer;
  transition: transform .22s ease, background .22s ease, box-shadow .22s ease, color .22s ease, border-color .22s ease;
}

.jinen-nav-label {
  display: inline-block;
  max-width: none;
  overflow: visible;
  text-overflow: clip;
  white-space: nowrap;
}

.jinen-nav-item.is-active {
  gap: 7px;
  padding: 5px 13px 5px 6px;
}

.dark .jinen-nav-item {
  color: #cbd5e1;
}

.jinen-nav-item:hover {
  transform: translateY(-2px);
  background: rgba(99, 102, 241, 0.12);
  color: #4f46e5;
}

.dark .jinen-nav-item:hover {
  color: #fff;
  background: rgba(255, 255, 255, 0.10);
}

.jinen-nav-item.is-active {
  color: #fff;
  border-color: rgba(255, 255, 255, 0.24);
  background: linear-gradient(90deg, #ec4899, #f59e0b, #22c55e, #06b6d4, #6366f1, #d946ef);
  background-size: 260% 100%;
  animation: jinenText 5s linear infinite;
  box-shadow: 0 12px 28px rgba(99, 102, 241, 0.30);
}

.jinen-nav-icon {
  display: grid;
  place-items: center;
  flex: 0 0 26px;
  width: 26px;
  height: 26px;
  border-radius: 8px;
  color: #64748b;
  font-size: 11px;
}

.dark .jinen-nav-icon {
  color: #cbd5e1;
}

.jinen-nav-item.is-active .jinen-nav-icon {
  color: #fff;
  background: rgba(255, 255, 255, 0.20) !important;
}

.jinen-github {
  margin-left: 4px;
}

.jinen-main {
  width: 100%;
  max-width: 1680px;
  margin: 0 auto;
  padding-bottom: 28px;
}

.jinen-page-heading {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 16px;
  padding: 18px 20px 0;
}

.jinen-page-heading h2 {
  margin: 0;
  font-size: clamp(20px, 2.2vw, 28px);
  font-weight: 950;
  letter-spacing: 0.03em;
  background: linear-gradient(90deg, #db2777, #d97706, #16a34a, #0891b2, #4f46e5, #c026d3);
  background-size: 280% 100%;
  -webkit-background-clip: text;
  background-clip: text;
  color: transparent;
  animation: jinenText 7s linear infinite;
}

.jinen-page-heading p {
  margin: 5px 0 0;
  color: #64748b;
  font-size: 13px;
}

.dark .jinen-page-heading p {
  color: rgba(203, 213, 225, 0.62);
}

@keyframes jinenText {
  0% { background-position: 0% 50%; }
  100% { background-position: 320% 50%; }
}

@keyframes jinenHue {
  0% { transform: rotate(0deg) scale(1); }
  50% { transform: rotate(180deg) scale(1.12); }
  100% { transform: rotate(360deg) scale(1); }
}

@media (max-width: 768px) {
  .jinen-topbar {
    min-height: 66px;
    padding: 10px 12px;
    gap: 10px;
  }
  .jinen-logo {
    width: 40px;
    height: 40px;
    border-radius: 13px;
  }
  .jinen-title {
    font-size: 18px;
  }
  .jinen-subtitle {
    font-size: 10px;
    letter-spacing: 0.12em;
  }
  .jinen-actions {
    gap: 6px;
    flex: 0 0 auto;
  }
  .jinen-brand {
    flex: 0 1 auto;
  }
  .jinen-clock-center {
    order: 3;
    flex: 1 0 100%;
    justify-content: space-between;
    margin-top: 2px;
    padding: 6px 10px;
  }
  .jinen-clock-main {
    flex-direction: row;
    align-items: baseline;
    gap: 8px;
  }
  .jinen-clock-main strong {
    font-size: 16px;
  }
  .jinen-clock-main span {
    margin-top: 0;
    font-size: 10px;
  }
  .jinen-clock-lunar {
    padding-left: 8px;
    font-size: 10px;
  }
  .jinen-icon-btn,
  .jinen-status-pill {
    width: 36px;
    height: 36px;
    padding: 0;
  }
  .jinen-status-pill span:last-child {
    display: none;
  }
  .jinen-topbar {
    flex-wrap: wrap;
  }
  .jinen-nav {
    position: relative;
    top: auto;
    padding: 8px 10px;
  }
  .jinen-nav-scroll {
    gap: 5px;
  }
  .jinen-nav-item {
    flex: 1 1 calc(33.333% - 5px);
    min-width: 104px;
    height: 36px;
    padding: 5px 9px 5px 5px;
    font-size: 12px;
    border-radius: 11px;
    justify-content: flex-start;
  }
  .jinen-nav-label {
    max-width: none;
    overflow: visible;
    text-overflow: clip;
  }
  .jinen-nav-icon {
    width: 25px;
    height: 25px;
    flex-basis: 25px;
  }
  .jinen-page-heading {
    padding: 14px 14px 0;
  }
}

@media (max-width: 1199px) {
  .jinen-nav {
    position: relative;
    top: auto;
  }
}

@media (min-width: 1200px) {
  .jinen-nav-scroll {
    gap: 6px;
  }
  .jinen-nav-item {
    height: 40px;
    padding: 6px 13px 6px 6px;
    font-size: 13px;
  }
  .jinen-nav-icon {
    flex-basis: 28px;
    width: 28px;
    height: 28px;
    font-size: 12px;
  }
}
</style>
