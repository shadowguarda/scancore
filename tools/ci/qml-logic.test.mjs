import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import vm from 'node:vm'
import { fileURLToPath } from 'node:url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.resolve(__dirname, '..', '..')

function readQml(relPath) {
  return fs.readFileSync(path.join(repoRoot, relPath), 'utf8')
}

// Extract a complete `function <name>(...) { ... }` declaration from QML source
// using a string/comment-aware brace matcher so tests always execute production code.
function extractFunction(src, name) {
  const re = new RegExp(`\\bfunction\\s+${name}\\s*\\(`)
  const match = re.exec(src)
  assert.ok(match, `Could not find function ${name}() in QML source`)
  const start = match.index
  let i = src.indexOf('{', match.index + match[0].length)
  assert.ok(i >= 0, `Could not find opening brace for function ${name}()`)
  let depth = 0
  const n = src.length
  while (i < n) {
    const ch = src[i]
    const nxt = src[i + 1]
    if (ch === '/' && nxt === '/') {
      while (i < n && src[i] !== '\n') i++
      continue
    }
    if (ch === '/' && nxt === '*') {
      i += 2
      while (i < n && !(src[i] === '*' && src[i + 1] === '/')) i++
      i += 2
      continue
    }
    if (ch === '"' || ch === "'") {
      const q = ch
      i++
      while (i < n) {
        if (src[i] === '\\') { i += 2; continue }
        if (src[i] === q) { i++; break }
        i++
      }
      continue
    }
    if (ch === '/' && (src[i - 1] === '(' || src[i - 1] === '=' || src[i - 1] === ' ' || src[i - 1] === '\t' || src[i - 1] === ',' || src[i - 1] === '!')) {
      // Minimal regex literal skip for expressions like `/[...]/g`
      let j = i + 1
      let inClass = false
      let closed = false
      while (j < n && src[j] !== '\n') {
        if (src[j] === '\\') { j += 2; continue }
        if (src[j] === '[') inClass = true
        else if (src[j] === ']') inClass = false
        else if (src[j] === '/' && !inClass) { closed = true; j++; break }
        j++
      }
      if (closed) {
        while (j < n && /[gimsuy]/.test(src[j])) j++
        i = j
        continue
      }
    }
    if (ch === '{') depth++
    else if (ch === '}') {
      depth--
      if (depth === 0) return src.slice(start, i + 1)
    }
    i++
  }
  throw new Error(`Unterminated function ${name}()`)
}

function extractArrayProp(src, propName) {
  const re = new RegExp(`readonly\\s+property\\s+var\\s+${propName}:\\s*(\\[[\\s\\S]*?\\])`)
  const match = re.exec(src)
  assert.ok(match, `Could not find array property ${propName}`)
  return JSON.parse(match[1])
}

function extractIntProp(src, propName) {
  const re = new RegExp(`readonly\\s+property\\s+int\\s+${propName}:\\s*(\\d+)`)
  const match = re.exec(src)
  assert.ok(match, `Could not find int property ${propName}`)
  return Number(match[1])
}

function extractStringArrayProp(src, propName) {
  const re = new RegExp(`readonly\\s+property\\s+var\\s+${propName}:\\s*(\\[[\\s\\S]*?\\])`)
  const match = re.exec(src)
  assert.ok(match, `Could not find array property ${propName}`)
  return vm.runInNewContext(match[1])
}

function qtColor(hex) {
  if (typeof hex !== 'string' || !/^#[0-9a-fA-F]{6}$/.test(hex)) {
    throw new Error(`Unexpected color in Qt.color shim: ${hex}`)
  }
  return {
    r: parseInt(hex.slice(1, 3), 16) / 255,
    g: parseInt(hex.slice(3, 5), 16) / 255,
    b: parseInt(hex.slice(5, 7), 16) / 255,
    a: 1
  }
}

function loadPageLayout(initialSettings = {}) {
  const src = readQml('src/qml/PageLayout.qml')
  const fns = [
    'stored', 'save', 'reset', '_isUnsafeKey', '_stripCtrl', '_utf8Length',
    'sanitizeLayout', 'exportLayout', 'importLayout',
    '_savedKey', 'savedLayouts', '_writeSavedLayouts',
    'saveNamedLayout', 'applyNamedLayout', 'deleteNamedLayout'
  ].map(name => extractFunction(src, name)).join('\n\n')

  const settings = { ...initialSettings }
  const writes = []
  const ctx = {
    revision: 0,
    maxPayloadBytes: extractIntProp(src, 'maxPayloadBytes'),
    maxSavedLayouts: extractIntProp(src, 'maxSavedLayouts'),
    qsTr: (s) => s,
    App: {
      settings,
      setSetting(k, v) {
        writes.push({ key: k, value: v })
        settings[k] = v
      }
    }
  }
  vm.createContext(ctx)
  vm.runInContext(fns, ctx)
  return { ctx, settings, writes }
}

