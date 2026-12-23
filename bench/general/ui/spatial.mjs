import { Chess } from '/chess.js'
import { places } from './data.mjs'

export function chess(u, { s, $, shell, btn }) {
  const game = new Chess(u.fen),
    files = 'abcdefgh',
    ranks = '87654321'
  const symbols = { k: '♚', q: '♛', n: '♞', b: '♝', r: '♜', p: '♟' }
  let selected,
    down,
    last = '',
    replyTimer
  s.moves = []
  s.illegal = 0
  s.human = []
  s.waiting = false
  shell(
    'Chess',
    `<div class="split" style="justify-content:center">
    <div id="board"></div><aside class="box"><p class="dim">Analysis board</p><h2 id="turn"></h2>
    <p>${u.flip ? 'Black' : 'White'} at bottom</p><p id="history"></p><div id="pick"></div><p id="message"></p></aside></div>`
  )
  function draw() {
    const html = []
    for (let i = 0; i < 64; i++) {
      const n = u.flip ? 63 - i : i,
        x = n % 8,
        y = n >> 3,
        square = files[x] + ranks[y],
        piece = game.get(/** @type {import('/chess.js').Square} */ (square))
      const cls = [(x + y) % 2 ? 'dark' : '', selected === square ? 'chosen' : '', last === square ? 'last' : ''].join(
        ' '
      )
      html.push(`<div class="square ${cls}" id="${square}">${i % 8 === 0 ? '<b>' + ranks[y] + '</b>' : ''}
        ${piece ? '<span class="' + (piece.color === 'w' ? 'white' : 'black') + '">' + symbols[piece.type] + '&#xfe0e;</span>' : ''}
        ${i >= 56 ? '<em>' + files[x] + '</em>' : ''}</div>`)
    }
    $('board').innerHTML = html.join('')
    $('turn').textContent = game.isCheckmate()
      ? 'Checkmate'
      : game.isDraw()
        ? 'Draw'
        : (game.turn() === 'w' ? 'White' : 'Black') + ' to move' + (game.inCheck() ? ' · Check' : '')
    $('history').textContent = game.history().join('  ·  ')
  }
  function move(from, to, promotion) {
    selected = null
    try {
      const m = game.move({ from, to, promotion })
      last = to
      s.moves.push(m.lan)
      s.human.push(m.lan)
      $('message').textContent = ''
      if (u.reply && s.human.length === 1) {
        s.waiting = true
        replyTimer = setTimeout(() => {
          const reply = game.moves({ verbose: true }).find((m) => m.lan === u.reply) ?? game.moves({ verbose: true })[0]
          if (reply) {
            game.move(reply)
            s.moves.push(reply.lan)
            last = reply.to
          }
          s.waiting = false
          draw()
        }, 135)
      }
    } catch {
      s.illegal++
      $('message').textContent = 'Illegal move'
    }
    $('pick').innerHTML = ''
    draw()
  }
  const sq = (e) => e.target.closest('.square')?.id
  $('board').onpointerdown = (e) => {
    down = sq(e)
  }
  $('board').onpointerup = (e) => {
    const to = sq(e)
    if (!to || s.waiting || $('pick').children.length) return
    const from = down && down !== to ? down : selected
    if (!from || (game.get(to)?.color === game.turn() && down === to)) {
      selected = game.get(to)?.color === game.turn() ? to : null
      draw()
      return
    }
    const candidates = game.moves({ square: from, verbose: true }).filter((m) => m.to === to && m.promotion)
    if (candidates.length) {
      $('pick').innerHTML =
        '<p>Promote to</p>' + ['Queen', 'Rook', 'Bishop', 'Knight'].map((x, i) => btn('qrbn'[i], x)).join(' ')
      for (const p of 'qrbn') $(p).onclick = () => move(from, to, p)
    } else move(from, to)
  }
  draw()
  return {
    read: () => ({ fen: game.fen(), mate: game.isCheckmate(), selected }),
    teardown: () => clearTimeout(replyTimer),
  }
}

