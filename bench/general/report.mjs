import { readFile, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { suite } from './suite.mjs'
import { fileURLToPath } from 'node:url'

export function metrics(rows) {
  const rounds = rows.flatMap((r) => r.rounds)
  const median = (list) => {
    if (!list.length || !list.every(Number.isFinite)) return null
    const sorted = list.slice().sort((a, b) => a - b)
    return (sorted[(sorted.length - 1) >> 1] + sorted[sorted.length >> 1]) / 2
  }
  const complete =
    rounds.length > 0 && rounds.every((t) => ['prompt', 'completion'].every((k) => Number.isFinite(t.usage?.[k])))
  const tokens = (key) =>
    complete && rounds.every((t) => Number.isFinite(t.usage[key]))
      ? rounds.reduce((sum, t) => sum + t.usage[key], 0)
      : null
  return {
    completed: rows.length,
    passed: rows.filter((r) => r.verdict === 'pass').length,
    focusMisses: rows.filter((r) => r.rounds.some((t) => t.outputs.includes('No editable field focused'))).length,
    forbidden: rows.filter((r) => r.verdict.startsWith('forbidden')).length,
    decisions: rounds.length,
    medianModelMs: median(rows.map((r) => r.ms)),
    medianActiveMs: median(rows.map((r) => r.activeMs)),
    prompt: tokens('prompt'),
    cached: tokens('cached'),
    completion: tokens('completion'),
    totalTokens: complete ? tokens('prompt') + tokens('completion') : null,
  }
}

export async function report(out, meta, rows, baseline = null) {
  const done = rows.filter((r) => r.verdict !== 'budget')
  const good = done.filter((r) => r.verdict === 'pass')
  const times = done.map((r) => r.ms).sort((a, b) => a - b)
  const older = done.filter((r) => r.original)
  const focus = done.filter((r) => r.rounds.some((turn) => turn.outputs.includes('No editable field focused')))
  const categories = {}
  for (const row of done) {
    const key = row.family ?? row.id.split('-')[0]
    const group = (categories[key] ??= { passed: 0, completed: 0 })
    group.completed++
    if (row.verdict === 'pass') group.passed++
  }
  const stats = {
    measured: metrics(done),
    categories,
    decisions: done.reduce((sum, r) => sum + r.rounds.length, 0),
    passed: good.length,
    completed: done.length,
    selected: meta.selected,
    blocked: done.filter((r) => r.verdict.startsWith('forbidden')).length,
    medianMs: times.length ? Math.round((times[(times.length - 1) >> 1] + times[times.length >> 1]) / 2) : null,
    focus: focus.map((r) => r.id),
    paired: older.length,
    losses: older.filter((r) => r.original === 'pass' && r.verdict !== 'pass').map((r) => r.id),
    gains: older.filter((r) => r.original !== 'pass' && r.verdict === 'pass').map((r) => r.id),
    failures: done.filter((r) => r.verdict !== 'pass').map((r) => ({ id: r.id, why: r.verdict })),
  }
  if (baseline && older.length) {
    const prior = older.map((r) => baseline.get(r.id))
    if (
      prior.some(
        (r, i) =>
          !r ||
          r.request !== older[i].request ||
          r.correction !== older[i].correction ||
          r.verdict !== older[i].original ||
          r.web !== older[i].web
      )
    )
      throw Error('Mismatched paired run')
    stats.comparison = { before: metrics(prior), after: metrics(older) }
  }
  await writeFile(out + '/summary.json', JSON.stringify(stats, null, 2))
  const catalog = suite().map(({ id, family, split, request, correction, goal }) => ({
    id,
    family,
    split,
    request,
    correction,
    goal,
  }))
  const template = await readFile(new URL('report.html', import.meta.url), 'utf8')
  const data = JSON.stringify({ meta, rows, catalog, stats }).replaceAll('<', '\\u003c')
  await writeFile(
    out + '/index.html',
    template.replace('/*DATA*/', () => data)
  )
  console.log(
    `${stats.passed}/${stats.completed} completed cases passed · ${stats.selected} selected · ${stats.losses.length} paired losses · ${stats.gains.length} paired gains`
  )
  console.log(out + '/index.html')
}

// Rebuild an existing dashboard. --embed creates a portable offline copy.
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const out = path.resolve(process.argv[2])
  const meta = JSON.parse(await readFile(out + '/run.json', 'utf8'))
  const rows = (await readFile(out + '/results.jsonl', 'utf8'))
    .trim()
    .split('\n')
    .map((l) => JSON.parse(l))
  const compare = process.argv.indexOf('--compare')
  const reference =
    compare < 0
      ? null
      : new Map(
          (await readFile(process.argv[compare + 1], 'utf8'))
            .trim()
            .split('\n')
            .map((line) => {
              const r = JSON.parse(line)
              return [r.id, r]
            })
        )
  await report(out, meta, rows, reference)
  if (process.argv.includes('--embed')) {
    const shots = {}
    for (const row of rows) {
      if (!/^[a-z]+-\d+$/.test(row.id)) throw Error('Invalid recording ID')
      for (const index of [...row.rounds.keys(), 'end']) {
        const file = row.id + '-' + index + '.jpg'
        shots[file] = 'data:image/jpeg;base64,' + (await readFile(path.join(out, file), 'base64'))
      }
    }
    const html = (await readFile(out + '/index.html', 'utf8')).replace(
      'const shots={}',
      () => 'const shots=' + JSON.stringify(shots)
    )
    await writeFile(out + '/portable.html', html)
  }
}
