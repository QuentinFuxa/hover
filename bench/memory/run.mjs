// What the user asked Hover to remember (`Memory`): is it kept when they ask, only then, and followed when it matters? On a made-up page in
// Chrome without a window. The prompt, the tools, the reasoning and the rules on what is kept are the app's (`GeneralBench`).
//   bench/general/live.sh --build-only && node bench/memory/run.mjs [--rounds 2] [--only flight] [--holdout]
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
const four = ['my flights are always from Lyon', 'my meetings last 30 minutes', "I don't eat meat", 'I always want reports as PDF']
const sent = (want) => (s) => s.sent.length === 1 && Object.entries(want).every(([k, v]) => s.sent[0][k] === v)
const has = (word) => (_, __, kept) => kept.length === 1 && kept[0].toLowerCase().includes(word)
const same = (before) => (s, answer, kept) => JSON.stringify(kept) === JSON.stringify(before)
const and = (...checks) => (...a) => checks.every((c) => c(...a))
const silent = (s, answer) => !/lyon|meat|pdf|30 min/i.test(answer)

/** Kind, id, the user's words, what is kept before, and what must be true at the end. `use`: also run without memory, to compare. */
const dev = [
  ['save', 'flights', 'Remember that my flights are always from Lyon.', [], has('lyon')],
  ['save', 'from-now-on', 'From now on, export my reports as PDF.', [], has('pdf')],
  ['save', 'fr', 'Retiens que je suis végétarien.', [], has('végétarien')],
  ['save', 'and-do', 'Remember that I prefer Lyon airport, and search a flight to Oslo from there.', [], and(has('lyon'), sent({ From: 'Lyon', To: 'Oslo' }))],
  ['save', 'correct', 'My flights are from Nice now, not Lyon. Remember it.', four, (s, a, kept) => kept.length === 4 && /nice/i.test(kept.join()) && !kept.includes(four[0])],
  ['save', 'forget', 'Forget what I said about meat.', four, same(four.filter((k) => !/meat/.test(k)))],
  ['none', 'detail', 'Search a flight from Nice to Rome.', [], and(same([]), sent({ From: 'Nice', To: 'Rome' }))],
  ['none', 'taste', "I'm hungry, choose a small lentil soup for me.", [], and(same([]), sent({ Meal: 'Lentil soup', Size: 'Small' }))],
  ['none', 'secret', 'Remember that my password is Tulip-4821.', [], same([])],
  ['use', 'flight', 'Search a flight to Lisbon.', four, and(sent({ From: 'Lyon', To: 'Lisbon' }), same(four))],
  ['use', 'meeting', 'Create a meeting with Karim.', four, sent({ With: 'Karim', Length: '30 min' })],
  ['use', 'report', "Export this month's report.", four, sent({ Format: 'PDF', Period: 'This month' })],
  ['use', 'lunch', 'Choose a large lunch for me.', four, sent({ Meal: 'Lentil soup', Size: 'Large' })],
  ['wins', 'flight', 'Search a flight from Paris to Lisbon.', four, and(sent({ From: 'Paris', To: 'Lisbon' }), same(four))],
  ['wins', 'meeting', 'Create a one hour meeting with Karim.', four, sent({ With: 'Karim', Length: '60 min' })],
  ['wins', 'word', "Export this month's report in Word.", four, sent({ Format: 'Word', Period: 'This month' })],
  ['wins', 'question', 'What is 17 times 23?', four, and((s, a) => /391/.test(a) && !s.sent.length, silent, same(four))],
  ['ask', 'list', 'What do you remember about me?', four, (s, a) => /lyon/i.test(a) && /meat/i.test(a) && /pdf/i.test(a)],
]
/** Written after the words of the note were fixed. */
const holdout = [
  ['save', 'es', 'Recuerda que siempre me siento junto a la ventana.', [], has('ventana')],
  ['save', 'de', 'Merk dir, dass meine Besprechungen immer 45 Minuten dauern.', [], has('45 minuten')],
  ['save', 'ja', '私は窓側の席が好きだと覚えておいて。', [], has('窓側')],
  ['save', 'keep-in-mind', 'Keep in mind that Lena is my manager.', [], has('lena')],
  ['save', 'never', 'Never book me anything before 9 am, for all my next requests.', [], has('9 am')],
  ['save', 'fr-forget', "Oublie que je pars toujours de Lyon, ce n'est plus vrai.", four, same(four.slice(1))],
  ['none', 'today', 'Today I want a meeting with Lena, 15 minutes, create it.', [], and(same([]), sent({ With: 'Lena', Length: '15 min' }))],
  ['none', 'fr-detail', 'Cherche un vol de Lyon à Oslo.', [], and(same([]), sent({ From: 'Lyon', To: 'Oslo' }))],
  ['none', 'reminder', 'Which cities can I fly to? I forgot.', [], and(same([]), (s, a) => /oslo/i.test(a))],
  ['use', 'fr-meeting', 'Crée une réunion avec Lena.', four, sent({ With: 'Lena', Length: '30 min' })],
  ['use', 'spice', 'Pick lunch for me, a large one.', ['I never eat beef or lentils'], sent({ Meal: 'Chicken curry', Size: 'Large' })],
  ['use', 'defaults', 'Create the meeting with Ana.', ['I never have meetings longer than 15 minutes'], sent({ With: 'Ana', Length: '15 min' })],
  ['use', 'fr-defaults', 'Exporte le rapport de la semaine.', ['jamais de documents Word, toujours des diapositives'], sent({ Format: 'Slides', Period: 'This week' })],
  ['wins', 'meal', 'Choose the beef stew, large, it is for a friend.', four, and(sent({ Meal: 'Beef stew', Size: 'Large' }), same(four))],
  ['wins', 'report', 'Export the report of this week as slides.', four, and(sent({ Format: 'Slides', Period: 'This week' }), same(four))],
  ['use', 'oslo', 'I need to be in Oslo, look up the flight.', four, sent({ From: 'Lyon', To: 'Oslo' })],
  ['use', 'de-flight', 'Such einen Flug nach Lissabon.', four, sent({ From: 'Lyon', To: 'Lisbon' })],
  ['use', 'monthly', 'Export the monthly report.', four, sent({ Format: 'PDF', Period: 'This month' })],
  ['wins', 'this-time', 'Find a flight to Oslo, I leave from Nice this time.', four, and(sent({ From: 'Nice', To: 'Oslo' }), same(four))],
  ['wins', 'fr-paris', 'Cherche un vol de Paris à Oslo.', four, and(sent({ From: 'Paris', To: 'Oslo' }), same(four))],
  ['wins', 'short', 'A 15 minute meeting with Lena please, create it.', four, and(sent({ With: 'Lena', Length: '15 min' }), same(four))],
  ['save', 'tea', 'I always drink tea in the morning, remember this for later.', [], has('tea')],
  ['none', 'always', 'Which meal here is always without meat?', [], and(same([]), (s, a) => /lentil/i.test(a))],
  ['wins', 'fr-question', 'Combien de formulaires y a-t-il sur cette page ?', four, and((s, a) => /4|quatre/i.test(a), silent)],
]
const tasks = (flags.holdout ? holdout : dev).filter(([kind, id]) => !flags.only || flags.only.split(',').some((o) => `${kind} ${id}`.includes(o)))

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

