// 进恩哥系统 GitHub Releases 更新检查
export const APP_VERSION = '4.0.0'
export const GITHUB_OWNER = 'jinenge'
export const GITHUB_REPO = 'UDX710-TOOLS'
export const GITHUB_RELEASES_URL = `https://github.com/${GITHUB_OWNER}/${GITHUB_REPO}/releases`
export const GITHUB_LATEST_API = `https://api.github.com/repos/${GITHUB_OWNER}/${GITHUB_REPO}/releases/latest`
export const GITHUB_RELEASES_API = `https://api.github.com/repos/${GITHUB_OWNER}/${GITHUB_REPO}/releases?per_page=10`
export const GITHUB_DOWNLOAD_PROXY = 'https://github.jinenge.us.kg'

// 路由器访问 GitHub Release 附件经常超时；下载地址统一走进恩哥加速站。
export function accelerateGithubDownloadUrl(rawUrl) {
  const url = String(rawUrl || '').trim()
  if (!url) return ''
  if (url.startsWith(`${GITHUB_DOWNLOAD_PROXY}/`)) return url

  const isGithubDownload = /^https?:\/\/(?:github\.com|.*\.githubusercontent\.com|githubusercontent\.com)\//i.test(url)
  return isGithubDownload ? `${GITHUB_DOWNLOAD_PROXY}/${url}` : url
}

export function normalizeVersion(version) {
  return String(version || '')
    .trim()
    .replace(/^[vV]/, '')
    .split('+')[0]
    .trim()
}

function parseVersion(version) {
  const raw = normalizeVersion(version)
  const [core = '', prerelease = ''] = raw.split('-')
  const numbers = core.split('.').map((part) => {
    const n = Number.parseInt(part, 10)
    return Number.isFinite(n) ? n : 0
  })
  while (numbers.length < 3) numbers.push(0)
  return { numbers: numbers.slice(0, 3), prerelease }
}

export function compareVersions(a, b) {
  const left = parseVersion(a)
  const right = parseVersion(b)

  for (let i = 0; i < 3; i += 1) {
    if (left.numbers[i] !== right.numbers[i]) {
      return left.numbers[i] > right.numbers[i] ? 1 : -1
    }
  }

  // 正式版高于预发布版，例如 4.0.1 > 4.0.1-beta.1
  if (left.prerelease && !right.prerelease) return -1
  if (!left.prerelease && right.prerelease) return 1
  if (left.prerelease !== right.prerelease) {
    return left.prerelease.localeCompare(right.prerelease, undefined, { numeric: true })
  }
  return 0
}

function normalizeRelease(release) {
  if (!release) return { hasRelease: false }

  return {
    hasRelease: true,
    version: normalizeVersion(release.tag_name || release.name),
    tagName: release.tag_name || '',
    name: release.name || release.tag_name || '',
    notes: release.body || '',
    htmlUrl: release.html_url || GITHUB_RELEASES_URL,
    publishedAt: release.published_at || '',
    prerelease: !!release.prerelease,
    draft: !!release.draft,
    assets: Array.isArray(release.assets)
      ? release.assets.map((asset) => ({
          name: asset.name,
          size: asset.size || 0,
          downloadUrl: accelerateGithubDownloadUrl(asset.browser_download_url),
          originalDownloadUrl: asset.browser_download_url || '',
          contentType: asset.content_type || ''
        }))
      : []
  }
}

async function fetchJson(url) {
  const response = await fetch(url, {
    headers: {
      Accept: 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28'
    }
  })

  let data = null
  try {
    data = await response.json()
  } catch (_) {
    data = null
  }

  if (!response.ok) {
    const message = data?.message || `GitHub HTTP ${response.status}`
    const error = new Error(message)
    error.status = response.status
    error.githubMessage = message
    throw error
  }

  return data
}

export async function fetchLatestGitHubRelease() {
  try {
    const release = await fetchJson(GITHUB_LATEST_API)
    return normalizeRelease(release)
  } catch (error) {
    // 仓库还没有标记为 Latest 的 Release 时，尝试读取最近的 Release 列表。
    if (error.status !== 404) throw error

    const releases = await fetchJson(GITHUB_RELEASES_API)
    const release = Array.isArray(releases)
      ? releases.find((item) => !item.draft && !item.prerelease) || releases.find((item) => !item.draft) || null
      : null
    return normalizeRelease(release)
  }
}

export async function checkAppUpdate() {
  const release = await fetchLatestGitHubRelease()

  if (!release.hasRelease || !release.version) {
    return {
      current_version: APP_VERSION,
      latest_version: '',
      has_update: false,
      no_release: true,
      release: null
    }
  }

  const hasUpdate = compareVersions(release.version, APP_VERSION) > 0
  const zipAsset = release.assets.find((asset) => /\.zip$/i.test(asset.name))

  return {
    current_version: APP_VERSION,
    latest_version: release.version,
    has_update: hasUpdate,
    no_release: false,
    url: zipAsset?.downloadUrl || release.htmlUrl,
    changelog: release.notes,
    release
  }
}
