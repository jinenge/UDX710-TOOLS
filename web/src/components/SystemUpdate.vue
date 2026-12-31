<script setup>
import { ref, computed, onMounted } from 'vue'
import { useI18n } from 'vue-i18n'
import { useToast } from '../composables/useToast'
import { useConfirm } from '../composables/useConfirm'
import { useApi, authFetch } from '../composables/useApi'
import { APP_VERSION, GITHUB_RELEASES_URL, accelerateGithubDownloadUrl, checkAppUpdate } from '../composables/useGithubRelease'

const { t } = useI18n()
const api = useApi()

const { success, error } = useToast()
const { confirm } = useConfirm()

// 更新模式: 'url' | 'file'
const updateMode = ref('file')
const updateUrl = ref('')
const selectedFile = ref(null)
const fileName = ref('')
const fileSize = ref(0)
const isDragging = ref(false)

// 更新状态
const checking = ref(false)
const uploading = ref(false)
const installing = ref(false)
const uploadProgress = ref(0)
const installProgress = ref(0)
const installStage = ref('')
const currentVersion = ref('')
const latestVersion = ref('')
const updateAvailable = ref(false)
const updateLog = ref([])
const releaseInfo = ref(null)
const releasesUrl = ref(GITHUB_RELEASES_URL)

// 计算属性
const canUpdate = computed(() => {
  if (updateMode.value === 'file') return selectedFile.value !== null
  return updateUrl.value.trim() !== '' && (updateUrl.value.startsWith('http://') || updateUrl.value.startsWith('https://'))
})

const formattedFileSize = computed(() => {
  if (fileSize.value < 1024) return fileSize.value + ' B'
  if (fileSize.value < 1024 * 1024) return (fileSize.value / 1024).toFixed(1) + ' KB'
  return (fileSize.value / (1024 * 1024)).toFixed(2) + ' MB'
})

// 文件选择
function handleFileSelect(event) {
  const file = event.target.files?.[0]
  if (file) validateAndSetFile(file)
}

function handleDrop(event) {
  isDragging.value = false
  const file = event.dataTransfer?.files?.[0]
  if (file) validateAndSetFile(file)
}

function validateAndSetFile(file) {
  if (!file.name.endsWith('.zip')) {
    error(t('update.selectZipFile'))
    return
  }
  if (file.size > 100 * 1024 * 1024) {
    error(t('update.fileTooLarge'))
    return
  }
  selectedFile.value = file
  fileName.value = file.name
  fileSize.value = file.size
  success(t('update.fileSelected') + ': ' + file.name)
}

function clearFile() {
  selectedFile.value = null
  fileName.value = ''
  fileSize.value = 0
}


// 进恩哥版版本号由前端统一维护，避免旧后端接口返回 2.3.5 覆盖 v4.0.0。
async function fetchCurrentVersion() {
  currentVersion.value = APP_VERSION
}

function formatReleaseNotes(notes) {
  const text = String(notes || '').trim()
  if (!text) return ''
  return text.length > 600 ? `${text.slice(0, 600)}...` : text
}

function useZipAsset(asset) {
  if (!asset?.downloadUrl) return
  updateMode.value = 'url'
  updateUrl.value = accelerateGithubDownloadUrl(asset.downloadUrl)
  addLog(t('update.useZipUpdate') + ': ' + asset.name)
}

// 检查更新：直接读取 jinenge/UDX710-TOOLS 的 GitHub Releases。
async function checkUpdate() {
  checking.value = true
  updateLog.value = []
  releaseInfo.value = null
  addLog(t('update.connectingServer'))

  try {
    const data = await checkAppUpdate()
    addLog(t('update.checkingLatest'))
    currentVersion.value = data.current_version
    releasesUrl.value = data.release?.htmlUrl || GITHUB_RELEASES_URL
    releaseInfo.value = data.release

    if (data.no_release) {
      latestVersion.value = ''
      updateAvailable.value = false
      updateMode.value = 'file'
      updateUrl.value = ''
      addLog(t('update.noRelease'))
      addLog(t('update.noReleaseHint'))
      success(t('update.noRelease'))
      return
    }

    latestVersion.value = data.latest_version

    if (data.has_update) {
      updateAvailable.value = true
      updateMode.value = 'url'
      updateUrl.value = accelerateGithubDownloadUrl(data.url || '')
      addLog(t('update.foundNewVersion') + ': v' + data.latest_version)
      const notes = formatReleaseNotes(data.changelog)
      if (notes) addLog(t('update.updateContent') + ': ' + notes)
      success(t('update.foundNewVersion') + ' v' + data.latest_version)
    } else {
      updateAvailable.value = false
      // 同版本不弹出远程更新地址，只保留手动上传本地 OTA 的入口。
      updateMode.value = 'file'
      updateUrl.value = ''
      addLog(t('update.alreadyLatest') + ': v' + data.current_version)
      success(t('update.alreadyLatest'))
    }
  } catch (e) {
    const message = e?.githubMessage || e?.message || t('toast.networkError')
    addLog(t('update.checkFailed') + ': ' + message)
    error(t('update.checkFailed') + ': ' + message)
  } finally {
    checking.value = false
  }
}