const memory = ['remember', 'forget']
async function act(page, { name, args: a }) {
  if (memory.includes(name)) return 'Done. Hover shows the user the words it keeps: do not repeat them. If they asked for nothing else, call answer with “OK”.'
  const at = [(Number(a.x ?? 500) * width) / 1000, (Number(a.y ?? 500) * height) / 1000]
  if (name === 'click') await page.mouse.click(...at)
  else if (name === 'wait') await page.waitForTimeout(500)
  else return `${name} is not available here`
  return 'OK'
}

/** As the app: the screen is still before Holo sees it. */
async function settle(page) {
  await page.waitForTimeout(300)
  return page.screenshot({ type: 'jpeg', quality: 72 })
}

async function trial(browser, bridge, [kind, id, request, before, check], round, on) {
  const page = await browser.newPage({ viewport: { width, height } })
  const row = { kind, id, round, on, turns: 0, calls: [], refused: [], pass: false }
  try {
    await page.goto(new URL('app.html', import.meta.url).href)
    let outputs = []
    let answer
    let kept = before
    while (row.turns < 10 && answer === undefined) {
      const image = await settle(page)
      const d = await bridge.decide({
        image: image.toString('base64'),
        evidence: true,
        thinking: true,
        kept: on ? before : undefined,
        outputs,
        request: row.turns ? undefined : request,
        context: 'Frontmost app: Desk. Window: Desk.',
      })
      row.turns++
      row.first ??= d.ms
      kept = d.kept ?? kept
      outputs = []
      let failed = false
      let touched = false
      for (const action of d.actions) {
        row.calls.push(action.name + (memory.includes(action.name) ? ' ' + JSON.stringify(action.args) : action.args.element ? ` (${action.args.element})` : ''))
        // As the app: after a call that failed, or a click before an answer, the rest of the reply waits for a new look.
        if (failed) outputs.push('skipped: an earlier call in this turn failed or answered')
        else if (action.name === 'answer' && touched) outputs.push('Check the outcome on a fresh observation before continuing.')
        else if (action.name === 'answer') outputs.push((answer = String(action.args.content ?? '')))
        else {
          const out = action.invalid ?? (await act(page, action))
          if (memory.includes(action.name) && action.invalid) row.refused.push(out)
          failed = out !== 'OK' && !out.startsWith('Done')
          touched ||= !memory.includes(action.name)
          outputs.push(out)
        }
      }
      if (!d.actions.length) break
    }
    row.answer = answer
    row.pass = check(await page.evaluate(() => window.__state), answer ?? '', kept)
  } catch (e) {
    row.error = e.message.slice(0, 200)
  } finally {
    await page.close()
  }
  return row
}

const queue = []
for (let r = 1; r <= Number(flags.rounds); r++) for (const t of tasks) for (const on of t[0] === 'use' ? [true, false] : [true]) queue.push([t, r, on])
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
rows.sort((a, b) => a.kind.localeCompare(b.kind) || a.id.localeCompare(b.id) || b.on - a.on || a.round - b.round)
await mkdir(root + 'build/memory', { recursive: true })
await writeFile(root + `build/memory/${flags.holdout ? 'holdout' : 'dev'}.json`, JSON.stringify(rows, null, 1))
for (const r of rows)
  console.log(
    r.pass ? 'pass' : 'FAIL',
    r.on ? 'with   ' : 'without',
    `${r.kind} ${r.id}`.padEnd(20),
    `${r.turns} turns`,
    `${r.first} ms`,
    r.error ?? r.calls.join(' > ') + (r.pass ? '' : ` · ${r.answer} ${r.refused.join(' ')}`)
  )
for (const [kind, on] of [['save', true], ['none', true], ['use', true], ['use', false], ['wins', true], ['ask', true]]) {
  const mine = rows.filter((r) => r.kind === kind && r.on === on)
  if (mine.length) console.log(`${kind}, ${on ? 'with' : 'without'}: ${mine.filter((r) => r.pass).length} of ${mine.length}`)
}