function loadThemeHelpers() {
  const themeSrc = readQml('src/qml/theme/Theme.qml')
  const settingsSrc = readQml('src/qml/settings/ThemeSettings.qml')
  const themeFns = ['clamp', 'hexOr', 'luminance', 'isDark']
    .map(name => extractFunction(themeSrc, name)).join('\n\n')
  const contrastFn = extractFunction(settingsSrc, 'contrastRatio')

  const ctx = {
    Qt: { color: qtColor },
    accentNames: extractArrayProp(themeSrc, 'accentNames'),
    retroAccentNames: extractArrayProp(themeSrc, 'retroAccentNames')
  }
  vm.createContext(ctx)
  vm.runInContext(themeFns, ctx)
  ctx.Theme = { luminance: ctx.luminance, hexOr: ctx.hexOr }
  vm.runInContext(contrastFn, ctx)
  return ctx
}

function loadThemePresetsPanel(initialSettings = {}) {
  const src = readQml('src/qml/settings/ThemePresetsPanel.qml')
  const theme = loadThemeHelpers()
  const fns = [
    'parsePresets', 'writePresets', 'sanitizeName',
    'sanitizeSettings', 'utf8Length', 'importPreset'
  ].map(name => extractFunction(src, name)).join('\n\n')

  const settings = { ...initialSettings }
  const toasts = []
  const ctx = {
    maxPresets: extractIntProp(src, 'maxPresets'),
    maxPayloadBytes: extractIntProp(src, 'maxPayloadBytes'),
    presetKeys: extractStringArrayProp(src, 'presetKeys'),
    qsTr: (s) => ({
      arg: (v) => s.replace('%1', String(v)),
      toString: () => s
    }),
    Theme: {
      accentNames: theme.accentNames,
      retroAccentNames: theme.retroAccentNames,
      hexOr: theme.hexOr
    },
    App: {
      settings,
      setSetting(k, v) { settings[k] = v }
    },
    Router: {
      toast(msg, level) { toasts.push({ msg: String(msg), level }) }
    }
  }
  Object.defineProperty(ctx, 'presets', {
    get() { return ctx.parsePresets(settings.localPresets) }
  })
  vm.createContext(ctx)
  vm.runInContext(fns, ctx)
  return { ctx, settings, toasts }
}

test('PageLayout.sanitizeLayout strips control chars, blocks proto keys, dedupes order/extras, drops empty extras, allowlists feed', () => {
  const { ctx } = loadPageLayout()
  const raw = JSON.parse(`{
    "order": ["continue\\u0007", "trending", "continue", "", "__proto__", "constructor", "prototype", "  recent  "],
    "hidden": { "popular": true, "__proto__": true, "constructor": true, "bad": "yes" },
    "removed": { "wtr": false, "prototype": true, "bad": 123 },
    "look": {
      "continue": { "style": "tiles", "size": "large", "count": 999, "columns": -3, "feed": "auto", "title": "My\\u0000Title" },
      "trending": { "style": "invalid", "feed": "bad feed; DROP TABLE" },
      "__proto__": { "style": "grid" }
    },
    "extras": [
      { "key": "src:a:latest", "source": "a", "listing": "latest", "label": "A · Latest" },
      { "key": "src:a:latest", "source": "a", "listing": "latest", "label": "Duplicate" },
      { "key": "", "source": "a", "listing": "latest", "label": "Missing key" },
      { "key": "src:b:top", "source": "  ", "listing": "top", "label": "Missing source" },
      { "key": "src:c:new", "source": "c", "listing": "\\u001f", "label": "Missing listing" },
      { "key": "src:d:hot", "source": "d", "listing": "hot", "label": "" },
      { "key": "__proto__", "source": "x", "listing": "y", "label": "Unsafe key" }
    ]
  }`)
  const clean = ctx.sanitizeLayout(raw)
  assert.deepEqual(Array.from(clean.order), ['continue', 'trending', 'recent'])
  assert.deepEqual(Object.keys(clean.hidden), ['popular'])
  assert.equal(clean.hidden.popular, true)
  assert.deepEqual(Object.keys(clean.removed), ['wtr'])
  assert.equal(clean.removed.wtr, false)
  assert.equal(Object.prototype.hasOwnProperty.call(clean.look, '__proto__'), false)
  assert.deepEqual({ ...clean.look.continue }, {
    style: 'tiles',
    size: 'large',
    count: 60,
    columns: 0,
    feed: 'auto',
    title: 'MyTitle'
  })
  assert.equal(clean.look.trending, undefined)
  assert.equal(clean.extras.length, 1)
  assert.equal(clean.extras[0].key, 'src:a:latest')
})