// 开始更新
async function startUpdate() {
  if (!canUpdate.value) return
  
  const confirmed = await confirm({
    title: t('update.title'),
    message: updateMode.value === 'file' 
      ? t('update.confirmFileUpdate', { filename: fileName.value })
      : t('update.confirmUrlUpdate'),
    danger: true
  })
  if (!confirmed) return

  uploading.value = true
  uploadProgress.value = 0
  updateLog.value = []
  
  try {
    // 步骤1: 上传或下载
    if (updateMode.value === 'file') {
      addLog(t('update.uploadingPackage'))
      const formData = new FormData()
      formData.append('file', selectedFile.value)
      
      const uploadRes = await authFetch('/api/update/upload', {
        method: 'POST',
        body: formData
      })
      const uploadData = await uploadRes.json()
      
      if (uploadData.error) throw new Error(uploadData.error)
      uploadProgress.value = 100
      addLog(t('update.uploadComplete') + ': ' + (uploadData.size ? Math.round(uploadData.size/1024) + 'KB' : ''))
    } else {
      addLog(t('update.downloadingPackage'))
      const downloadRes = await api.post('/api/update/download', { url: updateUrl.value })
      if (downloadRes.error) throw new Error(downloadRes.error)
      uploadProgress.value = 100
      addLog(t('update.downloadComplete'))
    }
    
    await sleep(500)
    uploading.value = false
    installing.value = true
    installProgress.value = 0
    
    // 步骤2: 解压
    installStage.value = t('update.extractingPackage')
    addLog(t('update.extractingPackage') + '...')
    installProgress.value = 30
    
    const extractRes = await api.post('/api/update/extract')
    if (extractRes.error) throw new Error(extractRes.error)
    addLog(t('update.extractComplete'))
    installProgress.value = 50
    
    // 步骤3: 安装
    installStage.value = t('update.executingScript')
    addLog(t('update.executingScript') + '...')
    installProgress.value = 70
    
    const installRes = await api.post('/api/update/install')
    if (installRes.error) throw new Error(installRes.error)
    
    installProgress.value = 100
    addLog('✓ ' + t('update.installComplete'))
    if (installRes.output) addLog(t('update.output') + ': ' + installRes.output)
    addLog(t('update.deviceRebooting'))
    
    success(t('update.updateSuccess'))
    
  } catch (e) {
    addLog('✗ ' + t('update.updateFailed') + ': ' + (e.message || t('common.error')))
    error(t('update.updateFailed') + ': ' + (e.message || t('common.error')))
  } finally {
    uploading.value = false
    installing.value = false
    clearFile()
  }
}

function addLog(message) {
  const time = new Date().toLocaleTimeString()
  updateLog.value.push({ time, message })
}

function sleep(ms) {
  return new Promise(resolve => setTimeout(resolve, ms))
}
onMounted(() => {
  fetchCurrentVersion()
})
</script>


