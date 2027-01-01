<script setup>
import { reactive, ref, onMounted, onUnmounted } from 'vue'
import { executeShell } from '../composables/useApi'
import { useToast } from '../composables/useToast'
import { useConfirm } from '../composables/useConfirm'

const { success, error, info } = useToast()
const { confirm } = useConfirm()

const loading = ref(false)
const savingBand = ref('')
const statusMap = ref({})
const clients = ref([])
const showPassword = reactive({ '2g': false, '5g': false })
const showCurrentPassword = reactive({ '2g': false, '5g': false })
const currentPassword = reactive({ '2g': '', '5g': '' })
const lastUpdate = ref('')
const editingMac = ref('')
const remarkDraft = ref('')
const savingRemarkMac = ref('')
let timer = null

const DEFAULT_WIFI_SSID = 'jinenge.us.kg'
const DEFAULT_WIFI_PASSWORD = 'password'

const forms = reactive({
  '2g': { ssid: '', password: '', channel: '0', mode: 'n40' },
  '5g': { ssid: '', password: '', channel: '0', mode: 'ax80' }
})

// 用户正在编辑的字段不能被 5 秒一次的状态轮询覆盖。
const formDirty = reactive({
  '2g': { ssid: false, password: false, channel: false, mode: false },
  '5g': { ssid: false, password: false, channel: false, mode: false }
})

function markFieldDirty(band, field) {
  formDirty[band][field] = true
}

function resetBandDirty(band) {
  Object.keys(formDirty[band]).forEach((field) => {
    formDirty[band][field] = false
  })
}

const bandMeta = {
  '2g': {
    title: '2.4GHz WiFi',
    desc: '覆盖广、穿墙强，适合远距离和旧设备',
    icon: 'fa-signal',
    color: 'from-emerald-500 to-teal-400',
    channels: [
      { value: '0', label: '自动信道（推荐）' },
      ...Array.from({ length: 13 }, (_, i) => ({ value: String(i + 1), label: `信道 ${i + 1}` }))
    ],
    modes: [
      { value: 'n40', label: '802.11n / 40MHz（稳定）' },
      { value: 'ac40', label: '802.11ac / 40MHz' },
      { value: 'ax40', label: '802.11ax / 40MHz（实验）' }
    ]
  },
  '5g': {
    title: '5GHz WiFi',
    desc: '速度快、干扰少，适合近距离高速连接',
    icon: 'fa-bolt',
    color: 'from-indigo-500 to-violet-500',
    channels: [
      { value: '0', label: '自动选频（默认稳定；当前 149）' },
      { value: '36', label: '36（实验）' },
      { value: '40', label: '40（实验）' },
      { value: '44', label: '44（实验）' },
      { value: '48', label: '48（实验）' },
      { value: '149', label: '149（固定信道，实验；自动选频当前为 149）' },
      { value: '153', label: '153（实验）' },
      { value: '157', label: '157（实验）' },
      { value: '161', label: '161（实验）' }
    ],
    modes: [
      { value: 'n40', label: '802.11n / 40MHz（实验）' },
      { value: 'ac40', label: '802.11ac / 40MHz（实验）' },
      { value: 'ac80', label: '802.11ac / 80MHz（实验）' },
      { value: 'ax80', label: '802.11ax / 80MHz（默认稳定）' }
    ]
  }
}

