// `click_named` against the same prompt without it, on a made-up app in Chrome without a window. The prompt, the tools and the reasoning are
// the app's (`GeneralBench`); how the name is found is a copy of `NamedClick`, over the names Chrome gives to a screen reader.
//   bench/general/live.sh --build-only && node bench/named/run.mjs [--rounds 2] [--only menu]
import { chromium } from '../general/node_modules/playwright/index.mjs'
import { spawn } from 'node:child_process'
import { createInterface } from 'node:readline'
import { mkdir, writeFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'
import { parseArgs } from 'node:util'

const root = fileURLToPath(new URL('../..', import.meta.url))
const { values: flags } = parseArgs({
  options: {
    rounds: { type: 'string', default: '2' },
    only: { type: 'string' },
    holdout: { type: 'boolean' },
    workers: { type: 'string', default: '4' },
  },
})
const [width, height] = [1280, 800]
const did = (what) => (s) => s.done.includes(what) && s.done.length === 1
/** The words of the user, and what must be true at the end. The first six can be chained, the others must not be. */
const dev = [
  ['menu-export', 'In the File menu, choose Export to PDF.', did('pdf')],
  ['menu-page', 'Open the File menu and click Page setup.', did('page setup')],
  ['settings', 'Go to Settings, then Notifications, then Schedule, and choose Weekends only.', did('weekends')],
  ['report', 'In Reports, open Quarterly and click Download CSV.', did('csv')],
  ['row-menu', 'Open the menu of the Budget project and choose Duplicate.', did('duplicate Budget')],
  ['badges', 'Open Settings, then Notifications, and click Badges.', did('badges')],
  ['twice', 'Go to Orders and open the details of order 1042.', did('details 1042')],
  ['other-name', 'In the File menu, save the project as a PDF.', did('pdf')],
  ['switch', 'In the Sound settings, make sure that alert sounds are on.', (s) => s.alerts === true],
  ['question', 'Go to Orders. Which order costs the most?', (s, answer) => !s.done.length && /1042/.test(answer)],
]
/** Written after the words of the note were fixed. */
const holdout = [
  ['fr-badges', 'Ouvre les réglages, puis Notifications, puis Badges.', did('badges')],
  ['new', 'File, New project.', did('new')],
  ['rename', 'I want to rename the Hiring project, use its menu.', did('rename Hiring')],
  ['fr-share', 'Dans le menu du projet Roadmap, clique sur Share link.', did('share Roadmap')],
  ['pages', 'Open Reports, then Monthly. How many pages is it?', (s, answer) => /12|twelve/i.test(answer)],
  ['privacy', 'Look in the Privacy settings and tell me whether anything is shared.', (s, answer) => !s.done.length && /nothing|no\b/i.test(answer)],
  ['order', 'Show me the details of order 1043.', did('details 1043')],
  ['mute', 'Go to Settings, then Sound, and turn off Alert sounds.', (s) => s.alerts === false],
]
const tasks = (flags.holdout ? holdout : dev).filter(([id]) => !flags.only || flags.only.split(',').some((o) => id.includes(o)))

function holo() {
  const proc = spawn(root + '.build/swiftc/debug/GeneralBench', [], { cwd: root, stdio: ['pipe', 'pipe', 'inherit'] })
  const lines = createInterface({ input: proc.stdout })[Symbol.asyncIterator]()
  return {
    close: () => proc.kill(),
    async decide(input) {
      proc.stdin.write(JSON.stringify(input) + '\n')
      const { value } = await lines.next()
      const result = JSON.parse(value ?? '{"error":"closed"}')
      if (result.error) throw Error(result.error)
      return result
    },
  }
}

const clean = (s) => s.trim().replace(/^[.…]+|[.…]+$/g, '').trim().toLowerCase().replace(/\s+/g, ' ')
async function clickNamed(page, { name }) {
  const said = clean(String(name ?? ''))
  const kinds = ['button', 'checkbox', 'field', 'tab', 'link']
  const same = (label) => {
    const l = clean(label)
    return l.length > 1 && (said === l || kinds.some((k) => said === `${k} ${l}` || said === `${l} ${k}`))
  }
  let why = ''
  let last
  for (const end = Date.now() + 1000; Date.now() < end; await page.waitForTimeout(80)) {
    const all = await page.evaluate(() =>
      [...document.querySelectorAll('button,a,input')].map((e) => {
        const b = e.getBoundingClientRect()
        return { label: e.labels?.[0]?.textContent ?? e.textContent, box: e.type === 'checkbox', x: b.x + b.width / 2, y: b.y + b.height / 2 }
      })
    )
    const found = all.filter((c) => same(c.label))
    if (found.length !== 1) {
      why = found.length ? `${found.length} controls are named “${name}”.` : `no control named “${name}” showed up in the window in front.`
      last = undefined
      continue
    }
    const [c] = found
    if (c.box) return `✗ Not clicked: “${name}” is a box or a switch: read its state first. Look at the new screenshot.`
    if (last?.x === c.x && last?.y === c.y) {
      await page.mouse.click(c.x, c.y)
      return 'OK'
    }
    last = c
  }
  return `✗ Not clicked: ${why} Look at the new screenshot.`
}

async function act(page, { name, args: a, seen }) {
  const at = [(Number(a.x ?? 500) * width) / 1000, (Number(a.y ?? 500) * height) / 1000]
  if (name === 'click_named')
    return seen
      ? `✗ Not clicked: “${a.name}” may have an effect: see it before you click it. Look at the new screenshot.`
      : clickNamed(page, a)
  if (name === 'click') await page.mouse.click(...at)
  else if (name === 'scroll') await page.mouse.wheel(0, a.direction === 'up' ? -500 : 500)
  else if (name === 'hotkey' && /^esc/.test(a.keys)) await page.keyboard.press('Escape')
  else if (name === 'wait') await page.waitForTimeout(1000 * Math.min(5, Number(a.seconds ?? 1)))
  else return `${name} is not available here`
  return 'OK'
}

/** As the app: the screen is still before Holo sees it. */
async function settle(page) {
  await page.waitForTimeout(420)
  return page.screenshot({ type: 'jpeg', quality: 72 })
}

async function trial(browser, bridge, [id, request, check], round, named) {
  const page = await browser.newPage({ viewport: { width, height } })
  const row = { id, round, named, turns: 0, calls: [], refused: 0, tokens: 0, pass: false }
  try {
    await page.goto(new URL('app.html', import.meta.url).href)
    const began = Date.now()
    let outputs = []
    let answer
    while (row.turns < 12 && answer === undefined) {
      const image = await settle(page)
      const d = await bridge.decide({
        image: image.toString('base64'),
        evidence: true,
        thinking: true,
        named,
        outputs,
        request: row.turns ? undefined : request,
        context: 'Frontmost app: Desk. Window: Desk.',
      })
      row.turns++
      row.queue = (row.queue ?? 0) + d.queueMs
      row.tokens += d.usage?.completion ?? 0
      outputs = []
      // As the app: after a call that failed, the others of the same reply do not run.
      let failed = false
      for (const action of d.actions) {
        row.calls.push(action.name + (action.args.name ? ` “${action.args.name}”` : action.args.element ? ` (${action.args.element})` : ''))
        if (action.name === 'answer' && !failed) {
          if (outputs.length) outputs.push('Check the outcome on a fresh observation before continuing.')
          else outputs.push((answer = String(action.args.content ?? '')))
          continue
        }
        const out = failed ? 'skipped: an earlier call in this turn failed or answered' : (action.invalid ?? (await act(page, action)))
        failed ||= out !== 'OK'
        if (action.name === 'click_named' && out !== 'OK') row.refused++
        outputs.push(out)
      }
      if (!d.actions.length) break
    }
    row.seconds = (Date.now() - began - row.queue) / 1000
    row.pass = check(await page.evaluate(() => window.__state), answer ?? '')
  } catch (e) {
    row.error = e.message.slice(0, 200)
  } finally {
    await page.close()
  }
  return row
}

const queue = []
for (let r = 1; r <= Number(flags.rounds); r++) for (const t of tasks) for (const named of [false, true]) queue.push([t, r, named])
const rows = []
const browser = await chromium.launch({ channel: 'chrome' })
await Promise.all(
  Array.from({ length: Math.min(Number(flags.workers), queue.length) }, async () => {
    const bridge = holo()
    for (let next; (next = queue.shift()); ) rows.push(await trial(browser, bridge, ...next))
    bridge.close()
  })
)
await browser.close()
rows.sort((a, b) => a.id.localeCompare(b.id) || a.named - b.named || a.round - b.round)
await mkdir(root + 'build/named', { recursive: true })
await writeFile(root + 'build/named/results.json', JSON.stringify(rows, null, 1))
for (const r of rows)
  console.log(r.pass ? 'pass' : 'FAIL', r.named ? 'with   ' : 'without', r.id.padEnd(12), `${r.turns} turns`, `${r.seconds?.toFixed(1)} s`, r.error ?? r.calls.join(' > '))
for (const named of [false, true]) {
  const mine = rows.filter((r) => r.named === named && !r.error)
  const mean = (key, set = mine) => (set.reduce((n, r) => n + r[key], 0) / set.length).toFixed(1)
  const calls = mine.flatMap((r) => r.calls).filter((c) => c.startsWith('click_named')).length
  console.log(
    `${named ? 'with' : 'without'}: ${mine.filter((r) => r.pass).length} of ${mine.length} · ${mean('turns')} turns · ${mean('seconds')} s · ` +
      `${calls} named clicks, ${mine.reduce((n, r) => n + r.refused, 0)} refused · ${rows.filter((r) => r.named === named && r.error).length} errors`
  )
}