<template>
  <div class="rounded-2xl bg-white/95 dark:bg-white/5 backdrop-blur border border-slate-200/60 dark:border-white/10 p-4 sm:p-6 shadow-lg shadow-slate-200/40 dark:shadow-black/20 hover:shadow-xl hover:shadow-slate-300/50 dark:hover:shadow-black/30 transition-all duration-300">
    <!-- 标题 -->
    <div class="flex items-center justify-between mb-6">
      <div class="flex items-center space-x-3">
        <div class="w-10 h-10 sm:w-12 sm:h-12 rounded-xl bg-gradient-to-br from-emerald-500 to-teal-500 flex items-center justify-center shadow-lg shadow-emerald-500/30">
          <i class="fas fa-cloud-download-alt text-white text-lg sm:text-xl"></i>
        </div>
        <div>
          <h3 class="text-slate-900 dark:text-white font-semibold text-sm sm:text-base">{{ $t('update.title') }}</h3>
          <p class="text-slate-500 dark:text-white/50 text-xs sm:text-sm">
            {{ $t('update.currentVersion') }}: 
            <span v-if="currentVersion" class="font-mono text-emerald-600 dark:text-emerald-400">v{{ currentVersion }}</span>
            <span v-else class="text-slate-400 dark:text-white/30">{{ $t('common.loading') || '加载中...' }}</span>
          </p>
        </div>
      </div>
      <button @click="checkUpdate" :disabled="checking || uploading || installing"
        class="px-3 py-1.5 sm:px-4 sm:py-2 bg-emerald-500/10 hover:bg-emerald-500/20 text-emerald-600 dark:text-emerald-400 rounded-lg sm:rounded-xl text-xs sm:text-sm font-medium transition-all disabled:opacity-50">
        <i :class="checking ? 'fas fa-spinner animate-spin' : 'fas fa-sync-alt'" class="mr-1 sm:mr-2"></i>
        <span class="hidden sm:inline">{{ checking ? $t('update.checking') : $t('update.checkUpdate') }}</span>
        <span class="sm:hidden">{{ checking ? $t('update.checking') : $t('update.checkUpdate') }}</span>
      </button>
    </div>

    <!-- GitHub Releases 检查结果 -->
    <div class="mb-4 sm:mb-6 rounded-2xl border border-slate-200/70 dark:border-white/10 bg-gradient-to-r from-violet-500/10 via-fuchsia-500/10 to-cyan-500/10 p-3 sm:p-4">
      <div class="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-3">
        <div class="flex items-start gap-3 min-w-0">
          <div class="w-10 h-10 rounded-xl bg-slate-900 dark:bg-white/10 text-white dark:text-white flex items-center justify-center flex-shrink-0">
            <i class="fab fa-github text-lg"></i>
          </div>
          <div class="min-w-0">
            <p class="font-bold text-slate-900 dark:text-white text-sm sm:text-base">
              {{ $t('update.githubSource') }}
            </p>
            <p class="text-xs sm:text-sm text-slate-500 dark:text-white/55 mt-0.5 break-all">
              {{ releasesUrl }}
            </p>
            <p v-if="releaseInfo?.version" class="text-xs sm:text-sm mt-1">
              <span class="text-slate-500 dark:text-white/55">{{ $t('update.latestRelease') }}：</span>
              <span class="font-mono font-bold" :class="updateAvailable ? 'text-rose-500' : 'text-emerald-600 dark:text-emerald-400'">
                v{{ releaseInfo.version }}
              </span>
              <span v-if="updateAvailable" class="ml-2 px-2 py-0.5 rounded-full bg-rose-500/15 text-rose-600 dark:text-rose-300 font-bold">
                {{ $t('update.updateAvailable') }}
              </span>
            </p>
          </div>
        </div>
        <a
          :href="releasesUrl"
          target="_blank"
          rel="noopener noreferrer"
          class="inline-flex items-center justify-center gap-2 px-3 py-2 rounded-xl bg-slate-900 text-white dark:bg-white dark:text-slate-900 text-xs sm:text-sm font-bold hover:opacity-90 transition flex-shrink-0"
        >
          <i class="fas fa-external-link-alt"></i>
          {{ $t('update.viewReleases') }}
        </a>
      </div>

      <div v-if="releaseInfo?.notes" class="mt-3 p-3 rounded-xl bg-white/70 dark:bg-black/20 text-xs sm:text-sm text-slate-600 dark:text-white/70 whitespace-pre-wrap max-h-36 overflow-y-auto">
        <p class="font-bold text-slate-800 dark:text-white/85 mb-1">{{ $t('update.releaseNotes') }}</p>
        {{ releaseInfo.notes }}
      </div>

      <div v-if="updateAvailable && releaseInfo?.assets?.length" class="mt-3 flex flex-wrap gap-2">
        <a
          v-for="asset in releaseInfo.assets"
          :key="asset.downloadUrl"
          :href="asset.downloadUrl"
          target="_blank"
          rel="noopener noreferrer"
          class="inline-flex items-center gap-2 px-3 py-2 rounded-xl bg-white/80 dark:bg-white/10 text-xs sm:text-sm font-bold text-slate-700 dark:text-white/85 hover:bg-white dark:hover:bg-white/20 transition"
        >
          <i class="fas fa-download"></i>
          {{ $t('update.downloadAsset', { name: asset.name }) }}
        </a>
        <button
          v-for="asset in releaseInfo.assets.filter(item => /\.zip$/i.test(item.name))"
          :key="`use-${asset.downloadUrl}`"
          type="button"
          @click="useZipAsset(asset)"
          class="inline-flex items-center gap-2 px-3 py-2 rounded-xl bg-emerald-500/15 text-emerald-700 dark:text-emerald-300 text-xs sm:text-sm font-bold hover:bg-emerald-500/25 transition"
        >
          <i class="fas fa-rocket"></i>
          {{ $t('update.useZipUpdate') }}
        </button>
      </div>

      <p v-else-if="releaseInfo && !releaseInfo.version" class="mt-3 text-xs sm:text-sm text-amber-600 dark:text-amber-300">
        <i class="fas fa-info-circle mr-1"></i>{{ $t('update.noReleaseHint') }}
      </p>
    </div>

    <!-- 同版本时不展示远程更新地址，只保留手动上传 OTA -->
    <div v-if="!checking && releaseInfo && !updateAvailable"
      class="mb-4 sm:mb-6 rounded-xl border border-emerald-200 bg-emerald-50/80 px-4 py-3 text-xs sm:text-sm text-emerald-700 dark:border-emerald-500/25 dark:bg-emerald-500/10 dark:text-emerald-300">
      <i class="fas fa-circle-check mr-2"></i>
      当前版本已是最新，不会显示在线更新地址。如确需重装，请选择“本地文件”上传 OTA ZIP 包。
    </div>

    <!-- 更新模式切换 -->
    <div class="flex p-1 bg-slate-100 dark:bg-white/10 rounded-xl mb-4 sm:mb-6">
      <button v-if="updateAvailable" @click="updateMode = 'url'" :disabled="uploading || installing"
        class="flex-1 py-2 sm:py-2.5 px-3 sm:px-4 rounded-lg text-xs sm:text-sm font-medium transition-all disabled:opacity-50"
        :class="updateMode === 'url' ? 'bg-white dark:bg-white/20 text-emerald-600 dark:text-emerald-400 shadow-sm' : 'text-slate-500 dark:text-white/50 hover:text-slate-700 dark:hover:text-white/70'">
        <i class="fas fa-link mr-1 sm:mr-2"></i>{{ $t('update.remoteUrl') }}
      </button>
      <button @click="updateMode = 'file'" :disabled="uploading || installing"
        class="flex-1 py-2 sm:py-2.5 px-3 sm:px-4 rounded-lg text-xs sm:text-sm font-medium transition-all disabled:opacity-50"
        :class="updateMode === 'file' ? 'bg-white dark:bg-white/20 text-emerald-600 dark:text-emerald-400 shadow-sm' : 'text-slate-500 dark:text-white/50 hover:text-slate-700 dark:hover:text-white/70'">
        <i class="fas fa-file-archive mr-1 sm:mr-2"></i>{{ $t('update.localFile') }}
      </button>
    </div>


    <!-- URL输入区域 / 文件上传区域 -->
    <Transition name="fade" mode="out-in">
      <!-- URL输入区域：仅发现更高版本时显示 -->
      <div v-if="updateAvailable && updateMode === 'url'" key="url" class="mb-4 sm:mb-6">
        <div class="relative">
          <div class="absolute left-3 sm:left-4 top-1/2 -translate-y-1/2 w-8 h-8 sm:w-10 sm:h-10 rounded-lg bg-emerald-500/10 flex items-center justify-center">
            <i class="fas fa-link text-emerald-500 text-sm sm:text-base"></i>
          </div>
          <input type="url" v-model="updateUrl" :disabled="uploading || installing"
            placeholder="https://example.com/update.zip"
            class="w-full pl-14 sm:pl-16 pr-4 py-3 sm:py-4 bg-slate-50 dark:bg-white/10 border border-slate-200 dark:border-white/20 rounded-xl sm:rounded-2xl text-slate-900 dark:text-white placeholder-slate-400 dark:placeholder-white/30 focus:border-emerald-400 focus:ring-2 focus:ring-emerald-400/20 transition-all disabled:opacity-50 text-sm sm:text-base">
        </div>
        <p class="mt-2 text-slate-500 dark:text-white/50 text-xs sm:text-sm">
          <i class="fas fa-info-circle mr-1"></i>{{ $t('update.enterDownloadUrl') }}
          ；GitHub 下载地址会自动通过 <span class="font-mono">https://github.jinenge.us.kg</span> 加速。
        </p>
      </div>

      <!-- 文件上传区域 -->
      <div v-else key="file" class="mb-4 sm:mb-6">
        <div v-if="!selectedFile"
          @dragover.prevent="isDragging = true"
          @dragleave.prevent="isDragging = false"
          @drop.prevent="handleDrop"
          class="relative border-2 border-dashed rounded-xl sm:rounded-2xl p-6 sm:p-8 text-center transition-all duration-300 cursor-pointer"
          :class="isDragging ? 'border-emerald-500 bg-emerald-500/10' : 'border-slate-300 dark:border-white/20 hover:border-emerald-400 dark:hover:border-emerald-500/50 hover:bg-slate-50 dark:hover:bg-white/5'">
          <input type="file" accept=".zip" @change="handleFileSelect" class="absolute inset-0 opacity-0 cursor-pointer" :disabled="uploading || installing">
          <div class="w-12 h-12 sm:w-16 sm:h-16 mx-auto mb-3 sm:mb-4 rounded-xl sm:rounded-2xl bg-emerald-500/10 flex items-center justify-center">
            <i class="fas fa-cloud-upload-alt text-emerald-500 text-xl sm:text-2xl"></i>
          </div>
          <p class="text-slate-700 dark:text-white/80 font-medium text-sm sm:text-base mb-1">
            {{ isDragging ? $t('update.releaseFile') : $t('update.clickOrDrag') }}
          </p>
          <p class="text-slate-500 dark:text-white/50 text-xs sm:text-sm">{{ $t('update.supportZip') }}</p>
        </div>
        
        <!-- 已选文件 -->
        <div v-else class="p-3 sm:p-4 bg-emerald-50 dark:bg-emerald-500/10 border border-emerald-200 dark:border-emerald-500/30 rounded-xl sm:rounded-2xl">
          <div class="flex items-center justify-between">
            <div class="flex items-center space-x-3 min-w-0 flex-1">
              <div class="w-10 h-10 sm:w-12 sm:h-12 rounded-lg sm:rounded-xl bg-emerald-500/20 flex items-center justify-center flex-shrink-0">
                <i class="fas fa-file-archive text-emerald-600 dark:text-emerald-400 text-lg sm:text-xl"></i>
              </div>
              <div class="min-w-0 flex-1">
                <p class="text-slate-900 dark:text-white font-medium text-sm sm:text-base truncate">{{ fileName }}</p>
                <p class="text-slate-500 dark:text-white/50 text-xs sm:text-sm">{{ formattedFileSize }}</p>
              </div>
            </div>
            <button @click="clearFile" :disabled="uploading || installing"
              class="w-8 h-8 sm:w-10 sm:h-10 rounded-lg bg-red-500/10 hover:bg-red-500/20 text-red-500 flex items-center justify-center transition-all disabled:opacity-50 flex-shrink-0 ml-2">
              <i class="fas fa-times text-sm sm:text-base"></i>
            </button>
          </div>
        </div>
      </div>
    </Transition>


    <!-- 进度显示 -->
    <Transition name="slide">
      <div v-if="uploading || installing" class="mb-4 sm:mb-6 p-4 sm:p-5 bg-slate-50 dark:bg-white/5 rounded-xl sm:rounded-2xl">
        <div class="flex items-center justify-between mb-3">
          <div class="flex items-center space-x-2 sm:space-x-3">
            <div class="w-8 h-8 sm:w-10 sm:h-10 rounded-lg bg-emerald-500/20 flex items-center justify-center">
              <i :class="[uploading ? 'fas fa-cloud-upload-alt' : 'fas fa-cog', 'text-emerald-500 text-sm sm:text-base', { 'animate-spin': installing }]"></i>
            </div>
            <div>
              <p class="text-slate-900 dark:text-white font-medium text-sm sm:text-base">
                {{ uploading ? (updateMode === 'file' ? $t('update.uploading') : $t('update.downloading')) : installStage }}
              </p>
              <p class="text-slate-500 dark:text-white/50 text-xs sm:text-sm">
                {{ uploading ? $t('update.doNotClose') : $t('update.installingUpdate') }}
              </p>
            </div>
          </div>
          <span class="text-emerald-600 dark:text-emerald-400 font-bold text-lg sm:text-xl">
            {{ Math.round(uploading ? uploadProgress : installProgress) }}%
          </span>
        </div>
        
        <!-- 进度条 -->
        <div class="h-2 sm:h-3 bg-slate-200 dark:bg-white/10 rounded-full overflow-hidden">
          <div class="h-full bg-gradient-to-r from-emerald-500 to-teal-400 rounded-full transition-all duration-300 ease-out"
            :style="{ width: (uploading ? uploadProgress : installProgress) + '%' }">
          </div>
        </div>
      </div>
    </Transition>

    <!-- 更新日志 -->
    <Transition name="slide">
      <div v-if="updateLog.length > 0" class="mb-4 sm:mb-6">
        <div class="flex items-center space-x-2 mb-2 sm:mb-3">
          <i class="fas fa-terminal text-slate-400 dark:text-white/40 text-xs sm:text-sm"></i>
          <span class="text-slate-500 dark:text-white/50 text-xs sm:text-sm font-medium">{{ $t('update.updateLog') }}</span>
        </div>
        <div class="bg-slate-900 dark:bg-black/50 rounded-xl sm:rounded-2xl p-3 sm:p-4 max-h-32 sm:max-h-40 overflow-y-auto font-mono text-xs sm:text-sm">
          <div v-for="(log, index) in updateLog" :key="index" class="flex space-x-2 sm:space-x-3 mb-1 last:mb-0">
            <span class="text-slate-500 flex-shrink-0">{{ log.time }}</span>
            <span class="text-emerald-400">{{ log.message }}</span>
          </div>
        </div>
      </div>
    </Transition>

    <!-- 更新按钮 -->
    <button @click="startUpdate" :disabled="!canUpdate || uploading || installing"
      class="w-full py-3 sm:py-4 bg-gradient-to-r from-emerald-500 to-teal-500 text-white font-medium rounded-xl sm:rounded-2xl hover:shadow-lg hover:shadow-emerald-500/30 transition-all disabled:opacity-50 disabled:cursor-not-allowed text-sm sm:text-base">
      <i :class="uploading || installing ? 'fas fa-spinner animate-spin' : 'fas fa-rocket'" class="mr-2"></i>
      {{ uploading ? $t('update.uploading') : installing ? $t('update.installing') : $t('update.startUpdate') }}
    </button>

    <!-- 提示信息 -->
    <div class="mt-4 p-3 bg-amber-500/10 border border-amber-500/20 rounded-xl">
      <p class="text-amber-600 dark:text-amber-400 text-xs sm:text-sm flex items-start">
        <i class="fas fa-exclamation-triangle mr-2 mt-0.5 flex-shrink-0"></i>
        <span>{{ $t('update.updateWarning') }}</span>
      </p>
    </div>

  </div>
</template>

<style scoped>
.fade-enter-active, .fade-leave-active { transition: all 0.2s ease; }
.fade-enter-from, .fade-leave-to { opacity: 0; transform: translateY(-10px); }
.slide-enter-active, .slide-leave-active { transition: all 0.3s ease; }
.slide-enter-from, .slide-leave-to { opacity: 0; max-height: 0; overflow: hidden; }
.slide-enter-to, .slide-leave-from { max-height: 500px; }
.modal-enter-active, .modal-leave-active { transition: all 0.3s ease; }
.modal-enter-from, .modal-leave-to { opacity: 0; }
.modal-enter-from > div:last-child, .modal-leave-to > div:last-child { transform: scale(0.95); }
</style>
