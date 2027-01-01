<script setup>
import { inject, computed, ref, onMounted, onUnmounted } from 'vue'
import { clearCache, getCurrentBand, getCells, getDataStatus, executeShell, isLoggedIn } from '../composables/useApi'
import { useToast } from '../composables/useToast'
import { useConfirm } from '../composables/useConfirm'

const emit = defineEmits(['navigate'])
const { success, error } = useToast()
const { confirm } = useConfirm()

const systemInfo = inject('systemInfo')
const loading = inject('loading')

const currentBand = ref(null)
const cells = ref([])
const dataStatus = ref(null)
const diskInfo = ref(null)
const loadAverage = ref('')
const cpuCores = ref('')
const modemLoading = ref(false)
const extraLoading = ref(false)
const clearingCache = ref(false)
const lastModemUpdate = ref('')
const visibleSensitive = ref({ imei: false, iccid: false, imsi: false })

let modemTimer = null
let extraTimer = null

const info = computed(() => systemInfo.value || {})
const servingCell = computed(() => cells.value.find(item => item.isServing) || null)
const modemBand = computed(() => currentBand.value || servingCell.value || {})

function text(value, fallback = '--') {
  if (value === null || value === undefined || value === '' || value === 'N/A') return fallback
  return String(value)
}

function numberValue(value, fallback = 0) {
  const n = Number(value)
  return Number.isFinite(n) ? n : fallback
}

function parseSignalDbm(value) {
  const match = String(value || '').match(/(-?\d+)\s*dBm/i)
  return match ? Number(match[1]) : 0
}

function parseSignalPercent(value) {
  const match = String(value || '').match(/(\d+)\s*%/)
  return match ? Number(match[1]) : 0
}

const signalDbm = computed(() => {
  const direct = numberValue(modemBand.value.rsrp)
  if (direct && direct !== 0) return direct
  return parseSignalDbm(info.value.signal_strength)
})

const signalPercent = computed(() => {
  const fromInfo = parseSignalPercent(info.value.signal_strength)
  if (fromInfo) return fromInfo
  const dbm = signalDbm.value
  if (!dbm) return 0
  if (dbm >= -80) return 100
  if (dbm >= -90) return 76
  if (dbm >= -100) return 52
  if (dbm >= -110) return 28
  return 12
})

const signalBars = computed(() => {
  const p = signalPercent.value
  if (p >= 85) return 4
  if (p >= 60) return 3
  if (p >= 35) return 2
  if (p > 0) return 1
  return 0
})

function signalTone(dbm) {
  if (!dbm) return 'muted'
  if (dbm >= -80) return 'good'
  if (dbm >= -90) return 'great'
  if (dbm >= -100) return 'warn'
  return 'bad'
}

function qualityTone(value, good, warn) {
  const n = numberValue(value)
  if (!n) return 'muted'
  if (n >= good) return 'good'
  if (n >= warn) return 'warn'
  return 'bad'
}

function maskSensitive(value, key) {
  const raw = text(value, '')
  if (!raw) return '--'
  if (visibleSensitive.value[key]) return raw
  if (raw.length <= 8) return raw
  return raw.slice(0, 4) + '****' + raw.slice(-4)
}

async function copyText(value, label) {
  if (!value || value === 'N/A') {
    error(`${label}暂无可复制内容`)
    return
  }
  try {
    await navigator.clipboard.writeText(String(value))
    success(`${label}已复制`)
  } catch (err) {
    const area = document.createElement('textarea')
    area.value = String(value)
    area.style.position = 'fixed'
    area.style.opacity = '0'
    document.body.appendChild(area)
    area.select()
    document.execCommand('copy')
    document.body.removeChild(area)
    success(`${label}已复制`)
  }
}

function formatBytes(kb, decimals = 1) {
  const n = numberValue(kb) * 1024
  if (n >= 1024 ** 3) return `${(n / 1024 ** 3).toFixed(2)} GB`
  if (n >= 1024 ** 2) return `${(n / 1024 ** 2).toFixed(decimals)} MB`
  if (n >= 1024) return `${(n / 1024).toFixed(decimals)} KB`
  return `${n} B`
}

function formatRate(kbps) {
  const n = numberValue(kbps)
  if (!n) return '--'
  if (n >= 1000000) return `${(n / 1000000).toFixed(1)} Gbps`
  if (n >= 1000) return `${(n / 1000).toFixed(0)} Mbps`
  return `${n} kbps`
}

function formatUptime(seconds) {
  const s = Math.max(0, Math.floor(numberValue(seconds)))
  const days = Math.floor(s / 86400)
  const hours = Math.floor((s % 86400) / 3600)
  const minutes = Math.floor((s % 3600) / 60)
  if (days > 0) return `${days}天 ${hours}小时 ${minutes}分`
  if (hours > 0) return `${hours}小时 ${minutes}分`
  return `${minutes}分钟`
}

const memoryStats = computed(() => {
  const total = numberValue(info.value.total_ram)
  const free = numberValue(info.value.free_ram)
  const cached = numberValue(info.value.cached_ram)
  const used = Math.max(0, total - free - cached)
  const percent = total ? Math.min(100, Math.round((used / total) * 100)) : 0
  return { total, free, cached, used, percent }
})

const cpuPercent = computed(() => Math.min(100, Math.round(numberValue(info.value.cpu_usage) * 10) / 10))
const temperature = computed(() => {
  const t = numberValue(info.value.thermal_temp, NaN)
  return Number.isFinite(t) ? `${t.toFixed(1)}°C` : '--'
})

const powerText = computed(() => {
  const power = text(info.value.power_status, '')
  if (power && power !== 'N/A') return power
  return '外接电源'
})

const batteryHealthText = computed(() => {
  const health = text(info.value.battery_health, '')
  return health && health !== 'N/A' ? health : '未检测到电池'
})

const batteryCapacityText = computed(() => {
  const capacity = numberValue(info.value.battery_capacity, NaN)
  return Number.isFinite(capacity) && capacity > 0 ? `${capacity}%` : '--'
})

