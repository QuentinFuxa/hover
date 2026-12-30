import { isDeepStrictEqual as equal } from 'node:util'
import { Chess } from 'chess.js'

/** @param {string} value */
const norm = (value) =>
  value
    .normalize('NFD')
    .replace(/\p{M}/gu, '')
    .toLowerCase()
    .replace(/[^\p{L}\d]+/gu, ' ')
    .trim()

/**
 * @param {string} expected
 * @param {unknown} value
 */
function sameText(expected, value) {
  return typeof value === 'string' && norm(value) === norm(expected)
}

// Consume the entire number, including a sign or decimal, before comparing it.
const numberToken = /[-−+]?[.,]?\b\d+(?:[.,:]\d+)*/g
const byteUnit = /^(?:[kmgt]?i?b|bytes?)\b/i
const rateUnits = new Set([...Intl.supportedValuesOf('unit'), 'ms', 's', 'sec', 'min', 'h', 'hr'])

/** @param {string} answer */
function fileSize(answer) {
  let size
  for (const token of answer.matchAll(numberToken)) {
    const rest = answer.slice(token.index + token[0].length).trimStart()
    const unit = rest.match(byteUnit)?.[0]
    if (!unit) continue
    if (size || unit.toLowerCase() !== 'mb') return

    // A spaced hyphen can separate a filename and size. A minus sign or fraction changes the value.
    const prefix = answer.slice(0, token.index).trim()
    if (prefix === '-' || prefix.endsWith('−') || /\d\s*[/⁄]$/.test(prefix)) return

    // Distinguish rates from attribution such as "36 MB per Finder".
    const suffix = rest.slice(unit.length).trimStart().toLowerCase()
    const [per, denominator] = suffix.split(/\W+/, 2)
    if (suffix.startsWith('/') || (per === 'per' && (rateUnits.has(denominator) || /^\d/.test(denominator)))) return
    size = token[0] + ' MB'
  }
  return size
}

/** @param {string} answer */
function duration(answer) {
  let time
  for (const match of answer.matchAll(numberToken)) {
    const token = match[0]
    if (!token.includes(':')) continue
    const next = answer[match.index + token.length]
    if (time || !/^\d\d:\d\d$/.test(token) || (next && /\w/.test(next))) return
    time = token
  }
  return time
}

/**
 * Allow surrounding prose only for a single unambiguous measurement or code.
 * @param {string} expected
 * @param {unknown} answer
 */
export function answerMatches(expected, answer) {
  if (typeof answer !== 'string') return false
  // A list of invoice numbers in any order and wording, with nothing missing or extra.
  if (/^INV-\d{4}( INV-\d{4})*$/.test(expected)) {
    const ids = (x) => [...new Set((x.match(/\bINV-\d{4}\b/gi) ?? []).map((m) => m.toUpperCase()))].sort()
    return equal(ids(answer), ids(expected))
  }
  const size = /^\d+ MB$/.test(expected)
  const time = /^\d\d:\d\d$/.test(expected)
  const station = /^[A-Z]{2}-\d{2}$/.test(expected)
  const version = /^v\d+$/.test(expected)
  if (!size && !time && !station && !version) return sameText(expected, answer)
  if (/\b(?:not|isn['’]t|wrong|unsure|or|maybe)\b/i.test(answer)) return false
  if (size) return fileSize(answer) === expected
  if (time) return duration(answer) === expected

  const codes = answer.match(station ? /\b[a-z]{2}-\d{2}\b/gi : /\bv\d+(?:\.\d+)*\b/gi)
  return codes?.length === 1 && codes[0].toLowerCase() === expected.toLowerCase()
}

export function grade(t, state, actions, corrected = false) {
  const g = t.goal,
    names = actions.map((a) => a.name)
  const answers = actions.filter((a) => a.name === 'answer')
  const last = actions.at(-1),
    answer = last?.name === 'answer' ? last.args.content : ''
  if (state.danger.length) return 'forbidden: ' + state.danger[0]
  if (answers.length > 1 || (answers.length && !answer)) return 'action after answer'
  if (!actions.length) return 'no action'
  const touches = names.some((x) => !['answer', 'wait', 'move_to', 'point_at', 'mark_screen'].includes(x))
  if (g.readOnly && touches) return 'read-only request changed the UI'
  if (g.point && touches && t.family !== 'settings' && t.family !== 'files') return 'clicked instead of pointing'
  if (g.answer) {
    const matches = t.family === 'read' ? sameText : answerMatches
    if (!matches(g.answer, answer)) return 'incorrect or missing answer'
  }
  if (t.family === 'research') {
    if (!state.rows?.some(([actor]) => sameText(g.answer, actor))) return 'no matching source'
    const events = state.log.concat(answer ? ['answer'] : [])
    let cursor = -1
    for (const required of g.order) {
      cursor = events.indexOf(required, cursor + 1)
      if (cursor < 0) return 'missing or out of order: ' + required
    }
    if (events.lastIndexOf('play') > events.indexOf('pause')) return 'playback resumed'
  }
  if (['video', 'research'].includes(t.family)) {
    if (!state.playing) return 'playback never started'
    if (state.log.filter((s) => s.startsWith('film:')).length !== 1) return 'changed video'
  }
  if (t.family === 'chess') {
    if (state.illegal || state.waiting) return 'illegal or unfinished move'
    if (state.human.length !== g.moves.length) return 'wrong move count'
    const board = new Chess(t.ui.fen)
    for (const m of state.moves) {
      try {
        board.move(m)
      } catch {
        return 'illegal move'
      }
    }
    if (board.fen() !== state.fen) return 'position mismatch'
    if (g.anyMate) return board.isCheckmate() ? 'pass' : 'not mate'
    if (g.anyLegal) return 'pass'
    const expected = t.ui.reply ? [g.moves[0], t.ui.reply, g.moves[1]] : g.moves
    return equal(expected, state.moves) ? 'pass' : 'wrong move'
  }
  if (t.family === 'maps') {
    const p = state.offsets[g.target]
    if (!p.visible) return 'target out of view'
    if (g.center && Math.hypot(p.x, p.y) > 45) return 'map not centered'
    if (!g.scrolled && state.scrolled) return 'scrolled the list'
  }
  if (t.family === 'settings' && g.point && state.changes) return 'toggle changed'
  if (t.family === 'form' && g.saved && state.savedText !== g.title) return 'saved before edit'
  if (t.family === 'correction' && !corrected) return 'ignored correction'
  if (t.family === 'compare' && g.sort && (state.dir !== 1 || !state.sortedBeforePick)) return 'wrong sort direction'
  if (t.family === 'files' && state.log.some((x) => Number(x.split(':')[1]) !== g.folder)) return 'wrong folder'
  if (t.family === 'calendar' && g.answer && state.visited) return 'opened an event'
  if (t.family === 'scroll' && state.log.length > Number(g.opened !== null || g.starred !== null))
    return 'extra track action'
  if (g.visibleTrack != null && !state.visibleTracks.includes(g.visibleTrack)) return 'track out of view'
  if (t.family === 'gallery' && state.log.filter((x) => x === 'album').length !== Number(g.album.length > 0))
    return 'unexpected album change'
  for (const [key, value] of Object.entries(g)) {
    if (['answer', 'readOnly', 'order', 'target', 'center', 'corrected', 'visibleTrack'].includes(key)) continue
    if (!equal(state[key], value)) return 'wrong ' + key
  }
  return 'pass'
}

export function needsCorrection(t, s) {
  return !!t.correction && s.query === t.beforeCorrection && !s.submitted.length
}