test('PageLayout.importLayout enforces 64 KB cap, rejects empty {} and arrays, round-trips valid layout', () => {
  const { ctx, settings } = loadPageLayout()

  const oversized = JSON.stringify({ order: ['a'.repeat(70000)] })
  assert.equal(ctx.importLayout('home', oversized).ok, false)
  assert.equal(settings['layout.home'], undefined)

  assert.equal(ctx.importLayout('home', '{}').ok, false)
  assert.equal(ctx.importLayout('home', JSON.stringify({ layout: {} })).ok, false)
  assert.equal(ctx.importLayout('home', '[]').ok, false)
  assert.equal(ctx.importLayout('home', JSON.stringify({ layout: ['continue'] })).ok, false)
  assert.equal(settings['layout.home'], undefined)

  const valid = JSON.stringify({
    version: 1,
    page: 'home',
    layout: { order: ['continue', 'trending'], look: { continue: { style: 'tiles', feed: 'library' } } }
  })
  const res = ctx.importLayout('home', valid)
  assert.equal(res.ok, true)
  const stored = JSON.parse(settings['layout.home'])
  assert.deepEqual(stored.order, ['continue', 'trending'])
  assert.deepEqual(stored.look.continue, { style: 'tiles', feed: 'library' })
})

test('PageLayout savedLayouts rejects array layout, caps at 32, strips control chars, matches case-insensitively', () => {
  const { ctx, settings } = loadPageLayout({
    homeLayouts: JSON.stringify([
      { name: 'Good', layout: { order: ['continue'] } },
      { name: 'ArrayLayout', layout: ['continue'] },
      { name: 'NullLayout', layout: null }
    ])
  })
  const initial = ctx.savedLayouts('home')
  assert.equal(initial.length, 1)
  assert.equal(initial[0].name, 'Good')

  assert.equal(ctx.saveNamedLayout('home', '\u0007\u001f'), false)

  for (let i = 0; i < 35; i++) {
    settings['layout.home'] = JSON.stringify({ order: [`sec_${i}`] })
    assert.equal(ctx.saveNamedLayout('home', `Preset\u0000_${i}`), true)
  }
  const saved = ctx.savedLayouts('home')
  assert.equal(saved.length, 32)
  assert.equal(saved.some(x => x.name.includes('\u0000')), false)
  assert.equal(saved[saved.length - 1].name, 'Preset_34')

  assert.equal(ctx.applyNamedLayout('home', 'preset_34'), true)
  assert.deepEqual(JSON.parse(settings['layout.home']).order, ['sec_34'])
  assert.equal(ctx.applyNamedLayout('home', 'does_not_exist'), false)

  ctx.deleteNamedLayout('home', 'PRESET_34')
  assert.equal(ctx.savedLayouts('home').length, 31)
  assert.equal(ctx.savedLayouts('home').some(x => x.name === 'Preset_34'), false)
})

test('ThemePresetsPanel.parsePresets rejects array settings', () => {
  const { ctx } = loadThemePresetsPanel()
  const raw = JSON.stringify([
    { id: '1', name: 'Valid', settings: { theme: 'dark' } },
    { id: '2', name: 'ArraySettings', settings: ['dark'] },
    { id: '3', name: 'NullSettings', settings: null }
  ])
  const parsed = ctx.parsePresets(raw)
  assert.equal(parsed.length, 1)
  assert.equal(parsed[0].id, '1')
})