const batteryText = computed(() => {
  if (batteryCapacityText.value !== '--') return batteryCapacityText.value
  return batteryHealthText.value
})

const diskStats = computed(() => {
  if (!diskInfo.value) return null
  const total = numberValue(diskInfo.value.total)
  const used = numberValue(diskInfo.value.used)
  const avail = numberValue(diskInfo.value.avail)
  const percent = numberValue(diskInfo.value.percent)
  return { total, used, avail, percent }
})

const mccMnc = computed(() => {
  const imsi = String(info.value.imsi || '')
  return imsi.length >= 5 ? `${imsi.slice(0, 3)} / ${imsi.slice(3, 5)}` : '--'
})

const networkType = computed(() => text(modemBand.value.network_type || info.value.network_type))
const networkMode = computed(() => {
  const selected = text(info.value.select_network_mode, '')
  if (selected && selected !== 'N/A') return selected
  const raw = text(info.value.network_mode, '')
  return raw && !raw.startsWith('/') ? raw : '--'
})
const networkBand = computed(() => text(modemBand.value.band || info.value.network_band))
const arfcn = computed(() => numberValue(modemBand.value.arfcn) || '--')
const pci = computed(() => numberValue(modemBand.value.pci) || '--')
const rsrp = computed(() => numberValue(modemBand.value.rsrp))
const rsrq = computed(() => numberValue(modemBand.value.rsrq))
const sinr = computed(() => numberValue(modemBand.value.sinr))

const dataConnection = computed(() => {
  const raw = dataStatus.value
  if (!raw) return '未知'
  const d = raw.Data ?? raw.data ?? raw
  if (d === true || d.active === true || d.connected === true || d.state === 'connected' || d.status === 'connected') return '已连接'
  if (d === false || d.active === false || d.connected === false || d.state === 'disconnected' || d.status === 'disconnected') return '已断开'
  return text(d.state || d.status || d.connection || d.active, '未知')
})

const modemDetails = computed(() => [
  { label: '运营商', value: text(info.value.carrier), icon: 'fa-building', tone: 'violet' },
  { label: 'SIM 卡槽', value: text(info.value.sim_slot), icon: 'fa-sim-card', tone: 'green' },
  { label: '网络制式', value: networkType.value, icon: 'fa-tower-cell', tone: 'blue' },
  { label: '网络模式', value: networkMode.value, icon: 'fa-sliders', tone: 'slate' },
  { label: '当前频段', value: networkBand.value, icon: 'fa-broadcast-tower', tone: 'pink' },
  { label: '频点 ARFCN', value: arfcn.value, icon: 'fa-wave-square', tone: 'amber' },
  { label: '物理小区 PCI', value: pci.value, icon: 'fa-hashtag', tone: 'cyan' },
  { label: '信号原始值', value: text(info.value.signal_strength), icon: 'fa-signal', tone: 'green' },
  { label: 'MCC / MNC', value: mccMnc.value, icon: 'fa-globe', tone: 'indigo' },
  { label: 'QCI 等级', value: text(info.value.qci), icon: 'fa-layer-group', tone: 'orange' },
  { label: '下行签约速率', value: formatRate(info.value.downlink_rate), icon: 'fa-arrow-down', tone: 'green' },
  { label: '上行签约速率', value: formatRate(info.value.uplink_rate), icon: 'fa-arrow-up', tone: 'blue' },
  { label: '数据连接', value: dataConnection.value, icon: 'fa-network-wired', tone: 'cyan' },
  { label: '飞行模式', value: info.value.airplane_mode ? '已开启' : '已关闭', icon: 'fa-plane', tone: 'slate' },
  { label: 'IMEI', value: maskSensitive(info.value.imei, 'imei'), icon: 'fa-fingerprint', tone: 'blue', sensitive: 'imei', raw: info.value.imei },
  { label: 'IMSI', value: maskSensitive(info.value.imsi, 'imsi'), icon: 'fa-id-card', tone: 'violet', sensitive: 'imsi', raw: info.value.imsi },
  { label: 'ICCID', value: maskSensitive(info.value.iccid, 'iccid'), icon: 'fa-sim-card', tone: 'green', sensitive: 'iccid', raw: info.value.iccid },
  { label: '设备序列号', value: text(info.value.serial), icon: 'fa-barcode', tone: 'slate' }
])

const quickActions = [
  { label: 'WiFi 管理', desc: '名称 / 密码 / 客户端', icon: 'fa-wifi', menu: 'jinenwifi', tone: 'blue' },
  { label: '网络管理', desc: 'SIM / 信号 / 模式', icon: 'fa-network-wired', menu: 'network', tone: 'violet' },
  { label: '网络接口', desc: '网卡 / 流量 / 速率', icon: 'fa-ethernet', menu: 'netif', tone: 'cyan' },
  { label: 'AT 调试', desc: '底层指令查询', icon: 'fa-terminal', menu: 'at', tone: 'green' },
  { label: '插件商城', desc: '扩展功能', icon: 'fa-puzzle-piece', menu: 'plugins', tone: 'pink' },
  { label: '系统更新', desc: 'OTA / GitHub', icon: 'fa-cloud-download-alt', menu: 'update', tone: 'amber' }
]

async function fetchModem() {
  if (modemLoading.value) return
  modemLoading.value = true
  try {
    const bandRes = await getCurrentBand().catch(() => null)
    if (bandRes?.Code === 0 && bandRes.Data) currentBand.value = bandRes.Data
    const cellRes = await getCells().catch(() => null)
    if (cellRes?.Code === 0 && Array.isArray(cellRes.Data)) cells.value = cellRes.Data
    const dataRes = await getDataStatus().catch(() => null)
    if (dataRes) dataStatus.value = dataRes
    lastModemUpdate.value = new Date().toLocaleTimeString('zh-CN', { hour12: false })
  } finally {
    modemLoading.value = false
  }
}

