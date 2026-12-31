// 繁体中文转换：同时覆盖 i18n 文案和页面中少量硬编码中文。
// 转换器字典较大，仅在用户选择繁体中文时按需加载。
let converter = null
let converterPromise = null

function loadConverter() {
  if (!converterPromise) {
    converterPromise = import('opencc-js').then((OpenCC) => {
      converter = OpenCC.default.Converter({ from: 'cn', to: 'tw' })
      return converter
    })
  }
  return converterPromise
}

const ATTRIBUTES = ['placeholder', 'title', 'alt', 'aria-label']
const SKIP_TEXT_SELECTOR = 'script, style, noscript, textarea, code, pre, kbd, samp'

let active = false
let applying = false
let observer = null
let startToken = 0

const originalText = new WeakMap()
const originalAttributes = new WeakMap()
const trackedTextNodes = new Set()
const trackedElements = new Set()

function hasChinese(value) {
  return typeof value === 'string' && /[\u4e00-\u9fff]/.test(value)
}

function convertTextNode(textNode) {
  if (!converter || !textNode || textNode.nodeType !== Node.TEXT_NODE) return

  const parent = textNode.parentElement
  if (!parent || parent.closest(SKIP_TEXT_SELECTOR)) return

  const original = textNode.nodeValue
  if (!hasChinese(original)) return

  if (!originalText.has(textNode)) {
    originalText.set(textNode, original)
    trackedTextNodes.add(textNode)
  }

  const converted = converter(original)
  if (converted !== original) {
    applying = true
    textNode.nodeValue = converted
    applying = false
  }
}

function convertElementAttributes(element) {
  if (!converter || !element || element.nodeType !== Node.ELEMENT_NODE) return

  for (const attribute of ATTRIBUTES) {
    if (!element.hasAttribute(attribute)) continue

    const original = element.getAttribute(attribute)
    if (!hasChinese(original)) continue

    let attributeMap = originalAttributes.get(element)
    if (!attributeMap) {
      attributeMap = new Map()
      originalAttributes.set(element, attributeMap)
      trackedElements.add(element)
    }

    if (!attributeMap.has(attribute)) {
      attributeMap.set(attribute, original)
    }

    const converted = converter(original)
    if (converted !== original) {
      applying = true
      element.setAttribute(attribute, converted)
      applying = false
    }
  }
}

function processNode(root) {
  if (!root) return

  if (root.nodeType === Node.TEXT_NODE) {
    convertTextNode(root)
    return
  }

  if (root.nodeType !== Node.ELEMENT_NODE && root.nodeType !== Node.DOCUMENT_NODE) {
    return
  }

  convertElementAttributes(root)

  const walker = document.createTreeWalker(
    root,
    NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT,
    {
      acceptNode(node) {
        if (node.nodeType === Node.ELEMENT_NODE && node.closest(SKIP_TEXT_SELECTOR)) {
          return NodeFilter.FILTER_REJECT
        }
        return NodeFilter.FILTER_ACCEPT
      }
    }
  )

  let current = walker.nextNode()
  while (current) {
    if (current.nodeType === Node.TEXT_NODE) {
      convertTextNode(current)
    } else {
      convertElementAttributes(current)
    }
    current = walker.nextNode()
  }
}

function handleMutations(mutations) {
  if (applying || !active) return

  for (const mutation of mutations) {
    if (mutation.type === 'childList') {
      mutation.addedNodes.forEach(processNode)
    } else if (mutation.type === 'characterData') {
      convertTextNode(mutation.target)
    } else if (mutation.type === 'attributes') {
      convertElementAttributes(mutation.target)
    }
  }
}

export async function startTraditionalConversion() {
  if (active || typeof document === 'undefined') return

  active = true
  const token = ++startToken
  await loadConverter()

  // 加载期间用户可能已经切换语言，旧任务不能再启动观察者。
  if (!active || token !== startToken) return

  processNode(document.documentElement)
  document.documentElement.lang = 'zh-TW'

  observer = new MutationObserver(handleMutations)
  observer.observe(document.documentElement, {
    childList: true,
    subtree: true,
    characterData: true,
    attributes: true,
    attributeFilter: ATTRIBUTES
  })
}

export function stopTraditionalConversion() {
  if (!active || typeof document === 'undefined') return

  active = false
  startToken += 1
  observer?.disconnect()
  observer = null

  applying = true

  trackedTextNodes.forEach((textNode) => {
    if (textNode.isConnected && originalText.has(textNode)) {
      textNode.nodeValue = originalText.get(textNode)
    }
  })

  trackedElements.forEach((element) => {
    const attributeMap = originalAttributes.get(element)
    if (!attributeMap || !element.isConnected) return

    attributeMap.forEach((value, attribute) => {
      element.setAttribute(attribute, value)
    })
  })

  applying = false
  trackedTextNodes.clear()
  trackedElements.clear()
  document.documentElement.lang = 'zh-CN'
}
