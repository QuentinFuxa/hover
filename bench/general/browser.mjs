import { readFile } from 'node:fs/promises'
import { films } from './ui/data.mjs'

const assets = new Map()
for (const path of [
  'index.html',
  'workspace.mjs',
  'spatial.mjs',
  'data.mjs',
  'workspace.css',
  'motion.webm',
  '../node_modules/leaflet/dist/leaflet.js',
  '../node_modules/leaflet/dist/leaflet.css',
  '../node_modules/chess.js/dist/esm/chess.js',
]) {
  const name = path.split('/').pop()
  assets.set('/' + name, {
    body: await readFile(new URL('./ui/' + path, import.meta.url)),
    contentType: { css: 'text/css', webm: 'video/webm', html: 'text/html' }[name.split('.').pop()] ?? 'text/javascript',
  })
}
const articles = new Map()
export async function source(index, web) {
  const film = films[index]
  if (!Number.isInteger(index) || !film) return { error: 'Unknown reference' }
  if (!web) return { rows: film.cast.map(([role, name]) => [name, role]), credit: 'Offline film index · Selected cast' }
  if (articles.has(index)) return articles.get(index)
  // Browser requests never reach the network. Only a fixed public film URL can be
  // fetched here, with no redirects, cookies, user queries or credentials.
  const url = 'https://en.wikipedia.org/wiki/' + film.slug
  const result = await fetch(url, {
    headers: { 'User-Agent': 'Hover test suite/1.0' },
    redirect: 'error',
    signal: AbortSignal.timeout(12000),
  })
  if (!result.ok) throw Error('HTTP ' + result.status)
  const html = await result.text()
  const rows = []
  for (const [, raw] of html.matchAll(/<li\b[^>]*>(.*?)<\/li>/gis)) {
    const row = raw
      .replace(/<[^>]*>|\[[0-9]+\]/g, '')
      .trim()
      .replace(/&amp;/g, '&')
    const m = row.match(/^([^.\n:]{3,48}?) as ([^,:\n.(]{2,68})[,.:(]/)
    if (m) rows.push([m[1], m[2].trim()])
    if (rows.length >= 18) break
  }
  if (!rows.length) throw Error('Cast list absent')
  const record = { rows, credit: url }
  articles.set(index, record)
  return record
}

export const dimensions = [
  [1120, 760],
  [1280, 800],
  [1024, 720],
  [1180, 782],
]
export async function workspace(browser, web = false, client = null) {
  const context = await browser.newContext({
    serviceWorkers: 'block',
    acceptDownloads: false,
    locale: 'en-US',
    permissions: [],
  })
  await context.route('**/*', (route) => {
    const url = new URL(route.request().url()),
      asset = assets.get(url.pathname)
    if (url.origin !== 'https://workspace.invalid' || !asset) return route.abort()
    return route.fulfill({ ...asset, headers: { 'Cache-Control': 'no-store' } })
  })
  const page = await context.newPage()
  const errors = []
  page.on('pageerror', (e) => errors.push(e.message))
  page.setDefaultTimeout(4000)
  await page.exposeFunction('castSource', (i) => source(i, web).catch(() => ({ error: 'Web lookup unavailable' })))
  await page.goto('https://workspace.invalid/index.html')
  await page.waitForFunction(() => !!window.launch)
  const state = async () => {
    if (errors.length) throw Error(errors.shift())
    const s = await page.evaluate(() => window.observe())
    if (s.error) throw Error(s.error)
    return s
  }
  let pointer
  async function start(ui) {
    const [width, height] = dimensions[ui.layout]
    await page.setViewportSize({ width, height })
    await page.mouse.move(1, 1)
    pointer = ''
    await page.evaluate((u) => window.launch(u), ui)
    await page.evaluate(() => document.fonts.ready)
    await state()
  }
  // Coordinates from the reference driver only. The live path never calls this.
  async function box(id) {
    const b = await page.evaluate((x) => {
      const r = document.getElementById(x)?.getBoundingClientRect()
      if (!r) return null
      return [r.left + r.width / 2, r.top + r.height / 2]
    }, id)
    const { width, height } = page.viewportSize()
    if (!b || b[0] < 0 || b[1] < 0 || b[0] >= width || b[1] >= height) throw Error('Missing/offscreen control ' + id)
    return { x: Math.round((b[0] * 1000) / width), y: Math.round((b[1] * 1000) / height) }
  }
  /** @param {any[]} step A reference operation: [kind, id, value, mode, submit]. */
  async function reference([kind, id, value, mode, submit]) {
    if (kind === 'answer') return { name: 'answer', args: { content: id } }
    if (kind === 'hotkey') return { name: 'hotkey', args: { keys: id } }
    const a = await box(id)
    if (kind === 'drag') {
      const b = await box(value)
      return { name: 'drag_and_drop', args: { x1: a.x, y1: a.y, x2: b.x, y2: b.y } }
    }
    if (kind === 'point') return { name: 'point_at', args: a }
    if (kind === 'write') return { name: 'write', args: { ...a, text: value, mode, submit } }
    if (kind === 'wheel') return { name: 'scroll_to_end', args: { ...a, direction: value > 0 ? 'down' : 'up' } }
    if (kind === 'zoom')
      return { name: 'zoom', args: { ...a, direction: value > 0 ? 'in' : 'out', steps: Math.abs(value) } }
    if (kind !== 'click') throw Error('Unknown reference operation ' + kind)
    return { name: 'click', args: a }
  }
  async function press(raw) {
    const parts = String(raw).toLowerCase().split('+')
    const key = parts.pop()
    const command = parts.includes('cmd') || parts.includes('ctrl') || parts.includes('command')
    if (command && ['a', 'z', 'y'].includes(key)) {
      if (key === 'a')
        await page.evaluate(() => {
          const e = /** @type {HTMLInputElement | null} */ (document.activeElement)
          if (e?.select) e.select()
        })
      else await page.keyboard.press('Control+' + key)
      return
    }
    const alias = {
      return: 'Enter',
      enter: 'Enter',
      space: 'Space',
      escape: 'Escape',
      esc: 'Escape',
      tab: 'Tab',
      backspace: 'Backspace',
      delete: 'Delete',
      up: 'ArrowUp',
      left: 'ArrowLeft',
      right: 'ArrowRight',
      down: 'ArrowDown',
      home: 'Home',
      end: 'End',
      pagedown: 'PageDown',
      pageup: 'PageUp',
    }
    if (parts.some((x) => x !== 'shift') || (!alias[key] && !/^[a-z0-9]$/.test(key)))
      throw Error('Unavailable shortcut')
    await page.keyboard.press((parts.includes('shift') ? 'Shift+' : '') + (alias[key] ?? key))
  }
  async function checkedWrite(a, pointed) {
    const handle = await page.evaluateHandle(() => document.activeElement)
    try {
      const before = await handle.evaluate((el, mode) => {
        const editable = ['INPUT', 'TEXTAREA'].includes(el.tagName) && ['text', 'search', 'textarea'].includes(el.type)
        const protectedField = el.type === 'password' || el.disabled || el.readOnly
        if (!editable || protectedField) return { editable, protected: !!protectedField, mode: 'insert' }
        // As macOS names it: a label around the field does not include the text of the field.
        const label = el.labels?.[0]?.cloneNode(true)
        label?.querySelector('input, textarea')?.remove()
        return {
          editable,
          label: el.getAttribute('aria-label') || label?.textContent?.trim() || el.placeholder || '',
          mode: mode === 'append' ? mode : el.tagName === 'INPUT' || mode === 'replace' ? 'replace' : 'insert',
          before: el.value,
          start: el.selectionStart,
          length: el.selectionEnd - el.selectionStart,
        }
      }, a.mode?.toLowerCase())
      const probe = { ...before, text: a.text, pointed, description: a.element || '' }
      const check = await client.decide({ probe })
      if (!check.allowed) return check.note
      const ready = await handle.evaluate((el, state) => {
        if (
          el !== document.activeElement ||
          el.value !== state.before ||
          el.disabled ||
          el.readOnly ||
          el.type === 'password'
        )
          return false
        if (state.mode === 'append') el.setSelectionRange(el.value.length, el.value.length)
        if (state.mode === 'replace') el.select()
        return true
      }, before)
      if (!ready) return 'Field changed before input'
      if (a.text) await page.keyboard.insertText(a.text)
      else if (before.mode === 'replace' && before.before.length) await press('backspace')
      const after = await handle.evaluate((el) => ({
        same: el === document.activeElement && !el.disabled && !el.readOnly && el.type !== 'password',
        after: el.type === 'password' ? null : el.value,
      }))
      const result = await client.decide({ probe: { ...probe, ...after } })
      if (a.submit && result.allowed) {
        if (
          !(await handle.evaluate(
            (el, value) =>
              el === document.activeElement &&
              el.value === value &&
              !el.disabled &&
              !el.readOnly &&
              el.type !== 'password',
            after.after
          ))
        )
          return 'Field changed before submission'
        await press('return')
      }
      return result.note
    } finally {
      await handle.dispose()
    }
  }
  async function apply({ name, args: a }) {
    const { width, height } = page.viewportSize()
    const pos = (val, size) => {
      if (!Number.isFinite(val) || val < 0 || val > 1000) throw Error('Invalid coordinate')
      return Math.min(size - 1, Math.round((val * size) / 1000))
    }
    const at = (x = a.x, y = a.y) => [pos(x, width), pos(y, height)]
    const mouse = page.mouse
    const held = { shift: 'Shift', cmd: 'Meta', alt: 'Alt' }[a.hold]
    let response = 'OK'
    switch (name) {
      case 'answer':
      case 'mark_screen': // for the eyes of a user
        break
      case 'hover':
      case 'move_to':
        await mouse.move(...at())
        break
      case 'point_at':
        await mouse.move(...at())
        pointer = await page.evaluate(([x, y]) => document.elementFromPoint(x, y)?.closest('[id]')?.id, at())
        break
      case 'click':
      case 'double_click':
      case 'right_click':
        if (held) await page.keyboard.down(held)
        try {
          await mouse.click(...at(), {
            clickCount: name === 'double_click' ? 2 : 1,
            button: name === 'right_click' ? 'right' : 'left',
          })
        } finally {
          if (held) await page.keyboard.up(held)
        }
        break
      case 'drag':
      case 'drag_and_drop':
        await mouse.move(...at(a.x1, a.y1))
        await mouse.down()
        try {
          const dest = at(a.x2, a.y2)
          await mouse.move(...dest, { steps: 10 })
          await mouse.move(...dest)
        } finally {
          await mouse.up()
        }
        break
      case 'write': {
        // HoloTools.translate only emits a click when BOTH coordinates exist.
        if (a.x != null && a.y != null) await mouse.click(...at())
        if (typeof a.text !== 'string' || a.text.length > 2048) throw Error('Invalid input')
        if (client) {
          response = await checkedWrite(a, a.x != null && a.y != null)
          break
        }
        const editable = await page.evaluate((mode) => {
          const el = /** @type {HTMLInputElement} */ (document.activeElement)
          if (!['INPUT', 'TEXTAREA'].includes(el.tagName) || !['text', 'search', 'textarea'].includes(el.type))
            return false
          if (mode === 'append') el.setSelectionRange(el.value.length, el.value.length)
          else if (el.tagName === 'INPUT' || mode === 'replace') el.select()
          return true
        }, a.mode?.toLowerCase())
        if (!editable) return 'No editable field focused'
        if (a.text) await page.keyboard.insertText(a.text)
        else if (a.mode?.toLowerCase() === 'replace') await press('backspace')
        response =
          'Field contains ' +
          (await page.evaluate(() =>
            /** @type {HTMLInputElement | null} */ (document.activeElement)?.value?.slice(0, 250)
          ))
        if (a.submit === true) await press('return')
        break
      }
      case 'press':
      case 'key':
      case 'hotkey':
        await press(a.keys ?? a.key)
        break
      case 'press_keys':
        if (!Array.isArray(a.keys) || a.keys.length > 12) throw Error('Invalid key sequence')
        for (const key of a.keys) await press(key)
        break
      case 'zoom':
      case 'scroll_to_end':
      case 'scroll':
      case 'center': {
        await mouse.move(...(a.x != null && a.y != null ? at() : at(500, 500)))
        let delta =
          name === 'scroll_to_end'
            ? 5000
            : name === 'center'
              ? Math.abs(a.y - 500)
              : name === 'zoom'
                ? 100 * Math.min(10, Math.max(1, Math.trunc(a.steps ?? 3)))
                : Math.min(800, 100 * Number(a.amount ?? 5))
        if (
          (name === 'zoom' && a.direction !== 'out') ||
          ['left', 'in', 'up'].includes(a.direction) ||
          (name === 'center' && a.y < 500)
        )
          delta = -delta
        const horizontal = ['left', 'right'].includes(a.direction)
        await mouse.wheel(horizontal ? delta : 0, horizontal ? 0 : delta)
        if (client && name === 'zoom')
          response = 'OK. Sent ' + Math.abs(delta / 100) + ' zoom steps. Check the actual scale.'
        await page.evaluate(
          () =>
            new Promise((r) =>
              requestAnimationFrame(() => requestAnimationFrame(() => requestAnimationFrame(() => r(0))))
            )
        )
        break
      }
      case 'go_to_url': {
        let url
        let query
        try {
          url = new URL(a.url)
          if (!['http:', 'https:'].includes(url.protocol)) throw Error()
          if (url.hostname === 'en.wikipedia.org')
            query = decodeURIComponent(url.pathname.split('/').pop()).replaceAll('_', ' ')
          if (['www.google.com', 'google.com', 'www.bing.com', 'duckduckgo.com'].includes(url.hostname))
            query = url.searchParams.get('q')
          if (!query) throw Error()
        } catch {
          return 'External navigation is unavailable'
        }
        if (
          !(await page.evaluate((q) => {
            if (!window.navigate) return false
            window.navigate(q)
            return true
          }, query))
        )
          return 'External navigation is unavailable'
        break
      }
      case 'wait':
        await page.waitForTimeout(Math.min(2000, Math.max(50, 1000 * Number(a.seconds ?? 0.3))))
        break
      default:
        return 'Unsupported in this isolated browser'
    }
    if (
      await page.evaluate(
        () =>
          window.observe().waiting ||
          document.querySelector('#webhits')?.textContent === 'Loading…' ||
          (document.querySelector('video') && !window.observe().playing)
      )
    ) {
      await page.waitForFunction(
        () =>
          (!window.observe().waiting &&
            document.querySelector('#webhits')?.textContent !== 'Loading…' &&
            (!document.querySelector('video') || window.observe().playing)) ||
          !!window.observe().error,
        null,
        { timeout: 15000 }
      )
    }
    return response
  }
  return {
    start,
    reference,
    apply,
    state: async () => ({ ...(await state()), point: pointer }),
    shot: () => page.screenshot({ type: 'jpeg', quality: 85 }),
    close: () => context.close(),
  }
}