async function fetchExtra() {
  if (extraLoading.value) return
  extraLoading.value = true
  try {
    const command = [
      "df -Pk / | awk 'NR==2 {print \"DISK \" $2, $3, $4, $5}'",
      "cat /proc/loadavg 2>/dev/null | awk '{print \"LOAD \" $1, $2, $3}'",
      'if command -v nproc >/dev/null 2>&1; then echo "CORES $(nproc)"; else echo "CORES $(grep -c ^processor /proc/cpuinfo 2>/dev/null)"; fi'
    ].join('; ')
    const res = await executeShell(command).catch(() => null)
    const output = String(res?.Data || '')

    const diskMatch = output.match(/DISK\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+%?)/)
    if (diskMatch) {
      diskInfo.value = {
        total: Number(diskMatch[1]) || 0,
        used: Number(diskMatch[2]) || 0,
        avail: Number(diskMatch[3]) || 0,
        percent: Number(diskMatch[4].replace('%', '')) || 0
      }
    }

    const loadMatch = output.match(/LOAD\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)/)
    if (loadMatch) {
      loadAverage.value = `${loadMatch[1]} / ${loadMatch[2]} / ${loadMatch[3]}`
    }

    const coreMatch = output.match(/CORES\s+(\d+)/)
    if (coreMatch) cpuCores.value = coreMatch[1]
  } finally {
    extraLoading.value = false
  }
}

async function handleClearCache() {
  if (clearingCache.value) return
  const ok = await confirm({
    title: '清理系统缓存',
    message: '将清理路由器临时缓存，不会删除 WiFi、插件或配置文件。确定继续吗？'
  })
  if (!ok) return
  clearingCache.value = true
  try {
    const result = await clearCache()
    if (result.status === 'success') success('系统缓存已清理')
    else throw new Error(result.message || '清理失败')
  } catch (err) {
    error('清理缓存失败：' + (err.message || '未知错误'))
  } finally {
    clearingCache.value = false
  }
}

function goPage(menu) {
  emit('navigate', menu)
}

function toggleSensitive(key) {
  visibleSensitive.value[key] = !visibleSensitive.value[key]
}

function handleAuthSuccess() {
  fetchModem()
  fetchExtra()
}

onMounted(() => {
  if (isLoggedIn()) {
    fetchModem()
    fetchExtra()
  }
  window.addEventListener('auth-success', handleAuthSuccess)
  modemTimer = setInterval(() => {
    if (isLoggedIn()) fetchModem()
  }, 10000)
  extraTimer = setInterval(() => {
    if (isLoggedIn()) fetchExtra()
  }, 15000)
})

onUnmounted(() => {
  if (modemTimer) clearInterval(modemTimer)
  if (extraTimer) clearInterval(extraTimer)
  window.removeEventListener('auth-success', handleAuthSuccess)
})
</script>