test('ThemePresetsPanel.sanitizeSettings allowlists accent and clamps out-of-range numbers', () => {
  const { ctx } = loadThemePresetsPanel()
  const clean = ctx.sanitizeSettings({
    accent: 'violet',
    glassBlur: 99,
    glassTint: -1,
    glassOpacity: 0.01,
    glassRim: 4.5,
    customAccent: '#aabbcc'
  })
  assert.deepEqual({ ...clean }, {
    accent: 'violet',
    glassBlur: 16.0,
    glassTint: 0.10,
    glassOpacity: 0.20,
    glassRim: 1.0,
    customAccent: '#aabbcc'
  })

  assert.equal(ctx.sanitizeSettings({ accent: 'retro-cobalt' }).accent, 'retro-cobalt')
  assert.equal(ctx.sanitizeSettings({ accent: 'custom' }).accent, 'custom')
  assert.equal(ctx.sanitizeSettings({ accent: 'not-a-real-accent' }), null)
  assert.equal(ctx.sanitizeSettings({ accent: '__proto__' }), null)
  assert.equal(ctx.sanitizeSettings({ glassBlur: true, glassTint: '', glassOpacity: NaN }), null)
})

test('ThemePresetsPanel.importPreset enforces 64 KB cap and rejects array settings', () => {
  const { ctx, settings } = loadThemePresetsPanel()
  assert.equal(ctx.importPreset('x'.repeat(70000)), false)
  assert.equal(ctx.importPreset(JSON.stringify({ name: 'Bad', settings: ['dark'] })), false)
  assert.equal(settings.localPresets, undefined)

  assert.equal(ctx.importPreset(JSON.stringify({
    name: 'Night\u0007Look',
    settings: { theme: 'dark', accent: 'emerald', glassBlur: 40 }
  })), true)
  const stored = JSON.parse(settings.localPresets)
  assert.equal(stored.length, 1)
  assert.equal(stored[0].name, 'Night Look')
  assert.deepEqual(stored[0].settings, { theme: 'dark', accent: 'emerald', glassBlur: 16 })
})

test('Theme.clamp handles null, undefined, empty string, booleans, NaN, and bounds', () => {
  const { clamp } = loadThemeHelpers()
  assert.equal(clamp(null, 0, 10, 5), 5)
  assert.equal(clamp(undefined, 0, 10, 5), 5)
  assert.equal(clamp('', 0, 10, 5), 5)
  assert.equal(clamp(true, 0, 10, 5), 5)
  assert.equal(clamp(false, 0, 10, 5), 5)
  assert.equal(clamp(NaN, 0, 10, 5), 5)
  assert.equal(clamp('abc', 0, 10, 5), 5)
  assert.equal(clamp(-3, 0, 10, 5), 0)
  assert.equal(clamp(42, 0, 10, 5), 10)
  assert.equal(clamp('7.5', 0, 10, 5), 7.5)
})

test('Theme.hexOr validates 6-digit hex strings and falls back safely', () => {
  const { hexOr } = loadThemeHelpers()
  assert.equal(hexOr('#1a2b3c', '#000000'), '#1a2b3c')
  assert.equal(hexOr('#ABCDEF', '#000000'), '#ABCDEF')
  assert.equal(hexOr('#abc', '#112233'), '#112233')
  assert.equal(hexOr('123456', '#112233'), '#112233')
  assert.equal(hexOr('#12345g', '#112233'), '#112233')
  assert.equal(hexOr(null, '#112233'), '#112233')
})

test('Theme.luminance and ThemeSettings.contrastRatio match WCAG math', () => {
  const { luminance, contrastRatio } = loadThemeHelpers()
  assert.ok(Math.abs(luminance('#000000') - 0) < 1e-6)
  assert.ok(Math.abs(luminance('#ffffff') - 1) < 1e-6)
  assert.ok(Math.abs(contrastRatio('#000000', '#ffffff') - 21) < 1e-4)
  assert.ok(Math.abs(contrastRatio('#ffffff', '#000000') - 21) < 1e-4)
  assert.ok(Math.abs(contrastRatio('#777777', '#777777') - 1) < 1e-6)
  assert.ok(contrastRatio('#f2f2f3', '#0c0c0d') > 15)
})

test('PageLayout.stored returns {} when setting holds a JSON array', () => {
  const { ctx } = loadPageLayout({ 'layout.home': '[1,2,3]' })
  const res = ctx.stored('home')
  assert.equal(Array.isArray(res), false)
  assert.deepEqual({ ...res }, {})
})