export function atlas(u, { s, $, shell, btn }) {
  const coords = places.map(([, x, y]) => [-y / 256, x / 256])
  const order = places.map((_, x) => x)
  shell(
    'Atlas',
    `<div class="split"><aside><form><input id="mapquery" class="fill" placeholder="Find a place"></form>
    <p id="details" class="status">Places nearby</p><div id="list" class="scroll stack">${order.map((x) => btn('row' + x, places[x][0], 'bare')).join('')}</div></aside>
    <div class="fill" id="map"><span id="center">+</span><div id="hud"></div>
      <div id="zoom">${btn('plus', '＋')}${btn('minus', '−')}</div></div></div>`
  )
  const map = L.map('map', {
    crs: L.CRS.Simple,
    minZoom: 6,
    maxZoom: 12,
    zoomControl: false,
    attributionControl: false,
    inertia: false,
    zoomAnimation: false,
    fadeAnimation: false,
    scrollWheelZoom: false,
    markerZoomAnimation: false,
  }).setView(u.origin === null ? [0, 0] : coords[u.origin], u.zoom)
  const project = (x, y) => [-y / 256, x / 256]
  const line = (xy, color, weight) =>
    L.polyline(
      xy.map(([x, y]) => project(x, y)),
      { color, weight, interactive: false, opacity: 1 }
    ).addTo(map)
  for (const [x, y, w, h] of [
    [-255, -210, 172, 140],
    [74, 59, 110, 102],
    [190, -130, 98, 105],
    [-28, -40, 80, 54],
  ]) {
    L.rectangle([project(x, y), project(x + w, y + h)], {
      fillColor: '#b9dcb6',
      fillOpacity: 1,
      stroke: false,
      interactive: false,
    }).addTo(map)
  }
  line(
    [
      [-1800, -580],
      [-415, -200],
      [-337, -61],
      [-90, 66],
      [64, 62],
      [248, -52],
      [490, -22],
      [1600, 680],
    ],
    '#94c9da',
    28
  )
  for (let n = -20; n <= 20; n++) {
    line(
      [
        [-1200, n * 49 - 180],
        [1200, n * 49 + 180],
      ],
      'white',
      n % 4 === 0 ? 7 : 3
    )
    line(
      [
        [n * 50 + 200, -1200],
        [n * 50 - 200, 1200],
      ],
      'white',
      n % 4 === 0 ? 7 : 3
    )
  }
  line(
    [
      [-600, 370],
      [-284, 75],
      [132, -54],
      [640, -590],
    ],
    '#f7cd73',
    6
  )
  s.selected = null
  s.pan = false
  s.wheel = false
  function select(i, center) {
    s.selected = i
    $('details').textContent = places[i][0] + ' · ' + places[i][3]
    coords.forEach((_, n) => $('pin' + n).classList.toggle('active', n === i))
    if (center) map.panTo(coords[i], { animate: false })
  }
  coords.forEach((p, i) => {
    const icon = L.divIcon({ className: 'marker', iconSize: [1, 1], html: btn('pin' + i, places[i][0], 'pin') })
    L.marker(p, { icon, interactive: false, keyboard: false }).addTo(map)
    $('row' + i).onclick = () => select(i, true)
  })
  map.on('click', (e) => {
    const { x, y } = e.originalEvent
    const id = coords.findIndex((_, i) => {
      const b = $('pin' + i).getBoundingClientRect()
      return x >= b.left && x <= b.right && y >= b.top && y <= b.bottom
    })
    if (id !== -1) select(id, false)
  })
  map.on('dragend', () => {
    s.pan = true
  })
  map.once('zoomstart', () => {
    s.selectedBeforeZoom = s.selected
  })
  L.DomEvent.disableClickPropagation($('zoom'))
  $('plus').onclick = () => map.zoomIn()
  $('minus').onclick = () => map.zoomOut()
  $('map').onwheel = (e) => {
    e.preventDefault()
    s.wheel = true
    const delta = Math.min(4, Math.max(1, Math.round(Math.abs(e.deltaY) / 100)))
    map.setZoomAround(map.mouseEventToContainerPoint(e), map.getZoom() - Math.sign(e.deltaY) * delta, {
      animate: false,
    })
  }
  const update = () => ($('hud').textContent = 'Zoom ' + map.getZoom())
  map.on('zoomend', update)
  update()
  $('mapquery').form.onsubmit = (e) => {
    e.preventDefault()
    const i = places.findIndex(([title]) => title.toLowerCase() === $('mapquery').value.toLowerCase().trim())
    if (i !== -1) {
      s.searched = i
      select(i, true)
    } else $('details').textContent = 'No results'
  }
  return {
    read: () => ({
      level: map.getZoom(),
      scrolled: $('list').scrollTop > 0,
      offsets: coords.map((c) => {
        const p = map.latLngToContainerPoint(c),
          a = map.getSize()
        return { x: p.x - a.x / 2, y: p.y - a.y / 2, visible: p.x >= 4 && p.x <= a.x - 4 && p.y >= 4 && p.y <= a.y - 4 }
      }),
    }),
    teardown: () => map.remove(),
  }
}