<template>
  <div class="monitor-shell">
    <section class="mon-hero">
      <div class="mon-hero-orb orb-a"></div>
      <div class="mon-hero-orb orb-b"></div>
      <div class="mon-hero-main">
        <div class="mon-hero-icon">
          <i class="fas fa-satellite-dish"></i>
        </div>
        <div class="min-w-0">
          <div class="mon-eyebrow">LIVE DEVICE TELEMETRY</div>
          <h2>进恩哥系统监控中心</h2>
          <p>
            <span class="mon-dot"></span>
            {{ text(info.carrier, '正在识别运营商') }} ·
            {{ networkType }} · {{ networkBand }} ·
            更新于 {{ lastModemUpdate || '--:--:--' }}
          </p>
        </div>
      </div>
      <div class="mon-hero-right">
        <div class="mon-signal">
          <div class="mon-bars">
            <i v-for="i in 4" :key="i" :class="['bar', { on: signalBars >= i }, `tone-${signalTone(signalDbm)}`]"></i>
          </div>
          <div>
            <strong>{{ signalDbm ? signalDbm + ' dBm' : '-- dBm' }}</strong>
            <span>{{ signalPercent ? signalPercent + '% 信号' : '等待 Modem 数据' }}</span>
          </div>
        </div>
        <button class="mon-icon-btn" @click="fetchModem" :disabled="modemLoading" title="刷新 Modem 信息">
          <i :class="['fas', modemLoading ? 'fa-spinner fa-spin' : 'fa-sync-alt']"></i>
        </button>
      </div>
    </section>

    <section class="mon-kpi-grid">
      <article class="mon-kpi-card">
        <div class="mon-ring" :style="{ '--p': cpuPercent }">
          <svg viewBox="0 0 120 120">
            <circle class="ring-bg" cx="60" cy="60" r="50"></circle>
            <circle class="ring-fg ring-cpu" cx="60" cy="60" r="50" :stroke-dasharray="314.16" :stroke-dashoffset="314.16 * (1 - cpuPercent / 100)"></circle>
          </svg>
          <div class="ring-text"><strong>{{ cpuPercent }}%</strong><span>CPU</span></div>
        </div>
        <div class="mon-kpi-info">
          <h3>处理器性能</h3>
          <p>{{ cpuCores ? cpuCores + ' 核心' : '核心数读取中' }} · {{ loadAverage || '负载 --' }}</p>
          <div class="mon-mini-bar"><i :style="{ width: cpuPercent + '%' }"></i></div>
        </div>
      </article>

      <article class="mon-kpi-card">
        <div class="mon-ring" :style="{ '--p': memoryStats.percent }">
          <svg viewBox="0 0 120 120">
            <circle class="ring-bg" cx="60" cy="60" r="50"></circle>
            <circle class="ring-fg ring-mem" cx="60" cy="60" r="50" :stroke-dasharray="314.16" :stroke-dashoffset="314.16 * (1 - memoryStats.percent / 100)"></circle>
          </svg>
          <div class="ring-text"><strong>{{ memoryStats.percent }}%</strong><span>内存</span></div>
        </div>
        <div class="mon-kpi-info">
          <h3>内存使用</h3>
          <p>{{ memoryStats.used }} / {{ memoryStats.total }} MB · 缓存 {{ memoryStats.cached }} MB</p>
          <div class="mon-mini-bar mem"><i :style="{ width: memoryStats.percent + '%' }"></i></div>
        </div>
      </article>

      <article class="mon-kpi-card">
        <div class="mon-ring" :style="{ '--p': diskStats?.percent || 0 }">
          <svg viewBox="0 0 120 120">
            <circle class="ring-bg" cx="60" cy="60" r="50"></circle>
            <circle class="ring-fg ring-disk" cx="60" cy="60" r="50" :stroke-dasharray="314.16" :stroke-dashoffset="314.16 * (1 - (diskStats?.percent || 0) / 100)"></circle>
          </svg>
          <div class="ring-text"><strong>{{ diskStats ? diskStats.percent + '%' : '--' }}</strong><span>存储</span></div>
        </div>
        <div class="mon-kpi-info">
          <h3>系统存储</h3>
          <p>{{ diskStats ? formatBytes(diskStats.used) + ' / ' + formatBytes(diskStats.total) : '正在读取 / 分区' }}</p>
          <div class="mon-mini-bar disk"><i :style="{ width: (diskStats?.percent || 0) + '%' }"></i></div>
        </div>
      </article>

      <article class="mon-kpi-card mon-temp-card">
        <div class="mon-temp-icon">
          <i class="fas fa-temperature-half"></i>
        </div>
        <div class="mon-kpi-info">
          <h3>设备温度</h3>
          <strong class="mon-big-value">{{ temperature }}</strong>
          <p>电源：{{ powerText }} · 电量 {{ batteryText }}</p>
          <div class="mon-mini-bar temp"><i :style="{ width: Math.min(100, Math.max(4, numberValue(info.thermal_temp) * 1.6)) + '%' }"></i></div>
        </div>
      </article>
    </section>

    <section class="mon-grid">
      <article class="mon-panel mon-modem-panel">
        <header class="mon-panel-head">
          <div class="mon-title-icon violet"><i class="fas fa-broadcast-tower"></i></div>
          <div>
            <h3>Modem 蜂窝信息</h3>
            <p>运营商、小区、信号质量、SIM 标识与签约速率</p>
          </div>
          <span class="mon-live-badge"><i></i>实时</span>
        </header>

        <div class="mon-signal-grid">
          <div class="signal-meter" :class="`tone-${signalTone(rsrp)}`">
            <div class="meter-head"><span>RSRP</span><strong>{{ rsrp ? rsrp.toFixed(1) : '--' }}</strong><em>dBm</em></div>
            <div class="meter-track"><i :style="{ width: rsrp ? Math.min(100, Math.max(8, ((rsrp + 115) / 40) * 100)) + '%' : '0%' }"></i></div>
            <p>参考信号接收功率</p>
          </div>
          <div class="signal-meter" :class="`tone-${qualityTone(rsrq, -10, -15)}`">
            <div class="meter-head"><span>RSRQ</span><strong>{{ rsrq ? rsrq.toFixed(1) : '--' }}</strong><em>dB</em></div>
            <div class="meter-track"><i :style="{ width: rsrq ? Math.min(100, Math.max(8, ((rsrq + 20) / 12) * 100)) + '%' : '0%' }"></i></div>
            <p>参考信号接收质量</p>
          </div>
          <div class="signal-meter" :class="`tone-${qualityTone(sinr, 13, 0)}`">
            <div class="meter-head"><span>SINR</span><strong>{{ sinr ? sinr.toFixed(1) : '--' }}</strong><em>dB</em></div>
            <div class="meter-track"><i :style="{ width: sinr ? Math.min(100, Math.max(8, ((sinr + 5) / 30) * 100)) + '%' : '0%' }"></i></div>
            <p>信噪比与干扰水平</p>
          </div>
        </div>

        <div v-if="servingCell" class="mon-cell-banner">
          <div class="mon-cell-icon"><i class="fas fa-satellite-dish"></i></div>
          <div class="min-w-0 flex-1">
            <h4>当前服务小区</h4>
            <p>{{ text(servingCell.rat) }} · {{ text(servingCell.band) }} · ARFCN {{ text(servingCell.arfcn) }} · PCI {{ text(servingCell.pci) }}</p>
          </div>
          <span class="mon-pill good">已驻留</span>
        </div>

        <div class="mon-detail-grid">
          <div v-for="item in modemDetails" :key="item.label" class="mon-detail-item">
            <span class="detail-icon" :class="`tone-bg-${item.tone}`"><i :class="['fas', item.icon]"></i></span>
            <div class="min-w-0 flex-1">
              <p>{{ item.label }}</p>
              <strong :title="item.raw || item.value">{{ item.value }}</strong>
            </div>
            <button v-if="item.sensitive" class="mon-mini-btn" @click="toggleSensitive(item.sensitive)" :title="visibleSensitive[item.sensitive] ? '隐藏' : '显示'">
              <i :class="['fas text-xs', visibleSensitive[item.sensitive] ? 'fa-eye-slash' : 'fa-eye']"></i>
            </button>
            <button v-if="item.raw" class="mon-mini-btn" @click="copyText(item.raw, item.label)" title="复制">
              <i class="fas fa-copy text-xs"></i>
            </button>
          </div>
        </div>
      </article>

      <div class="mon-right-col">
        <article class="mon-panel">
          <header class="mon-panel-head">
            <div class="mon-title-icon cyan"><i class="fas fa-microchip"></i></div>
            <div>
              <h3>系统性能</h3>
              <p>CPU、内存、存储与运行状态</p>
            </div>
          </header>

          <div class="mon-performance-list">
            <div class="performance-row">
              <div><span>CPU 使用率</span><strong>{{ cpuPercent }}%</strong></div>
              <div class="progress"><i class="cpu" :style="{ width: cpuPercent + '%' }"></i></div>
            </div>
            <div class="performance-row">
              <div><span>内存占用</span><strong>{{ memoryStats.percent }}%</strong></div>
              <div class="progress"><i class="mem" :style="{ width: memoryStats.percent + '%' }"></i></div>
            </div>
            <div class="performance-row">
              <div><span>存储占用</span><strong>{{ diskStats ? diskStats.percent + '%' : '--' }}</strong></div>
              <div class="progress"><i class="disk" :style="{ width: (diskStats?.percent || 0) + '%' }"></i></div>
            </div>
            <div class="performance-row">
              <div><span>运行时间</span><strong>{{ formatUptime(info.uptime) }}</strong></div>
              <div class="progress static"><i style="width:100%"></i></div>
            </div>
          </div>

          <div class="mon-actions">
            <button class="mon-action-btn" @click="fetchModem" :disabled="modemLoading">
              <i :class="['fas', modemLoading ? 'fa-spinner fa-spin' : 'fa-sync-alt']"></i>刷新 Modem
            </button>
            <button class="mon-action-btn" @click="fetchExtra" :disabled="extraLoading">
              <i :class="['fas', extraLoading ? 'fa-spinner fa-spin' : 'fa-hard-drive']"></i>刷新存储
            </button>
            <button class="mon-action-btn warning" @click="handleClearCache" :disabled="clearingCache">
              <i :class="['fas', clearingCache ? 'fa-spinner fa-spin' : 'fa-broom']"></i>清理缓存
            </button>
          </div>
        </article>

        <article class="mon-panel">
          <header class="mon-panel-head">
            <div class="mon-title-icon green"><i class="fas fa-bolt"></i></div>
            <div>
              <h3>快捷功能</h3>
              <p>直达常用管理页面</p>
            </div>
          </header>
          <div class="mon-quick-grid">
            <button v-for="action in quickActions" :key="action.menu" class="mon-quick-item" @click="goPage(action.menu)">
              <span class="quick-icon" :class="`tone-bg-${action.tone}`"><i :class="['fas', action.icon]"></i></span>
              <strong>{{ action.label }}</strong>
              <small>{{ action.desc }}</small>
            </button>
          </div>
        </article>
      </div>
    </section>

    <section class="mon-panel mon-system-panel">
      <header class="mon-panel-head">
        <div class="mon-title-icon indigo"><i class="fas fa-info-circle"></i></div>
        <div>
          <h3>系统详情</h3>
          <p>主机、内核、版本、电源与设备标识</p>
        </div>
      </header>
      <div class="mon-system-grid">
        <div><span>主机名</span><strong>{{ text(info.hostname) }}</strong></div>
        <div><span>系统名称</span><strong>{{ text(info.sysname) }}</strong></div>
        <div><span>架构</span><strong>{{ text(info.machine) }}</strong></div>
        <div><span>内核版本</span><strong class="mon-mono">{{ text(info.release) }}</strong></div>
        <div><span>系统版本</span><strong class="mon-mono">{{ text(info.version) }}</strong></div>
        <div><span>运行时间</span><strong>{{ formatUptime(info.uptime) }}</strong></div>
        <div><span>电源状态</span><strong>{{ powerText }}</strong></div>
        <div><span>电池健康</span><strong>{{ batteryHealthText }}</strong></div>
        <div><span>电池电量</span><strong>{{ batteryCapacityText }}</strong></div>
        <div><span>桥接状态</span><strong>{{ text(info.bridge_status) }}</strong></div>
        <div><span>网络模式</span><strong>{{ networkMode }}</strong></div>
        <div><span>系统序列号</span><strong class="mon-mono">{{ text(info.serial) }}</strong></div>
      </div>
    </section>
  </div>