test('PageLayout saves and restores default empty {} layout while importLayout still rejects {}', () => {
  const { ctx, settings } = loadPageLayout({ 'layout.home': '' })
  assert.equal(ctx.saveNamedLayout('home', 'DefaultHome'), true)

  // Customize home, then restore the saved default empty layout
  settings['layout.home'] = JSON.stringify({ order: ['trending', 'continue'] })
  assert.equal(ctx.applyNamedLayout('home', 'DefaultHome'), true)
  assert.equal(settings['layout.home'], '')

  // External empty imports must still be rejected
  assert.equal(ctx.importLayout('home', '{}').ok, false)
  assert.equal(ctx.importLayout('home', JSON.stringify({ layout: {} })).ok, false)
})

test('PageLayout.importLayout does not fall back when parsed.layout is invalid', () => {
  const { ctx, settings } = loadPageLayout()
  assert.equal(ctx.importLayout('home', JSON.stringify({ layout: [], order: ['continue'] })).ok, false)
  assert.equal(ctx.importLayout('home', JSON.stringify({ layout: null, order: ['continue'] })).ok, false)
  assert.equal(ctx.importLayout('home', JSON.stringify({ layout: 'bad', order: ['continue'] })).ok, false)
  assert.equal(settings['layout.home'], undefined)
})

test('PageLayout.sanitizeLayout preserves Object.prototype property names in order and extras', () => {
  const { ctx } = loadPageLayout()
  const clean = ctx.sanitizeLayout({
    order: ['toString', 'valueOf', 'hasOwnProperty', 'toString'],
    extras: [
      { key: 'toString', source: 'src', listing: 'latest', label: 'ToString' },
      { key: 'toString', source: 'src', listing: 'latest', label: 'Duplicate' },
      { key: 'valueOf', source: 'src', listing: 'top', label: 'ValueOf' }
    ]
  })
  assert.deepEqual(Array.from(clean.order), ['toString', 'valueOf', 'hasOwnProperty'])
  assert.equal(clean.extras.length, 2)
  assert.deepEqual(Array.from(clean.extras, e => e.key), ['toString', 'valueOf'])
})

test('PageLayout.importLayout rejects multi-byte UTF-8 payloads over 64 KB', () => {
  const { ctx, settings } = loadPageLayout()
  // 25,000 CJK chars => UTF-16 length ~25,020 (< 65,536) but UTF-8 bytes ~75,020 (> 65,536)
  const payload = JSON.stringify({ look: { continue: { title: '日'.repeat(25000) } } })
  assert.ok(payload.length < 65536)
  assert.ok(Buffer.byteLength(payload, 'utf8') > 65536)
  const res = ctx.importLayout('home', payload)
  assert.equal(res.ok, false)
  assert.equal(settings['layout.home'], undefined)
})

test('ThemePresetsPanel.sanitizeSettings rejects arrays, strings, booleans, and non-finite numbers', () => {
  const { ctx } = loadThemePresetsPanel()
  assert.equal(ctx.sanitizeSettings({
    glassBlur: [],
    glassTint: [0.5],
    glassOpacity: '0.7',
    glassRim: true
  }), null)
  assert.equal(ctx.sanitizeSettings({ glassBlur: NaN, glassTint: Infinity, glassOpacity: -Infinity }), null)
  assert.deepEqual({ ...ctx.sanitizeSettings({ glassBlur: 8, glassTint: 0.5 }) }, { glassBlur: 8, glassTint: 0.5 })
})

test('ThemePresetsPanel.importPreset rejects invalid settings wrapper without fallback and enforces UTF-8 64 KB cap', () => {
  const { ctx, settings } = loadThemePresetsPanel()
  assert.equal(ctx.importPreset(JSON.stringify({ name: 'Bad', settings: [], theme: 'dark' })), false)
  assert.equal(ctx.importPreset(JSON.stringify({ name: 'Bad', settings: null, theme: 'dark' })), false)
  assert.equal(ctx.importPreset(JSON.stringify({ name: 'Bad', settings: 'dark', theme: 'dark' })), false)

  const multiByte = JSON.stringify({ name: '日'.repeat(25000), settings: { theme: 'dark' } })
  assert.ok(multiByte.length < 65536)
  assert.ok(Buffer.byteLength(multiByte, 'utf8') > 65536)
  assert.equal(ctx.importPreset(multiByte), false)
  assert.equal(settings.localPresets, undefined)
})

