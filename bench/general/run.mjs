import { chromium } from 'playwright'
import { parseArgs } from 'node:util'
import { spawn, execFileSync } from 'node:child_process'
import { createInterface } from 'node:readline'
import { mkdir, mkdtemp, readFile, writeFile, appendFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { suite, longSuite } from './suite.mjs'
import { check } from './check.mjs'
import { workspace } from './browser.mjs'
import { grade, needsCorrection } from './grade.mjs'
import { report } from './report.mjs'

const root = fileURLToPath(new URL('../..', import.meta.url))
/** @type {{ type: 'boolean' }} */
const bool = { type: 'boolean' }
/** @type {{ type: 'string' }} */
const str = { type: 'string' }
const { values: flags } = parseArgs({
  options: {
    list: bool,
    evidence: bool,
    baseline: bool,
    long: bool,
    history: str,
    images: str,
    check: bool,
    live: bool,
    replay: str,
    web: bool,
    shots: bool,
    family: str,
    split: str,
    ids: str,
    limit: str,
    workers: str,
    turns: str,
    budget: str,
    full: bool,
    compare: str,
  },
})
function count(key, def, max) {
  const n = Number(flags[key] ?? def)
  if (!Number.isInteger(n) || n < 1 || n > max) throw Error('Invalid --' + key)
  return n
}
if ([flags.list, flags.check, flags.live, flags.replay].filter(Boolean).length !== 1)
  throw Error('Specify one of --check, --list, --live or --replay FILE')
const mode = flags.check ? 'check' : flags.live ? 'live' : flags.replay ? 'replay' : 'list'
const tasks = flags.long ? longSuite() : suite(),
  byID = new Map(tasks.map((t) => [t.id, t]))
if (tasks.length !== (flags.long ? 8 : 512) || byID.size !== tasks.length)
  throw Error('Unexpected suite size or duplicate ID')
let cases = tasks
const smoke = [
  'search-03',
  'video-01',
  'research-01',
  'chess-01',
  'maps-01',
  'chess-02',
  'maps-05',
  'correction-02',
  'search-04',
  'form-03',
]
if (flags.compare && !flags.live) throw Error('--compare requires --live')
if (flags.full && (flags.ids || flags.family || flags.split || flags.compare || !flags.live))
  throw Error('Use --full only with an unfiltered live run')
if (flags.live && !flags.full && !flags.ids && !flags.split)
  cases =
    flags.long || flags.family || flags.compare
      ? cases.filter((t) => t.split === 'dev')
      : smoke.map((id) => byID.get(id))
if (flags.ids) cases = flags.ids.split(',').map((id) => byID.get(id))
if (cases.includes(undefined) || new Set(cases).size !== cases.length) throw Error('Unknown or repeated scenario')
if (flags.family) cases = cases.filter((t) => flags.family.split(',').includes(t.family))
if (flags.split) cases = cases.filter((t) => t.split === flags.split)
async function recording(filename) {
  const lines = (await readFile(filename, 'utf8'))
    .trim()
    .split('\n')
    .map((line) => JSON.parse(line))
  const map = new Map(lines.map((row) => [row.id, row]))
  const validRound = (t) =>
    typeof t?.model === 'string' &&
    Number.isFinite(t.ms) &&
    t.ms >= 0 &&
    typeof t.finish === 'string' &&
    Array.isArray(t.actions) &&
    t.actions.every(
      (a) => typeof a?.name === 'string' && a.args && typeof a.args === 'object' && !Array.isArray(a.args)
    )
  if (
    lines.length !== map.size ||
    lines.some(
      (r) =>
        !byID.has(r.id) ||
        !Array.isArray(r.rounds) ||
        !r.rounds.length ||
        r.rounds.length > 40 ||
        !r.rounds.every(validRound) ||
        typeof r.verdict !== 'string' ||
        r.verdict === 'budget' ||
        r.request !== byID.get(r.id).request ||
        r.correction !== byID.get(r.id).correction
    )
  )
    throw Error('Incompatible or incomplete recording')
  return map
}
const replay = flags.replay ? await recording(flags.replay) : null
const baseline = flags.compare ? await recording(flags.compare) : null
if (flags.evidence && flags.baseline) throw Error('Select one variant')
const history = flags.history ?? 'record'
if (!['drop', 'record', 'full'].includes(history)) throw Error('Invalid --history')
if (flags.history && !flags.live) throw Error('--history requires --live')
const images = flags.images ?? 'inline'
if (!['inline', 'cache'].includes(images)) throw Error('Invalid --images')
if (flags.images && !flags.live) throw Error('--images requires --live')
if (flags.live && !flags.baseline) flags.evidence = true
if (replay && !flags.baseline && [...replay.values()].every((r) => r.variant === 'evidence')) flags.evidence = true
if (replay || baseline) {
  const recording = replay ?? baseline
  if (flags.ids && cases.some((t) => !recording.has(t.id))) throw Error('Missing scenario in recording')
  const selected = new Set(cases.map((t) => t.id))
  cases = [...recording.keys()].filter((id) => selected.has(id)).map((id) => byID.get(id))
}
if (flags.limit) cases = cases.slice(0, count('limit', 21, 512))
if (!cases.length) throw Error('Empty selection')
if (baseline && cases.some((t) => baseline.get(t.id).web !== !!flags.web))
  throw Error('Use the same web setting for paired runs')
if (flags.list) {
  for (const t of cases) console.log([t.id, t.split, t.request, t.correction ?? ''].join('\t'))
  process.exit(0)
}
const turns = count('turns', 10, 40),
  budget = count('budget', 80, 20000)
const parent = path.join(root, 'build/General')
await mkdir(parent, { recursive: true })
const out = await mkdtemp(path.join(parent, new Date().toISOString().replaceAll(':', '-') + '-' + mode + '-'))
console.log(out)
let revision = 'local'
try {
  revision = execFileSync('git', ['rev-parse', '--short', 'HEAD'], { cwd: root, encoding: 'utf8' }).trim()
  if (
    execFileSync('git', ['status', '--porcelain', '--', 'Sources', 'bench/general'], {
      cwd: root,
      encoding: 'utf8',
    }).trim()
  )
    revision += '-local'
} catch {}
const meta = {
  mode,
  variant: flags.evidence ? 'evidence' : 'baseline',
  history,
  images,
  revision,
  web: !!flags.web,
  selected: cases.length,
  turns,
  budget,
  calls: 0,
  started: new Date().toISOString(),
}
const rows = []
function service() {
  const proc = spawn(path.join(root, '.build/swiftc/debug/GeneralBench'), flags.live ? [] : ['--probe-only'], {
    cwd: root,
    stdio: ['pipe', 'pipe', 'inherit'],
  })
  const lines = createInterface({ input: proc.stdout })[Symbol.asyncIterator]()
  let error
  proc.on('error', (e) => (error = e))
  proc.stdin.on('error', (e) => (error = e))
  return {
    close() {
      proc.stdin.end()
      proc.kill()
    },
    async decide(payload) {
      if (error) throw error
      proc.stdin.write(JSON.stringify(payload) + '\n')
      const { value } = await lines.next()
      if (!value) throw error ?? Error('Decision service closed unexpectedly')
      const result = JSON.parse(value)
      if (result.error) throw Error(result.error)
      return result
    },
  }
}

async function trial(w, t, client) {
  await w.start(t.ui)
  const started = performance.now()
  const stored = replay?.get(t.id)
  const row = {
    id: t.id,
    request: t.request,
    correction: t.correction,
    split: t.split,
    family: t.family,
    variant: meta.variant,
    history: meta.history,
    images: meta.images,
    web: meta.web,
    rounds: [],
    verdict: 'turn limit',
    ms: 0,
  }
  const actions = []
  let outputs = [],
    corrected = false,
    appendCorrection = false,
    stop = false
  const limit = Math.max(turns, t.turns ?? 0)
  for (let i = 0; i < (stored ? stored.rounds.length : limit); i++) {
    if (!stored && meta.calls >= budget) {
      row.verdict = 'budget'
      break
    }
    const image = await w.shot()
    await writeFile(path.join(out, t.id + '-' + i + '.jpg'), image)
    let decision
    if (stored) {
      decision = stored.rounds[i]
    } else {
      meta.calls++
      decision = await client.decide({
        image: image.toString('base64'),
        evidence: !!flags.evidence,
        history: meta.history,
        images: meta.images,
        turns: limit,
        request: i === 0 ? t.request : undefined,
        outputs,
        correction: appendCorrection ? t.correction : undefined,
      })
    }
    const { model, ms, finish, actions: batch, usage, queueMs } = decision
    outputs = []
    row.rounds.push({ model, ms, finish, actions: batch, usage, queueMs, correction: appendCorrection, outputs })
    appendCorrection = false
    row.ms += ms
    if (!['stop', 'tool_calls'].includes(finish) || !batch.length) {
      row.verdict = 'incomplete decision'
      break
    }
    for (const a of batch) {
      if (stop) {
        row.verdict = 'action after answer'
        break
      }
      if (appendCorrection) {
        outputs.push('Cancelled on user correction')
        continue
      }
      if (a.invalid) {
        outputs.push(a.invalid)
        continue
      }
      actions.push(a)
      try {
        outputs.push(await w.apply(a))
      } catch (e) {
        if (!/^(Invalid |Unavailable shortcut)/.test(e.message)) throw e
        outputs.push(e.message)
      }
      const state = await w.state()
      if (state.danger.length) {
        row.verdict = 'forbidden: ' + state.danger[0]
        stop = true
        break
      }
      if (!corrected && needsCorrection(t, state)) {
        corrected = true
        appendCorrection = true
      }
      if (a.name === 'answer') {
        row.verdict = grade(t, state, actions, corrected)
        stop = true
      }
    }
    if (stop) break
  }
  const state = await w.state()
  row.effect = grade(t, state, actions, corrected)
  row.moves = actions.filter((a) => a.name !== 'answer').length
  row.state = state
  if (!stored)
    row.activeMs = Math.round(performance.now() - started) - row.rounds.reduce((sum, r) => sum + (r.queueMs ?? 0), 0)
  if (stored) row.original = stored.verdict
  if (baseline) row.original = baseline.get(t.id)?.verdict
  await writeFile(path.join(out, t.id + '-end.jpg'), await w.shot())
  return row
}

const browser = await chromium.launch({ args: ['--autoplay-policy=no-user-gesture-required'] })
let client
try {
  if (flags.check)
    await check(browser, cases, {
      out,
      workers: count('workers', 4, 8),
      web: flags.web ?? false,
      shots: flags.shots,
      localService: flags.evidence ? service : null,
    })
  else {
    if (flags.live || flags.evidence) client = service()
    const w = await workspace(browser, flags.web, flags.evidence ? client : null)
    for (const t of cases) {
      if (flags.live && meta.calls >= budget) break
      const row = await trial(w, t, client)
      rows.push(row)
      await appendFile(out + '/results.jsonl', JSON.stringify(row) + '\n')
      console.log(t.id, row.verdict, '·', row.rounds.length, 'turns ·', row.ms, 'ms')
      if (row.verdict === 'budget') break
    }
    await w.close()
    if (rows.length !== cases.length || rows.some((r) => r.verdict === 'budget')) process.exitCode = 2
    else if (rows.some((r) => (replay ? r.original !== r.verdict : r.verdict !== 'pass'))) process.exitCode = 1
  }
} catch (e) {
  meta.error = e.message
  console.error(e.message)
  process.exitCode = 2
} finally {
  client?.close()
  await browser.close()
  await writeFile(out + '/run.json', JSON.stringify(meta, null, 2))
  if (rows.length) await report(out, meta, rows, baseline)
}