</template>

<style scoped>
.monitor-shell {
  display: flex;
  flex-direction: column;
  gap: 18px;
}

.mon-hero,
.mon-panel,
.mon-kpi-card {
  position: relative;
  overflow: hidden;
  border: 1px solid rgba(148, 163, 184, .22);
  background: rgba(255, 255, 255, .78);
  box-shadow: 0 18px 45px rgba(15, 23, 42, .08);
  backdrop-filter: blur(20px);
  -webkit-backdrop-filter: blur(20px);
}

.dark .mon-hero,
.dark .mon-panel,
.dark .mon-kpi-card {
  border-color: rgba(255, 255, 255, .10);
  background: linear-gradient(145deg, rgba(15, 23, 42, .82), rgba(30, 27, 75, .62));
  box-shadow: 0 20px 55px rgba(0, 0, 0, .28);
}

.mon-hero {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 18px;
  min-height: 132px;
  padding: 22px;
  border-radius: 28px;
}

.mon-hero::before {
  content: "";
  position: absolute;
  inset: 0;
  background:
    linear-gradient(120deg, rgba(236, 72, 153, .16), transparent 32%),
    linear-gradient(120deg, transparent 48%, rgba(6, 182, 212, .16)),
    linear-gradient(120deg, transparent 68%, rgba(99, 102, 241, .18));
  pointer-events: none;
}

.mon-hero-orb {
  position: absolute;
  width: 260px;
  height: 260px;
  border-radius: 50%;
  filter: blur(46px);
  opacity: .45;
  pointer-events: none;
}