function quote(value) {
  return "'" + String(value ?? '').replace(/'/g, "'\\''") + "'"
}

function parseLines(text) {
  const map = {}
  String(text || '').split(/\r?\n/).forEach(line => {
    const idx = line.indexOf('=')
    if (idx > 0) map[line.slice(0, idx)] = line.slice(idx + 1)
  })
  return map
}

function inferMode(band, map) {
  const ac = map[`live_${band}_ieee80211ac`]
  const ax = map[`live_${band}_ieee80211ax`]
  const vhtWidth = map[`live_${band}_vht_oper_chwidth`] || map[`band_${band}_vht_width`]
  const heWidth = map[`live_${band}_he_oper_chwidth`] || map[`band_${band}_he_width`]
  if (ax === '1') return heWidth === '1' ? 'ax80' : 'ax40'
  if (ac === '1') return vhtWidth === '1' ? 'ac80' : 'ac40'
  return 'n40'
}

function syncForms(map) {
  for (const band of ['2g', '5g']) {
    if (!formDirty[band].ssid) {
      forms[band].ssid = map[`band_${band}_ssid`] || ''
    }
    currentPassword[band] = map[`band_${band}_password`] || ''
    if (!formDirty[band].channel) {
      let channel = map[`band_${band}_channel_cfg`]
      if (channel === undefined || channel === null || channel === '') {
        channel = '0'
      }
      if (band === '5g' && channel !== '0' && !bandMeta['5g'].channels.some((item) => item.value === String(channel))) {
        // 固定信道值不在选项中时，用实时信道兜底，避免出现空白选择。
        channel = map.live_5g_channel || '0'
      }
      forms[band].channel = String(channel)
    }
    if (!formDirty[band].mode) {
      forms[band].mode = inferMode(band, map)
    }
  }
}

async function runWifi(action, args = []) {
  const command = `sh /home/root/6677/jinen_wifi.sh ${action} ${args.map(quote).join(' ')}`.trim()
  const res = await executeShell(command)
  if (res.Code !== 0) {
    throw new Error(res.Error || '命令执行失败')
  }
  return res.Data || ''
}

function extractError(text) {
  const map = parseLines(text)
  if (map.ERROR) return map.ERROR
  const logIdx = text.indexOf('LOG_BEGIN')
  if (logIdx >= 0) return text.slice(logIdx + 9, text.indexOf('LOG_END', logIdx)).trim().slice(-600)
  return '操作失败，请检查路由器日志'
}

async function refresh(silent = false) {
  if (!silent) loading.value = true
  try {
    const [statusText, clientText] = await Promise.all([
      runWifi('status'),
      runWifi('clients')
    ])
    const map = parseLines(statusText)
    statusMap.value = map
    syncForms(map)
    clients.value = String(clientText || '')
      .split(/\r?\n/)
      .filter(line => line.startsWith('client='))
      .map(line => {
        const p = line.slice(7).split('|')
        return {
          band: p[0] || '',
          mac: p[1] || '',
          signal: p[2] || '',
          rxRate: p[3] || '',
          txRate: p[4] || '',
          connectedTime: p[5] || '0',
          rxBytes: Number(p[6] || 0),
          txBytes: Number(p[7] || 0),
          host: p[8] || '',
          remark: p[9] || '',
          rxSpeed: Number(p[10] || 0),
          txSpeed: Number(p[11] || 0),
          ip: p[12] || ''
        }
      })
    lastUpdate.value = new Date().toLocaleTimeString('zh-CN', { hour12: false })
  } catch (err) {
    if (!silent) error('读取 WiFi 状态失败：' + (err.message || '未知错误'))
  } finally {
    loading.value = false
  }
}

async function saveBand(band) {
  const form = forms[band]
  if (!form.ssid.trim()) {
    error('请输入 WiFi 名称')
    return
  }
  if (form.password && (form.password.length < 8 || form.password.length > 63)) {
    error('WiFi 密码必须为 8 到 63 位；留空表示不修改密码')
    return
  }

  const stableMode = band === '5g' ? 'ax80' : 'n40'
  const risky = form.mode !== stableMode
  const ok = await confirm({
    title: `保存${bandMeta[band].title}`,
    message: risky
      ? '该无线模式标记为实验模式，可能导致热点启动失败；脚本会自动恢复原配置。保存后 WiFi 会重启，当前无线连接可能短暂断开，确定继续吗？'
      : '保存后该频段热点会重启，当前无线连接可能短暂断开，确定继续吗？',
    confirmText: '保存并重启',
    danger: true
  })
  if (!ok) return

  savingBand.value = band
  try {
    const output = await runWifi('save', [
      band,
      form.ssid.trim(),
      form.password,
      form.channel,
      form.mode
    ])
    if (!output.includes('RESULT=OK')) {
      throw new Error(extractError(output))
    }
    success(`${bandMeta[band].title}已保存并重启`)
    resetBandDirty(band)
    forms[band].password = ''
    await refresh(true)
  } catch (err) {
    error(err.message || '保存失败')
    await refresh(true)
  } finally {
    savingBand.value = ''
  }
}

function resetBandForm(band) {
  resetBandDirty(band)
  forms[band].password = ''
  refresh(true)
}

async function resetDefaultWifi() {
  const ok = await confirm({
    title: '恢复默认 WiFi',
    message: `将把 2.4G 和 5G 的 WiFi 名称都改为“${DEFAULT_WIFI_SSID}”，密码改为“${DEFAULT_WIFI_PASSWORD}”；2.4G 使用 802.11n/40MHz，5G 使用自动选频（当前稳定运行在 149）和 802.11ax/80MHz。保存后无线会重启，当前设备需要重新连接，确定继续吗？`,
    confirmText: '恢复默认并重启',
    danger: true
  })
  if (!ok) return

  savingBand.value = 'defaults'
  try {
    const output = await runWifi('reset-defaults', [])
    if (output.includes('RESULT=FAIL') || !output.includes('RESULT=OK')) {
      throw new Error(extractError(output))
    }
    success('默认 WiFi 已恢复，正在重启热点')
    resetBandDirty('2g')
    resetBandDirty('5g')
    forms['2g'].password = ''
    forms['5g'].password = ''
    await refresh(true)
  } catch (err) {
    error(err.message || '恢复默认 WiFi 失败')
    await refresh(true)
  } finally {
    savingBand.value = ''
  }
}

async function toggleBand(band) {
  const enabled = statusMap.value[`band_${band}_enabled`] === '1'
  const action = enabled ? 'disable' : 'enable'
  const ok = await confirm({
    title: enabled ? `关闭${bandMeta[band].title}` : `开启${bandMeta[band].title}`,
    message: enabled ? '关闭后该频段的手机和设备将无法连接，确定继续吗？' : '确定开启该频段热点吗？',
    confirmText: enabled ? '关闭' : '开启',
    danger: enabled
  })
  if (!ok) return
  savingBand.value = band
  try {
    const output = await runWifi(action, [band])
    if (!output.includes('RESULT=OK')) throw new Error(extractError(output))
    success(enabled ? 'WiFi 已关闭' : 'WiFi 已开启')
    await refresh(true)
  } catch (err) {
    error(err.message || '操作失败')
  } finally {
    savingBand.value = ''
  }
}

async function restartBand(band) {
  const ok = await confirm({
    title: `重启${bandMeta[band].title}`,
    message: '热点将短暂断开，确定重启吗？',
    confirmText: '重启',
    danger: true
  })
  if (!ok) return
  savingBand.value = band
  try {
    const output = await runWifi('restart', [band])
    if (!output.includes('RESULT=OK')) throw new Error(extractError(output))
    success('热点已重启')
    await refresh(true)
  } catch (err) {
    error(err.message || '重启失败')
  } finally {
    savingBand.value = ''
  }
}

async function tryNss2() {
  const ok = await confirm({
    title: '尝试开启 5G 双空间流',
    message: '会重载 5G 驱动并重启 5G 热点。若驱动不兼容，可能需要重新执行 nss1 恢复；确定继续吗？',
    confirmText: '尝试双流失效',
    danger: true
  })
  if (!ok) return
  savingBand.value = '5g-nss'
  try {
    const output = await runWifi('nss', ['2'])
    if (!output.includes('RESULT=OK')) throw new Error(extractError(output))
    success('已尝试双空间流，可查看手机连接速率')
    await refresh(true)
  } catch (err) {
    error(err.message || '操作失败')
  } finally {
    savingBand.value = ''
  }
}

function stateOf(band) {
  return statusMap.value[`live_${band}_state`] || (statusMap.value[`band_${band}_enabled`] === '1' ? 'STARTING' : 'STOPPED')
}

function clientList(band) {
  return clients.value.filter(item => item.band === band)
}

function displayName(client) {
  return client.remark || client.host || client.ip || '未知设备'
}

function speedText(value) {
  return `${Number(value || 0).toFixed(2)} Mbps`
}

function formatLinkRate(raw) {
  const text = String(raw || '').trim()
  if (!text) return '-'
  if (text.includes('Mbps')) return text
  const match = text.match(/^(\d+(?:\.\d+)?)\s*(.*)$/)
  if (!match) return text
  let value = Number(match[1])
  const suffix = match[2] || ''
  if (value >= 100) value = value / 10
  return `${value.toFixed(1)} Mbps${suffix ? ' ' + suffix : ''}`
}

function startEditRemark(client) {
  editingMac.value = client.mac
  remarkDraft.value = client.remark || client.host || ''
}

function cancelEditRemark() {
  editingMac.value = ''
  remarkDraft.value = ''
}

async function saveRemark(client) {
  const name = remarkDraft.value.trim()
  if (name.length > 40) {
    error('设备备注最多 40 个字')
    return
  }
  savingRemarkMac.value = client.mac
  try {
    const output = await runWifi('remark', [client.mac, name])
    if (!output.includes('RESULT=OK')) throw new Error(extractError(output))
    success(name ? '设备备注已保存' : '设备备注已清除')
    editingMac.value = ''
    remarkDraft.value = ''
    await refresh(true)
  } catch (err) {
    error(err.message || '备注保存失败')
  } finally {
    savingRemarkMac.value = ''
  }
}

function formatBytes(value) {
  const n = Number(value || 0)
  if (n >= 1024 * 1024 * 1024) return (n / 1024 / 1024 / 1024).toFixed(2) + ' GB'
  if (n >= 1024 * 1024) return (n / 1024 / 1024).toFixed(1) + ' MB'
  if (n >= 1024) return (n / 1024).toFixed(1) + ' KB'
  return n + ' B'
}

async function copyCurrentPassword(band) {
  const password = currentPassword[band]
  if (!password) {
    error('暂未读取到当前 WiFi 密码，请确认脚本已更新')
    return
  }
  try {
    await navigator.clipboard.writeText(password)
    success(`${bandMeta[band].title}密码已复制`)
  } catch (err) {
    const textarea = document.createElement('textarea')
    textarea.value = password
    textarea.style.position = 'fixed'
    textarea.style.opacity = '0'
    document.body.appendChild(textarea)
    textarea.select()
    document.execCommand('copy')
    document.body.removeChild(textarea)
    success(`${bandMeta[band].title}密码已复制`)
  }
}

onMounted(() => {
  refresh()
  timer = setInterval(() => refresh(true), 5000)
})

onUnmounted(() => {
  if (timer) clearInterval(timer)
})
</script>

<template>
  <div class="space-y-4">
    <div class="rounded-2xl border border-amber-200/70 bg-amber-50/90 p-4 text-sm text-amber-800 dark:border-amber-400/20 dark:bg-amber-500/10 dark:text-amber-200">
      <div class="flex items-start space-x-2">
        <i class="fas fa-triangle-exclamation mt-0.5"></i>
        <div>
          <p class="font-semibold">修改 WiFi 会导致无线连接短暂断开</p>
          <p class="mt-1 text-xs leading-5 opacity-90">
            5G 默认使用自动选频和 802.11ax / 80MHz（兼容 802.11ac），当前自动选频稳定落在 149；其他固定信道和无线模式标记为实验选项。若实验配置导致驱动初始化失败，脚本会自动恢复上一份配置。
          </p>
        </div>
      </div>
    </div>

    <div class="flex items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900 dark:text-white">进恩哥 WiFi 管理</h2>
        <p class="mt-1 text-sm text-slate-500 dark:text-white/50">双频热点、信道、密码、客户端和连接速率</p>
      </div>
      <div class="flex flex-wrap gap-2">
        <button @click="resetDefaultWifi" :disabled="!!savingBand"
          class="rounded-xl border border-rose-200 bg-rose-50 px-3 py-2 text-sm font-medium text-rose-600 shadow-sm transition hover:bg-rose-100 disabled:opacity-50 dark:border-rose-400/20 dark:bg-rose-500/10 dark:text-rose-300">
          <i :class="['fas fa-rotate-left mr-1', savingBand === 'defaults' ? 'fa-spin' : '']"></i>恢复默认 WiFi
        </button>
        <button @click="refresh()" :disabled="loading"
          class="rounded-xl border border-slate-200 bg-white px-3 py-2 text-sm font-medium text-slate-600 shadow-sm transition hover:border-indigo-300 hover:text-indigo-600 disabled:opacity-50 dark:border-white/10 dark:bg-white/5 dark:text-white/70">
          <i :class="['fas fa-rotate mr-1', loading ? 'fa-spin' : '']"></i>刷新
        </button>
      </div>
    </div>

    <div v-for="band in ['2g', '5g']" :key="band"
      class="overflow-hidden rounded-2xl border border-slate-200/70 bg-white/95 shadow-lg shadow-slate-200/40 dark:border-white/10 dark:bg-white/5 dark:shadow-black/20">
      <div class="flex flex-col gap-3 border-b border-slate-100 p-4 sm:flex-row sm:items-center sm:justify-between dark:border-white/10">
        <div class="flex items-center space-x-3">
          <div :class="['flex h-12 w-12 items-center justify-center rounded-xl bg-gradient-to-br text-white shadow-lg', bandMeta[band].color]">
            <i :class="['fas', bandMeta[band].icon, 'text-xl']"></i>
          </div>
          <div>
            <div class="flex items-center gap-2">
              <h3 class="font-bold text-slate-900 dark:text-white">{{ bandMeta[band].title }}</h3>
              <span :class="[
                'rounded-full px-2 py-0.5 text-[11px] font-semibold',
                stateOf(band) === 'ENABLED' ? 'bg-emerald-100 text-emerald-700 dark:bg-emerald-500/15 dark:text-emerald-300' : 'bg-slate-100 text-slate-500 dark:bg-white/10 dark:text-white/50'
              ]">
                {{ stateOf(band) === 'ENABLED' ? '运行中' : stateOf(band) }}
              </span>
            </div>
            <p class="mt-0.5 text-xs text-slate-500 dark:text-white/50">{{ bandMeta[band].desc }}</p>
          </div>
        </div>
        <div class="flex flex-wrap gap-2">
          <button @click="toggleBand(band)" :disabled="savingBand === band"
            class="rounded-xl px-3 py-2 text-sm font-medium transition disabled:opacity-50"
            :class="statusMap[`band_${band}_enabled`] === '1'
              ? 'bg-rose-50 text-rose-600 hover:bg-rose-100 dark:bg-rose-500/10 dark:text-rose-300'
              : 'bg-emerald-50 text-emerald-600 hover:bg-emerald-100 dark:bg-emerald-500/10 dark:text-emerald-300'">
            <i :class="['fas fa-power-off mr-1', savingBand === band ? 'fa-spin' : '']"></i>
            {{ statusMap[`band_${band}_enabled`] === '1' ? '关闭' : '开启' }}
          </button>
          <button @click="restartBand(band)" :disabled="savingBand === band"
            class="rounded-xl bg-slate-100 px-3 py-2 text-sm font-medium text-slate-600 transition hover:bg-slate-200 disabled:opacity-50 dark:bg-white/10 dark:text-white/70">
            <i :class="['fas fa-rotate mr-1', savingBand === band ? 'fa-spin' : '']"></i>重启
          </button>
        </div>
      </div>

      <div class="grid gap-4 p-4 lg:grid-cols-2">
        <div class="space-y-3">
          <div class="grid grid-cols-2 gap-2 text-sm">
            <div class="rounded-xl bg-slate-50 p-3 dark:bg-white/5">
              <p class="text-xs text-slate-400">当前名称</p>
              <p class="mt-1 truncate font-semibold text-slate-900 dark:text-white">{{ statusMap[`live_${band}_ssid[0]`] || statusMap[`band_${band}_ssid`] || '-' }}</p>
            </div>
            <div class="rounded-xl bg-slate-50 p-3 dark:bg-white/5">
              <p class="text-xs text-slate-400">当前密码</p>
              <div class="mt-1 flex items-center gap-1.5">
                <p class="min-w-0 flex-1 truncate font-mono text-sm font-semibold text-slate-900 dark:text-white">
                  {{ showCurrentPassword[band] ? (currentPassword[band] || '未读取到') : (currentPassword[band] ? '•'.repeat(currentPassword[band].length) : '未读取到') }}
                </p>
                <button type="button" @click="showCurrentPassword[band] = !showCurrentPassword[band]" :title="showCurrentPassword[band] ? '隐藏密码' : '显示密码'"
                  class="flex h-7 w-7 flex-none items-center justify-center rounded-lg text-slate-400 transition hover:bg-white hover:text-indigo-500 dark:hover:bg-white/10">
                  <i :class="['fas text-xs', showCurrentPassword[band] ? 'fa-eye-slash' : 'fa-eye']"></i>
                </button>
                <button type="button" @click="copyCurrentPassword(band)" title="复制密码"
                  class="flex h-7 w-7 flex-none items-center justify-center rounded-lg text-slate-400 transition hover:bg-white hover:text-indigo-500 dark:hover:bg-white/10">
                  <i class="fas fa-copy text-xs"></i>
                </button>
              </div>
            </div>
            <div class="rounded-xl bg-slate-50 p-3 dark:bg-white/5">
              <p class="text-xs text-slate-400">信道 / 频率</p>
              <p class="mt-1 font-semibold text-slate-900 dark:text-white">
                {{ statusMap[`live_${band}_channel`] || '-' }} / {{ statusMap[`live_${band}_freq`] || '-' }} MHz
              </p>
            </div>
            <div class="rounded-xl bg-slate-50 p-3 dark:bg-white/5">
              <p class="text-xs text-slate-400">BSSID</p>
              <p class="mt-1 truncate font-mono text-xs text-slate-700 dark:text-white/75">{{ statusMap[`live_${band}_bssid[0]`] || '-' }}</p>
            </div>
            <div class="rounded-xl bg-slate-50 p-3 dark:bg-white/5">
              <p class="text-xs text-slate-400">已连接</p>
              <p class="mt-1 font-semibold text-slate-900 dark:text-white">{{ statusMap[`live_${band}_num_sta[0]`] || clientList(band).length || 0 }} 台</p>
            </div>
          </div>

          <div>
            <label class="mb-1 block text-sm text-slate-500 dark:text-white/50">
              WiFi 名称 <span class="text-xs">（可自定义，最多 32 个字符）</span>
            </label>
            <input v-model="forms[band].ssid" maxlength="32" :placeholder="`默认：${DEFAULT_WIFI_SSID}`"
              @input="markFieldDirty(band, 'ssid')"
              class="w-full rounded-xl border border-slate-200 bg-white px-3 py-2.5 text-sm text-slate-900 outline-none transition focus:border-indigo-400 focus:ring-2 focus:ring-indigo-400/20 dark:border-white/10 dark:bg-white/10 dark:text-white">
          </div>

          <div>
            <label class="mb-1 block text-sm text-slate-500 dark:text-white/50">
              设置新 WiFi 密码 <span class="text-xs">（当前密码已显示在上方；此处留空表示不修改）</span>
            </label>
            <div class="relative">
              <input :type="showPassword[band] ? 'text' : 'password'" v-model="forms[band].password" maxlength="63"
                :placeholder="`如需修改，请输入 8-63 位新密码；默认：${DEFAULT_WIFI_PASSWORD}`"
                @input="markFieldDirty(band, 'password')"
                class="w-full rounded-xl border border-slate-200 bg-white px-3 py-2.5 pr-11 font-mono text-sm text-slate-900 outline-none transition focus:border-indigo-400 focus:ring-2 focus:ring-indigo-400/20 dark:border-white/10 dark:bg-white/10 dark:text-white">
              <button type="button" @click="showPassword[band] = !showPassword[band]"
                class="absolute right-3 top-1/2 -translate-y-1/2 text-slate-400 hover:text-indigo-500">
                <i :class="['fas', showPassword[band] ? 'fa-eye-slash' : 'fa-eye']"></i>
              </button>
            </div>
          </div>

          <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <div>
              <label class="mb-1 block text-sm text-slate-500 dark:text-white/50">信道</label>
              <select v-model="forms[band].channel" @change="markFieldDirty(band, 'channel')"
                class="jinen-select w-full rounded-xl border border-slate-200 bg-white px-3 py-2.5 text-sm text-slate-900 outline-none focus:border-indigo-400 dark:border-white/10 dark:bg-white/10 dark:text-white">
                <option v-for="item in bandMeta[band].channels" :key="item.value" :value="item.value">{{ item.label }}</option>
              </select>
            </div>
            <div>
              <label class="mb-1 block text-sm text-slate-500 dark:text-white/50">无线模式</label>
              <select v-model="forms[band].mode" @change="markFieldDirty(band, 'mode')"
                class="jinen-select w-full rounded-xl border border-slate-200 bg-white px-3 py-2.5 text-sm text-slate-900 outline-none focus:border-indigo-400 dark:border-white/10 dark:bg-white/10 dark:text-white">
                <option v-for="item in bandMeta[band].modes" :key="item.value" :value="item.value">{{ item.label }}</option>
              </select>
            </div>
          </div>

          <button @click="saveBand(band)" :disabled="savingBand === band"
            class="w-full rounded-xl bg-gradient-to-r from-indigo-500 to-violet-500 px-4 py-3 text-sm font-bold text-white shadow-lg shadow-indigo-200 transition hover:brightness-110 disabled:opacity-60 dark:shadow-black/20">
            <i :class="['fas fa-floppy-disk mr-2', savingBand === band ? 'fa-spin' : '']"></i>
            {{ savingBand === band ? '正在保存并重启...' : '保存并重启热点' }}
          </button>
          <button type="button" @click="resetBandForm(band)" :disabled="!!savingBand"
            class="w-full rounded-xl border border-slate-200 bg-white px-4 py-2.5 text-sm font-medium text-slate-600 transition hover:bg-slate-50 disabled:opacity-50 dark:border-white/10 dark:bg-white/5 dark:text-white/70">
            <i class="fas fa-rotate-left mr-2"></i>放弃未保存修改并读取当前配置
          </button>

          <button v-if="band === '5g'" @click="tryNss2" :disabled="savingBand === '5g-nss'"
            class="w-full rounded-xl border border-violet-200 bg-violet-50 px-4 py-2.5 text-sm font-medium text-violet-700 transition hover:bg-violet-100 disabled:opacity-60 dark:border-violet-400/20 dark:bg-violet-500/10 dark:text-violet-200">
            <i :class="['fas fa-gauge-high mr-2', savingBand === '5g-nss' ? 'fa-spin' : '']"></i>
            高级：尝试 5G 双空间流（当前 NSS={{ statusMap.nss_5g || '未知' }}）
          </button>
        </div>

        <div class="rounded-xl border border-slate-100 bg-slate-50/70 p-3 dark:border-white/10 dark:bg-black/15">
          <div class="mb-2 flex items-center justify-between">
            <h4 class="flex items-center text-sm font-bold text-slate-900 dark:text-white">
              <i class="fas fa-users mr-2 text-indigo-400"></i>已连接设备
            </h4>
            <span class="text-xs text-slate-400">{{ clientList(band).length }} 台</span>
          </div>
          <div v-if="clientList(band).length === 0" class="flex h-32 items-center justify-center text-sm text-slate-400">
            暂无设备连接
          </div>
          <div v-else class="space-y-2">
            <div v-for="item in clientList(band)" :key="item.mac"
              class="rounded-xl border border-slate-100 bg-white p-3 text-xs shadow-sm transition hover:border-indigo-200 dark:border-white/10 dark:bg-white/5 dark:hover:border-indigo-400/30">
              <div class="flex items-start justify-between gap-2">
                <div class="min-w-0 flex-1">
                  <div v-if="editingMac !== item.mac" class="flex items-center gap-1.5">
                    <span class="truncate text-sm font-bold text-slate-900 dark:text-white">{{ displayName(item) }}</span>
                    <button type="button" @click="startEditRemark(item)" title="备注设备名称"
                      class="flex h-6 w-6 flex-none items-center justify-center rounded-md text-slate-400 transition hover:bg-indigo-50 hover:text-indigo-600 dark:hover:bg-indigo-500/10 dark:hover:text-indigo-300">
                      <i class="fas fa-pen text-[10px]"></i>
                    </button>
                  </div>
                  <div v-else class="flex items-center gap-1.5">
                    <input v-model="remarkDraft" maxlength="40" placeholder="输入设备备注名称"
                      class="min-w-0 flex-1 rounded-lg border border-indigo-200 bg-white px-2 py-1 text-xs text-slate-900 outline-none focus:ring-2 focus:ring-indigo-200 dark:border-indigo-400/30 dark:bg-slate-900 dark:text-white">
                    <button type="button" @click="saveRemark(item)" :disabled="savingRemarkMac === item.mac"
                      class="flex h-7 w-7 flex-none items-center justify-center rounded-lg bg-indigo-500 text-white disabled:opacity-50" title="保存">
                      <i :class="['fas text-[10px]', savingRemarkMac === item.mac ? 'fa-spinner fa-spin' : 'fa-check']"></i>
                    </button>
                    <button type="button" @click="cancelEditRemark"
                      class="flex h-7 w-7 flex-none items-center justify-center rounded-lg bg-slate-100 text-slate-500 dark:bg-white/10 dark:text-white/70" title="取消">
                      <i class="fas fa-xmark text-[10px]"></i>
                    </button>
                  </div>
                  <p class="mt-1 truncate font-mono text-[10px] text-slate-400">{{ item.mac }}<span v-if="item.ip" class="ml-2 font-sans">IP：{{ item.ip }}</span><span v-if="item.host && item.remark" class="ml-2 font-sans">主机名：{{ item.host }}</span></p>
                </div>
                <span class="flex-none rounded-full bg-emerald-50 px-2 py-0.5 font-semibold text-emerald-600 dark:bg-emerald-500/10 dark:text-emerald-300">
                  {{ item.signal || '-' }} dBm
                </span>
              </div>

              <div class="mt-2 grid grid-cols-2 gap-1.5">
                <div class="rounded-lg bg-cyan-50 px-2 py-1.5 dark:bg-cyan-500/10">
                  <p class="text-[10px] text-cyan-700/70 dark:text-cyan-200/60">实时下载</p>
                  <p class="font-bold text-cyan-700 dark:text-cyan-200">{{ speedText(item.txSpeed) }}</p>
                </div>
                <div class="rounded-lg bg-violet-50 px-2 py-1.5 dark:bg-violet-500/10">
                  <p class="text-[10px] text-violet-700/70 dark:text-violet-200/60">实时上传</p>
                  <p class="font-bold text-violet-700 dark:text-violet-200">{{ speedText(item.rxSpeed) }}</p>
                </div>
                <div class="rounded-lg bg-slate-50 px-2 py-1.5 dark:bg-white/5">
                  <p class="text-[10px] text-slate-400">协商接收 / 发送</p>
                  <p class="truncate font-semibold text-slate-600 dark:text-white/70">{{ formatLinkRate(item.rxRate) }} / {{ formatLinkRate(item.txRate) }}</p>
                </div>
                <div class="rounded-lg bg-slate-50 px-2 py-1.5 dark:bg-white/5">
                  <p class="text-[10px] text-slate-400">时长 / 流量</p>
                  <p class="truncate font-semibold text-slate-600 dark:text-white/70">{{ item.connectedTime || 0 }}秒 · {{ formatBytes(item.rxBytes) }}/{{ formatBytes(item.txBytes) }}</p>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </div>

    <p class="text-center text-xs text-slate-400">进恩哥版管理后台 · 配置文件：/var/mm/hostapd_*.conf · 最后刷新 {{ lastUpdate || '--:--:--' }}</p>
  </div>
</template>
