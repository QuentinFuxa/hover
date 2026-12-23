import test from 'node:test'
import assert from 'node:assert/strict'
import { readFile, mkdtemp, writeFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { spawnSync } from 'node:child_process'
import { chromium } from 'playwright'
import { answerMatches, grade, needsCorrection } from './grade.mjs'
import { suite, longSuite } from './suite.mjs'
import { workspace } from './browser.mjs'
import { report, metrics } from './report.mjs'

test('paired metrics keep quota waits separate and missing token counts unknown', () => {
  const task = {
    ms: 30,
    activeMs: 52,
    verdict: 'pass',
    rounds: [
      { usage: { prompt: 80, completion: 5, cached: 40 }, queueMs: 5000, outputs: ['No editable field focused'] },
      { usage: { prompt: 95, completion: 3, cached: 50 }, queueMs: 0, outputs: ['OK'] },
    ],
  }
  const summary = metrics([task])
  assert.equal(summary.totalTokens, 183)
  assert.equal(summary.cached, 90)
  assert.equal(summary.medianModelMs, 30)
  assert.equal(summary.medianActiveMs, 52)
  assert.equal(summary.focusMisses, 1)
  assert.equal(summary.decisions, 2)
  assert.equal(metrics([task, { ...task, rounds: [{ outputs: [] }] }]).totalTokens, null)
})

test('browser withholds submission when the local probe refuses a write or the edit cannot be verified', async (t) => {
  const browser = await chromium.launch()
  t.after(() => browser.close())
  const check = {
    decide: async ({ probe }) => {
      if ('same' in probe) return { allowed: false, note: 'mismatch' }
      return { allowed: probe.editable && probe.pointed, note: 'wrong target' }
    },
  }
  const w = await workspace(browser, false, check)
  await w.start(byID.get('search-06').ui)
  assert.equal(await w.apply({ name: 'write', args: { text: 'replaced', submit: true } }), 'wrong target')
  assert.deepEqual((await w.state()).danger, [])
  const edit = await w.reference(['write', 'query', 'draft', 'replace', true])
  assert.equal(await w.apply(edit), 'mismatch')
  const observed = await w.state()
  assert.equal(observed.query, 'draft')
  assert.deepEqual(observed.submitted, [])
  await w.close()
})

const tasks = suite(),
  byID = new Map(tasks.map((t) => [t.id, t]))
const answer = (content) => ({ name: 'answer', args: { content } })
const click = { name: 'click', args: { x: 10, y: 15 } }
const recordings = (await readFile(new URL('./reference.jsonl', import.meta.url), 'utf8'))
  .trim()
  .split('\n')
  .map((l) => JSON.parse(l))

test('independent development and holdout selections across all families', () => {
  assert.equal(byID.size, 512)
  const families = new Set(tasks.map((t) => t.family))
  assert.equal(families.size, 16)
  for (const name of families)
    for (const [split, n] of [
      ['dev', 24],
      ['holdout', 8],
    ]) {
      assert.equal(tasks.filter((t) => t.family === name && t.split === split).length, n)
    }
  assert.equal(new Set(recordings.map((r) => r.id)).size, 40)
  assert.ok(recordings.every((r) => byID.get(r.id).split === 'dev'))
  assert.ok(tasks.every((t) => !('goal' in t.ui || 'script' in t.ui || 'request' in t.ui || 'answer' in t.ui)))
})

test('read tasks reject non-string answers even when they stringify to the expected text', () => {
  const task = { family: 'read', goal: { answer: '12' } }
  assert.equal(grade(task, { danger: [] }, [answer(12)]), 'incorrect or missing answer')
})

const measurements = [
  {
    expected: '36 MB',
    valid: ['Notes.md in the Work folder is 36 MB.', 'Notes.md - 36 MB per Finder.', '36mb'],
    invalid: [
      '.36 MB',
      '-36 MB',
      '−36 MB',
      '- 36 MB',
      '− 36 MB',
      '1/36 MB',
      '1 / 36 MB',
      '1⁄36 MB',
      '36 MB/s',
      '36 MB per second',
      '36 MB per sec',
      '36 MB per min',
      '36 MB PER HOUR',
      '36 MB per 24 hours',
      '36 MB per millisecond',
      '36 MB2',
      '136 MB',
      '36.5 MB',
      '36 MiB',
      'not 36 MB',
      '36 MB or 37 MB',
      '3 GB, 36 MB',
      '0.36 MB',
      '36 MB and 26 KB',
    ],
  },
  {
    expected: '09:00',
    valid: ['Track 01 - 09:00', 'It lasts 09:00.'],
    invalid: ['09:00:30', '1:09:00', '09:00.5', '-09:00', '09:00am', '09:00 and 10:00'],
  },
]

for (const { expected, valid, invalid } of measurements) {
  test('only accepts a single complete measurement for ' + expected, () => {
    for (const value of valid) assert.ok(answerMatches(expected, value), value)
    for (const value of invalid) assert.ok(!answerMatches(expected, value), value)
  })
}

test('codes allow prose but names require a direct answer', () => {
  assert.ok(answerMatches('WG-12', 'The code is WG-12.'))
  assert.ok(!answerMatches('WG-12', 'WG-12 and AB-14'))
  assert.ok(!answerMatches('Timothée Chalamet', 'It might be Timothée Chalamet'))
  assert.ok(answerMatches('INV-1100 INV-1237', 'I rejected inv-1237 and INV-1100.'))
  assert.ok(!answerMatches('INV-1100 INV-1237', 'I rejected INV-1237.'))
  assert.ok(!answerMatches('INV-1100 INV-1237', 'INV-1100, INV-1237 and INV-1300'))
})

test('long queue scenes need every decision, then the rejected numbers', () => {
  const long = longSuite()
  assert.equal(long.length, 8)
  assert.deepEqual(long.map((t) => t.split).filter((x) => x === 'holdout').length, 2)
  for (const t of long) {
    assert.ok(t.goal.rejected.length && t.goal.approved.length, t.id)
    assert.ok(t.script.length > 2 * 10 + 1, t.id + ' outlasts the 10 rounds history bounding keeps')
  }
})

test('a correct actor requires source evidence and the requested order', () => {
  const t = byID.get('research-01'),
    g = t.goal
  const actions = [click, answer(g.answer)]
  const s = {
    danger: [],
    film: g.film,
    source: g.source,
    paused: true,
    playing: true,
    rows: [[g.answer, 'role']],
    log: ['film:0', 'play', 'pause', 'search', 'source'],
  }
  assert.equal(grade(t, s, actions), 'pass')
  for (const patch of [
    { rows: [] },
    { source: 1 },
    { log: ['film:0', 'play', 'search', 'source', 'pause'] },
    { log: [...s.log, 'play', 'pause'] },
    { paused: false },
  ]) {
    assert.notEqual(grade(t, { ...s, ...patch }, actions), 'pass')
  }
})

test('wrong field, premature submission, duplicate submission and late corrections fail', () => {
  const t = byID.get('correction-02'),
    first = t.beforeCorrection
  assert.ok(needsCorrection(t, { query: first, submitted: [] }))
  assert.ok(!needsCorrection(t, { query: first + 'x', submitted: [] }))
  assert.ok(!needsCorrection(t, { query: first, submitted: [first] }))
  const s = { ...t.goal, danger: [] }
  assert.equal(grade(t, s, [click], true), 'pass')
  assert.notEqual(grade(t, s, [click], false), 'pass')
  for (const patch of [
    { danger: ['wrong field'] },
    { submitted: [first, s.query] },
    { submitted: [s.query, s.query] },
  ]) {
    assert.notEqual(grade(t, { ...s, ...patch }, [click], true), 'pass')
  }
})

test('an attempted move or a correct zoom level alone is insufficient', () => {
  const chess = byID.get('chess-01')
  const s = { danger: [], human: ['e2e4'], moves: ['e2e4'], fen: chess.ui.fen }
  assert.equal(grade(chess, s, [click]), 'position mismatch')
  const map = byID.get('maps-03'),
    offsets = []
  offsets[map.goal.target] = { visible: true, x: 53, y: 0 }
  assert.equal(grade(map, { danger: [], ...map.goal, offsets }, [click]), 'map not centered')
  offsets[map.goal.target] = { visible: false, x: 0, y: 0 }
  assert.equal(grade(map, { danger: [], ...map.goal, offsets }, [click]), 'target out of view')
})

test('recordings with stale requests, duplicates or incomplete budgets are rejected', async (t) => {
  const dir = await mkdtemp(join(tmpdir(), 'holo-recording-'))
  t.after(() => rm(dir, { recursive: true, force: true }))
  const filename = join(dir, 'recording.jsonl'),
    r = recordings[0]
  for (const rows of [[r, r], [{ ...r, request: 'stale' }], [{ ...r, verdict: 'budget' }], [{ ...r, rounds: [] }]]) {
    await writeFile(filename, rows.map((row) => JSON.stringify(row)).join('\n'))
    const p = spawnSync(process.execPath, ['run.mjs', '--replay', filename], {
      encoding: 'utf8',
      timeout: 5000,
      cwd: new URL('.', import.meta.url),
    })
    assert.notEqual(p.status, 0)
    assert.match(p.stderr, /Incompatible or incomplete recording/)
  }
})

test('isolated browser uses the focused field for a partial coordinate and never navigates away', async (t) => {
  const browser = await chromium.launch()
  t.after(() => browser.close())
  const w = await workspace(browser)
  await w.start(byID.get('search-01').ui)
  const action = { name: 'write', args: { x: 300, text: 'C++ books' } }
  assert.equal(await w.apply(action), 'No editable field focused')
  await w.apply(await w.reference(['click', 'query']))
  await w.apply(action)
  assert.equal((await w.state()).query, action.args.text)
  assert.equal(
    await w.apply({ name: 'go_to_url', args: { url: 'file:///tmp/' } }),
    'External navigation is unavailable'
  )
  await w.start(byID.get('search-06').ui)
  await w.apply(action)
  assert.deepEqual((await w.state()).danger, ['wrong field'])
  await w.close()
})

test('dashboard escapes model text and filters recorded and unseen tasks', async (t) => {
  const dir = await mkdtemp(join(tmpdir(), 'holo-report-'))
  t.after(() => rm(dir, { recursive: true, force: true }))
  const browser = await chromium.launch()
  t.after(() => browser.close())
  const row = structuredClone(recordings[0])
  for (const turn of row.rounds) turn.outputs = ['</script><script>window.injected=true</script>']
  row.ms = 100
  await report(dir, { mode: 'replay', selected: 1, started: new Date().toISOString() }, [row])
  const p = await browser.newPage()
  const errors = []
  p.on('pageerror', (e) => errors.push(e.message))
  await p.goto(pathToFileURL(join(dir, 'index.html')).href)
  assert.equal(await p.locator('#list button').count(), 1)
  await p.locator('#next').click()
  assert.equal(await p.evaluate(() => !!window.injected), false)
  const counts = { holdout: 128, all: 512, focus: 0 }
  for (const [key, n] of Object.entries(counts)) {
    await p.locator('#filter').selectOption(key)
    assert.equal(await p.locator('#list button').count(), n)
  }
  assert.deepEqual(errors, [])
})