.orb-a { right: 12%; top: -170px; background: #ec4899; animation: floatOrb 8s ease-in-out infinite; }
.orb-b { left: 38%; bottom: -190px; background: #06b6d4; animation: floatOrb 10s ease-in-out infinite reverse; }

@keyframes floatOrb {
  0%, 100% { transform: translate3d(0, 0, 0) scale(1); }
  50% { transform: translate3d(24px, 18px, 0) scale(1.12); }
}

.mon-hero-main,
.mon-hero-right {
  position: relative;
  z-index: 1;
  display: flex;
  align-items: center;
  gap: 16px;
  min-width: 0;
}

.mon-hero-icon {
  display: grid;
  place-items: center;
  width: 62px;
  height: 62px;
  flex: 0 0 auto;
  border-radius: 21px;
  color: #fff;
  font-size: 25px;
  background: linear-gradient(135deg, #ec4899, #8b5cf6, #06b6d4);
  box-shadow: 0 16px 34px rgba(139, 92, 246, .34);
}

.mon-eyebrow {
  margin-bottom: 4px;
  color: #7c3aed;
  font-size: 11px;
  font-weight: 950;
  letter-spacing: .22em;
}

.dark .mon-eyebrow { color: #c4b5fd; }

.mon-hero h2 {
  margin: 0;
  color: #0f172a;
  font-size: clamp(22px, 3vw, 34px);
  font-weight: 950;
  letter-spacing: .03em;
  background: linear-gradient(90deg, #db2777, #d97706, #0891b2, #4f46e5);
  background-size: 280% 100%;
  -webkit-background-clip: text;
  background-clip: text;
  color: transparent;
  animation: monText 8s linear infinite;
}

.dark .mon-hero h2 { color: transparent; }

@keyframes monText { to { background-position: 280% 50%; } }

.mon-hero p {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 8px 0 0;
  color: #64748b;
  font-size: 13px;
  font-weight: 700;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.dark .mon-hero p { color: rgba(226, 232, 240, .66); }

.mon-dot {
  width: 8px;
  height: 8px;
  flex: 0 0 auto;
  border-radius: 50%;
  background: #22c55e;
  box-shadow: 0 0 0 5px rgba(34, 197, 94, .14), 0 0 16px #22c55e;
}

.mon-hero-right { flex: 0 0 auto; }

.mon-signal {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 10px 14px;
  border-radius: 18px;
  border: 1px solid rgba(148, 163, 184, .24);
  background: rgba(255, 255, 255, .56);
}

.dark .mon-signal { background: rgba(2, 6, 23, .34); }

.mon-signal strong {
  display: block;
  color: #0f172a;
  font-size: 16px;
  font-variant-numeric: tabular-nums;
}

.dark .mon-signal strong { color: #fff; }

.mon-signal span {
  display: block;
  margin-top: 2px;
  color: #64748b;
  font-size: 11px;
  font-weight: 700;
}

.dark .mon-signal span { color: rgba(226, 232, 240, .58); }

.mon-bars { display: flex; align-items: flex-end; gap: 4px; height: 34px; }
.mon-bars .bar { width: 7px; border-radius: 999px; background: rgba(148, 163, 184, .28); }
.mon-bars .bar:nth-child(1) { height: 11px; }
.mon-bars .bar:nth-child(2) { height: 18px; }
.mon-bars .bar:nth-child(3) { height: 25px; }
.mon-bars .bar:nth-child(4) { height: 33px; }
.mon-bars .bar.on.tone-good, .mon-bars .bar.on.tone-great { background: #22c55e; box-shadow: 0 0 12px rgba(34,197,94,.55); }
.mon-bars .bar.on.tone-warn { background: #f59e0b; box-shadow: 0 0 12px rgba(245,158,11,.55); }
.mon-bars .bar.on.tone-bad { background: #ef4444; box-shadow: 0 0 12px rgba(239,68,68,.55); }

.mon-icon-btn,
.mon-mini-btn {
  display: grid;
  place-items: center;
  border: 1px solid rgba(148, 163, 184, .24);
  background: rgba(255,255,255,.58);
  color: #475569;
  cursor: pointer;
  transition: .2s ease;
}

.dark .mon-icon-btn,
.dark .mon-mini-btn {
  border-color: rgba(255,255,255,.12);
  background: rgba(255,255,255,.07);
  color: #cbd5e1;
}

.mon-icon-btn { width: 44px; height: 44px; border-radius: 15px; font-size: 15px; }
.mon-icon-btn:hover, .mon-mini-btn:hover { transform: translateY(-2px); color: #7c3aed; border-color: rgba(124,58,237,.38); }
.mon-icon-btn:disabled { opacity: .55; cursor: wait; transform: none; }

.mon-kpi-grid {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 14px;
}

.mon-kpi-card {
  display: flex;
  align-items: center;
  gap: 14px;
  min-height: 132px;
  padding: 18px;
  border-radius: 24px;
  transition: transform .25s ease, box-shadow .25s ease;
}

.mon-kpi-card:hover { transform: translateY(-4px); box-shadow: 0 24px 55px rgba(99,102,241,.18); }

.mon-ring {
  position: relative;
  width: 88px;
  height: 88px;
  flex: 0 0 auto;
}

.mon-ring svg { width: 100%; height: 100%; transform: rotate(-90deg); }
.ring-bg { fill: none; stroke: rgba(148,163,184,.20); stroke-width: 10; }
.ring-fg { fill: none; stroke-width: 10; stroke-linecap: round; transition: stroke-dashoffset .8s ease; }
.ring-cpu { stroke: url(#cpuGrad); stroke: #f97316; }
.ring-mem { stroke: #06b6d4; }
.ring-disk { stroke: #8b5cf6; }
.ring-text { position: absolute; inset: 0; display: grid; place-content: center; text-align: center; }
.ring-text strong { color: #0f172a; font-size: 18px; font-weight: 950; line-height: 1; }
.ring-text span { margin-top: 4px; color: #94a3b8; font-size: 10px; font-weight: 800; }
.dark .ring-text strong { color: #fff; }

.mon-kpi-info { min-width: 0; flex: 1; }
.mon-kpi-info h3 { margin: 0 0 6px; color: #334155; font-size: 14px; font-weight: 900; }
.dark .mon-kpi-info h3 { color: #e2e8f0; }
.mon-kpi-info p { margin: 0 0 10px; color: #64748b; font-size: 11px; line-height: 1.5; }
.dark .mon-kpi-info p { color: rgba(226,232,240,.58); }

.mon-mini-bar,
.progress {
  height: 8px;
  overflow: hidden;
  border-radius: 999px;
  background: rgba(148,163,184,.20);
}

.mon-mini-bar i,
.progress i {
  display: block;
  height: 100%;
  border-radius: inherit;
  background: linear-gradient(90deg, #f97316, #ec4899);
  box-shadow: 0 0 12px rgba(236,72,153,.35);
  transition: width .8s ease;
}
.mon-mini-bar.mem i, .progress i.mem { background: linear-gradient(90deg, #06b6d4, #3b82f6); }
.mon-mini-bar.disk i, .progress i.disk { background: linear-gradient(90deg, #8b5cf6, #d946ef); }
.mon-mini-bar.temp i { background: linear-gradient(90deg, #22c55e, #f59e0b, #ef4444); }

.mon-temp-card { gap: 14px; }
.mon-temp-icon {
  display: grid;
  place-items: center;
  width: 64px;
  height: 64px;
  flex: 0 0 auto;
  border-radius: 20px;
  color: #fff;
  font-size: 25px;
  background: linear-gradient(135deg, #f59e0b, #ef4444);
  box-shadow: 0 14px 30px rgba(239,68,68,.28);
}
.mon-big-value { display: block; margin: 2px 0 5px; color: #0f172a; font-size: 25px; font-weight: 950; }
.dark .mon-big-value { color: #fff; }

.mon-grid {
  display: grid;
  grid-template-columns: minmax(0, 1.55fr) minmax(320px, .85fr);
  gap: 16px;
  align-items: start;
}

.mon-panel { border-radius: 26px; padding: 20px; }
.mon-panel-head { display: flex; align-items: center; gap: 13px; margin-bottom: 18px; }
.mon-panel-head h3 { margin: 0; color: #0f172a; font-size: 18px; font-weight: 950; }
.dark .mon-panel-head h3 { color: #fff; }
.mon-panel-head p { margin: 4px 0 0; color: #64748b; font-size: 12px; }
.dark .mon-panel-head p { color: rgba(226,232,240,.58); }

.mon-title-icon {
  display: grid;
  place-items: center;
  width: 44px;
  height: 44px;
  flex: 0 0 auto;
  border-radius: 15px;
  color: #fff;
  font-size: 17px;
  box-shadow: 0 12px 26px rgba(15,23,42,.16);
}
.mon-title-icon.violet { background: linear-gradient(135deg, #8b5cf6, #d946ef); }
.mon-title-icon.cyan { background: linear-gradient(135deg, #06b6d4, #3b82f6); }
.mon-title-icon.green { background: linear-gradient(135deg, #22c55e, #14b8a6); }
.mon-title-icon.indigo { background: linear-gradient(135deg, #6366f1, #0ea5e9); }

.mon-live-badge {
  margin-left: auto;
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 7px 11px;
  border-radius: 999px;
  color: #16a34a;
  background: rgba(34,197,94,.12);
  font-size: 11px;
  font-weight: 950;
}
.mon-live-badge i { width: 7px; height: 7px; border-radius: 50%; background: #22c55e; animation: pulseDot 1.4s infinite; }
@keyframes pulseDot { 50% { box-shadow: 0 0 0 7px rgba(34,197,94,0); } }

.mon-signal-grid { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px; margin-bottom: 14px; }
.signal-meter { padding: 14px; border-radius: 18px; border: 1px solid rgba(148,163,184,.20); background: rgba(255,255,255,.50); }
.dark .signal-meter { background: rgba(2,6,23,.28); }
.meter-head { display: flex; align-items: baseline; gap: 6px; }
.meter-head span { color: #64748b; font-size: 11px; font-weight: 900; letter-spacing: .08em; }
.meter-head strong { margin-left: auto; color: #0f172a; font-size: 21px; font-weight: 950; font-variant-numeric: tabular-nums; }
.dark .meter-head strong { color: #fff; }
.meter-head em { color: #94a3b8; font-size: 10px; font-style: normal; font-weight: 800; }
.meter-track { height: 7px; margin: 11px 0 8px; overflow: hidden; border-radius: 999px; background: rgba(148,163,184,.20); }
.meter-track i { display: block; height: 100%; border-radius: inherit; transition: width .8s ease; }
.signal-meter p { margin: 0; color: #94a3b8; font-size: 10px; font-weight: 700; }
.signal-meter.tone-good .meter-track i { background: linear-gradient(90deg,#22c55e,#84cc16); }
.signal-meter.tone-great .meter-track i { background: linear-gradient(90deg,#06b6d4,#3b82f6); }
.signal-meter.tone-warn .meter-track i { background: linear-gradient(90deg,#f59e0b,#f97316); }
.signal-meter.tone-bad .meter-track i { background: linear-gradient(90deg,#ef4444,#ec4899); }
.signal-meter.tone-muted .meter-track i { background: #94a3b8; }
.signal-meter.tone-good strong { color: #16a34a; }
.signal-meter.tone-great strong { color: #0891b2; }
.signal-meter.tone-warn strong { color: #d97706; }
.signal-meter.tone-bad strong { color: #dc2626; }

.mon-cell-banner {
  display: flex;
  align-items: center;
  gap: 12px;
  margin-bottom: 14px;
  padding: 13px 15px;
  border-radius: 18px;
  border: 1px solid rgba(139,92,246,.22);
  background: linear-gradient(90deg, rgba(139,92,246,.12), rgba(6,182,212,.08));
}
.mon-cell-icon { display: grid; place-items: center; width: 40px; height: 40px; border-radius: 14px; color: #fff; background: linear-gradient(135deg,#8b5cf6,#06b6d4); }
.mon-cell-banner h4 { margin: 0 0 3px; color: #0f172a; font-size: 14px; font-weight: 950; }
.dark .mon-cell-banner h4 { color: #fff; }
.mon-cell-banner p { margin: 0; color: #64748b; font-size: 12px; }
.dark .mon-cell-banner p { color: rgba(226,232,240,.62); }
.mon-pill { padding: 6px 10px; border-radius: 999px; font-size: 11px; font-weight: 950; }
.mon-pill.good { color: #16a34a; background: rgba(34,197,94,.13); }

.mon-detail-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; }
.mon-detail-item {
  display: flex;
  align-items: center;
  gap: 10px;
  min-width: 0;
  padding: 11px;
  border: 1px solid rgba(148,163,184,.16);
  border-radius: 16px;
  background: rgba(255,255,255,.42);
  transition: .2s ease;
}
.dark .mon-detail-item { background: rgba(2,6,23,.24); border-color: rgba(255,255,255,.07); }
.mon-detail-item:hover { transform: translateY(-2px); border-color: rgba(99,102,241,.30); }
.detail-icon { display: grid; place-items: center; width: 34px; height: 34px; flex: 0 0 auto; border-radius: 12px; color: #fff; font-size: 12px; }
.tone-bg-blue { background: linear-gradient(135deg,#3b82f6,#06b6d4); }
.tone-bg-violet { background: linear-gradient(135deg,#8b5cf6,#d946ef); }
.tone-bg-green { background: linear-gradient(135deg,#22c55e,#14b8a6); }
.tone-bg-pink { background: linear-gradient(135deg,#ec4899,#f43f5e); }
.tone-bg-amber { background: linear-gradient(135deg,#f59e0b,#f97316); }
.tone-bg-cyan { background: linear-gradient(135deg,#06b6d4,#0ea5e9); }
.tone-bg-indigo { background: linear-gradient(135deg,#6366f1,#8b5cf6); }
.tone-bg-orange { background: linear-gradient(135deg,#f97316,#ef4444); }
.tone-bg-slate { background: linear-gradient(135deg,#64748b,#334155); }
.mon-detail-item p { margin: 0 0 3px; color: #94a3b8; font-size: 10px; font-weight: 850; }
.mon-detail-item strong { display: block; overflow: hidden; color: #1e293b; font-size: 12px; font-weight: 900; text-overflow: ellipsis; white-space: nowrap; }
.dark .mon-detail-item strong { color: #e2e8f0; }
.mon-mini-btn { width: 28px; height: 28px; flex: 0 0 auto; border-radius: 9px; }

.mon-right-col { display: flex; flex-direction: column; gap: 16px; }
.mon-performance-list { display: flex; flex-direction: column; gap: 15px; }
.performance-row > div:first-child { display: flex; justify-content: space-between; gap: 12px; margin-bottom: 8px; color: #64748b; font-size: 12px; font-weight: 850; }
.dark .performance-row > div:first-child { color: rgba(226,232,240,.62); }
.performance-row strong { color: #0f172a; font-variant-numeric: tabular-nums; }
.dark .performance-row strong { color: #fff; }
.progress { height: 10px; }
.progress.static i { background: linear-gradient(90deg,#64748b,#94a3b8); opacity: .45; }

.mon-actions { display: grid; grid-template-columns: repeat(3, 1fr); gap: 9px; margin-top: 18px; }
.mon-action-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 7px;
  padding: 10px 8px;
  border: 1px solid rgba(99,102,241,.22);
  border-radius: 13px;
  color: #4f46e5;
  background: rgba(99,102,241,.10);
  font-size: 12px;
  font-weight: 900;
  cursor: pointer;
  transition: .2s ease;
}
.dark .mon-action-btn { color: #c4b5fd; }
.mon-action-btn:hover { transform: translateY(-2px); background: rgba(99,102,241,.18); }
.mon-action-btn.warning { color: #d97706; border-color: rgba(245,158,11,.25); background: rgba(245,158,11,.11); }
.mon-action-btn:disabled { opacity: .55; cursor: wait; transform: none; }

.mon-quick-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px; }
.mon-quick-item {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: 8px;
  padding: 14px;
  border: 1px solid rgba(148,163,184,.18);
  border-radius: 18px;
  background: rgba(255,255,255,.42);
  text-align: left;
  cursor: pointer;
  transition: .22s ease;
}
.dark .mon-quick-item { background: rgba(2,6,23,.25); border-color: rgba(255,255,255,.07); }
.mon-quick-item:hover { transform: translateY(-3px); border-color: rgba(99,102,241,.36); box-shadow: 0 16px 34px rgba(99,102,241,.14); }
.quick-icon { display: grid; place-items: center; width: 38px; height: 38px; border-radius: 13px; color: #fff; font-size: 14px; }
.mon-quick-item strong { color: #0f172a; font-size: 13px; font-weight: 950; }
.dark .mon-quick-item strong { color: #fff; }
.mon-quick-item small { color: #94a3b8; font-size: 10px; font-weight: 700; }

.mon-system-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 10px; }
.mon-system-grid > div { padding: 13px; border-radius: 16px; background: rgba(255,255,255,.42); border: 1px solid rgba(148,163,184,.16); min-width: 0; }
.dark .mon-system-grid > div { background: rgba(2,6,23,.24); border-color: rgba(255,255,255,.07); }
.mon-system-grid span { display: block; margin-bottom: 6px; color: #94a3b8; font-size: 10px; font-weight: 850; }
.mon-system-grid strong { display: block; overflow: hidden; color: #1e293b; font-size: 12px; font-weight: 900; text-overflow: ellipsis; white-space: nowrap; }
.dark .mon-system-grid strong { color: #e2e8f0; }
.mon-mono { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }

@media (max-width: 1180px) {
  .mon-kpi-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .mon-grid { grid-template-columns: 1fr; }
  .mon-system-grid { grid-template-columns: repeat(3, minmax(0, 1fr)); }
}

@media (max-width: 720px) {
  .monitor-shell { gap: 13px; }
  .mon-hero { align-items: flex-start; flex-direction: column; padding: 17px; border-radius: 22px; }
  .mon-hero-right { width: 100%; justify-content: space-between; }
  .mon-hero-main { gap: 12px; }
  .mon-hero-icon { width: 50px; height: 50px; border-radius: 17px; font-size: 20px; }
  .mon-hero p { white-space: normal; }
  .mon-kpi-grid { grid-template-columns: 1fr; }
  .mon-kpi-card { min-height: 116px; }
  .mon-signal-grid { grid-template-columns: 1fr; }
  .mon-detail-grid { grid-template-columns: 1fr; }
  .mon-actions { grid-template-columns: 1fr; }
  .mon-quick-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .mon-system-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); }
  .mon-panel { padding: 16px; border-radius: 22px; }
}
</style>
