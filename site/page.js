// Scrolling works the knife. The handle holds a real screen of the app, and every section of the page is a scene: which
// screen is in the handle, which tools are open, and where the camera looks.
//
// Places inside of a screen are written in its own points from the upper left corner, the way one reads them off a picture.
import { folded, handle, on, rivet, tools } from './knife.js'

/** The words that are drawn and not written. The rest stands in the pages. */
const language = document.documentElement.lang
const words = {
  ru: {
    jobs: { blade: 'сон', screwdriver: 'громкость', tweezers: 'микрофон', scissors: 'буфер', awl: 'разогрев', saw: 'удаление', magnifier: 'нагрузка и батарея' },
    command: 'острая команда', ricasso: 'рикассо', handle: 'рукоять', icon: 'значок', share: 'Отправить на Mac', clock: 'чт 24 дек. 21:41',
  },
  en: {
    jobs: { blade: 'sleep', screwdriver: 'volume', tweezers: 'microphone', scissors: 'clipboard', awl: 'warm-up', saw: 'removal', magnifier: 'load and battery' },
    command: 'a sharp command', ricasso: 'ricasso', handle: 'handle', icon: 'the icon', share: 'Send to my Mac', clock: 'Thu 24 Dec 21:41',
  },
}[language]

const panel = [716, 424]
const sizes = { history: [716, 448], programs: [960, 620], load: [960, 620], battery: [960, 620], 'notice-mute': [223, 56], 'notice-frozen': [380, 56] }
const sizeOf = (screen) => sizes[screen] ?? panel

/**
 * `screen` is in the handle, and turns into `then` while somebody is looking.
 * `open` tells the rivet and the angle of every open tool, clockwise from "to the right".
 * `look` is what has to be seen: the middle and the shorter side. `near` is the same for a narrow sheet.
 * `focus` stays bright, the rest of the screen steps back.
 * `marks` are the numbers from the list: a place, and the way from it to the number in pixels.
 */
const scenes = {
  nozh: {
    screen: 'panel', tilt: -9, wide: true, look: [508, 140, 1010], near: [405, 185, 1270],
    open: { screwdriver: ['tl', 250], scissors: ['tl', 288], saw: ['bl', 172], magnifier: ['br', 46], tweezers: [955, -13], awl: ['tr', 272], blade: ['tr', 314] },
  },
  son: {
    screen: 'panel', then: 'panel-lid', look: [220, -40, 640], near: [262, 20, 380], focus: [187, 12, 166, 52],
    open: { blade: ['tl', 328] }, marks: [[214, 60, -24, 70], [341, 44, 40, 86]],
  },
  zvuk: {
    screen: 'panel', then: 'panel-sound', look: [200, 80, 640], near: [206, 130, 460], focus: [12, 70, 388, 213],
    open: { screwdriver: ['tl', 322] }, marks: [[36, 190, -84, 30], [191, 252, 30, 84], [330, 79, 100, -64]],
  },
  mikrofon: {
    screen: 'panel', then: 'panel-mute', look: [520, -20, 640], near: [446, 10, 380], focus: [363, 12, 165, 52],
    open: { tweezers: [778, -120] }, marks: [[390, 60, -40, 80], [348, -120, -70, 30]], message: ['notice-mute', 446, -120],
  },
  bufer: {
    screen: 'history', look: [260, 100, 700], near: [180, 130, 430],
    open: { scissors: ['tl', 318] }, marks: [[176, 25, 110, -90], [14, 240, -74, 40]],
  },
  razogrev: {
    screen: 'panel-frozen', then: 'panel-woken', look: [560, -30, 660], near: [545, -20, 440], focus: [538, 12, 166, 52],
    open: { awl: ['tr', 318] }, marks: [[360, -112, -60, 50], [580, 60, -40, 90]], message: ['notice-frozen', 540, -112],
  },
  programmy: {
    screen: 'programs', look: [715, 214, 815], near: [735, 360, 510], focus: [519, 60, 425, 546],
    open: { saw: ['tr', 209] }, marks: [[528, 141, -70, -34], [528, 181, -70, 40], [875, 573, -62, -58]],
  },
  nagruzka: {
    screen: 'load', look: [570, 330, 700], near: [490, 420, 540],
    open: {}, lens: { angle: 136, scale: 1.6 }, marks: [[322, 345, 66, -54], [735, 585, 24, 62]],
  },
  batareya: {
    screen: 'battery', look: [650, 240, 700], near: [620, 190, 500],
    open: {}, lens: { angle: 168, scale: 1.6 }, marks: [[461, 161, -70, 66], [660, 281, -50, 92]],
  },
  imya: {
    screen: 'panel', look: [850, -30, 560], near: [860, -58, 620], open: { blade: ['tr', 318] },
    names: [['blade', [430, -50], words.command, [-60, -90]], ['blade', [131, 38], words.ricasso, [70, 80], 'grip'], [null, [790, 150], words.handle, [60, 60]]],
  },
  menu: {
    screen: 'panel', isBare: true, look: [400, 130, 780], near: [400, 70, 720], open: {},
    names: [[null, [358, -40], words.icon, [-50, -70]]],
  },
  // Folded again, and ready for the pocket.
  zabrat: { screen: 'panel', tilt: -9, look: [372, 212, 930], near: [358, 212, 1000], open: {} },
}
/** How much the glass enlarges. */
const power = 1.5

const svg = document.getElementById('knife')
const sections = [...document.querySelectorAll('section')]
const order = sections.map((section) => scenes[section.id])
const calm = matchMedia('(prefers-reduced-motion: reduce)')
/** The way to the download on the sheets in between. */
const always = document.querySelector('.corner')

function add(parent, name, attributes = {}, text) {
  const node = document.createElementNS('http://www.w3.org/2000/svg', name)
  set(node, attributes)
  if (text) node.textContent = text
  parent.append(node)
  return node
}
function set(node, attributes) {
  for (const [key, value] of Object.entries(attributes)) node.setAttribute(key, value)
}

// The drawing, from the back to the front

const defs = add(svg, 'defs')
const hatch = add(defs, 'pattern', { id: 'hatch', patternUnits: 'userSpaceOnUse', width: 15, height: 15, patternTransform: 'rotate(45)' })
add(hatch, 'path', { d: 'M0 0V15', class: 'hatching' })
const cut = add(add(defs, 'clipPath', { id: 'screen' }), 'rect', { rx: 16 })
const glass = add(add(defs, 'clipPath', { id: 'glass' }), 'circle')

const world = add(svg, 'g')
const mac = add(world, 'g', { class: 'mac' })
const behind = add(world, 'g')
const body = add(world, 'rect', { class: 'body', rx: handle.corner })
const rivets = ['tl', 'tr', 'bl', 'br'].map((name) => {
  const node = add(world, 'g', { class: 'rivet' })
  add(node, 'path', { d: 'M-21 0H21M0-21V21', class: 'axis' })
  add(node, 'circle', { r: 9, class: 'solid' })
  return { name, node }
})
const screens = add(world, 'g', { 'clip-path': 'url(#screen)' })
const shade = add(world, 'path', { class: 'shade', 'fill-rule': 'evenodd' })
const lens = add(world, 'g', { class: 'lens' })
const enlarged = add(add(lens, 'g', { 'clip-path': 'url(#glass)' }), 'g')
const magnifier = add(world, 'g', { class: 'tool held' })
const messages = add(world, 'g')
const layer = add(svg, 'g')

/** Every picture of the app that is anywhere in the drawing, by its name. */
const pictures = {}
function picture(name, parent) {
  const [width, height] = sizeOf(name)
  const node = add(parent, 'image', { href: `../shots/${language}/${name}.avif`, x: -width / 2, y: -height / 2, width, height, class: 'picture' })
  ;(pictures[name] ??= []).push(node)
  return node
}
// The panel lies under all of its states, so that only the part that changes is seen to change.
for (const name of new Set(['panel', ...order.flatMap((scene) => [scene.screen, scene.then ?? scene.screen])])) picture(name, screens)
for (const scene of order) if (scene.lens) picture(scene.screen, enlarged)
for (const scene of order) {
  if (!scene.message) continue
  const [name, x, y] = scene.message
  const [width, height] = sizeOf(scene.screen)
  picture(name, messages).setAttribute('transform', `translate(${x - width / 2} ${y - height / 2})`)
}
for (const scene of order) for (const node of pictures[scene.then] ?? []) node.classList.add('later')

/** The command a tool replaces is engraved on it. It comes from the text of the page. */
const engraving = { blade: 'son', saw: 'programmy' }

function draft(tool, node) {
  add(node, 'path', { d: tool.body, class: 'solid' })
  add(node, 'path', { d: tool.ricasso, class: 'blunt' })
  for (const d of tool.thin) add(node, 'path', { d, class: 'thin' })
  if (tool.glass) add(node, 'circle', { cx: tool.glass[0], cy: tool.glass[1], r: tool.glass[2], class: 'thin' })
  return node
}
const drawn = Object.fromEntries(Object.entries(tools).map(([name, tool]) => {
  const node = draft(tool, add(behind, 'g', { class: 'tool' }))
  if (engraving[name]) {
    const command = document.querySelector(`#${engraving[name]} code`).textContent.replace('sudo ', '')
    const [x, y, size] = tool.mark
    node.mark = add(node, 'text', { x, y, 'font-size': size, class: 'mark' }, command)
  }
  return [name, node]
}))
// The same magnifier once more, held in front of the screen.
draft(tools.magnifier, magnifier)

// The Mac around the panel in the last scene, in the points of a 14-inch display

const display = { x: -1120, y: -251, width: 1512, height: 982 }
{
  const { x, y, width, height } = display
  const right = x + width
  add(mac, 'rect', { x: x - 20, y: y - 20, width: width + 40, height: height + 46, rx: 36, class: 'solid' })
  add(mac, 'rect', { ...display, rx: 16, class: 'display' })
  add(mac, 'path', { d: `M${x} ${y + 33}H${right}`, class: 'thin' })
  add(mac, 'text', { x: right - 18, y: y + 23, 'text-anchor': 'end', class: 'bar' }, words.clock)
  for (const step of [150, 184, 218]) add(mac, 'rect', { x: right - step - 8, y: y + 9, width: 15, height: 15, rx: 4, class: 'thin' })
  add(mac, 'rect', { x: -17, y: y + 4, width: 34, height: 25, rx: 7, class: 'chosen' })
  const icon = add(mac, 'g', { transform: `translate(0 ${y + 17}) rotate(-38) scale(0.2) translate(-61 -9)`, class: 'icon' })
  add(icon, 'path', { d: 'M12 0H54A12 12 0 0 1 54 24H12A12 12 0 0 1 12 0Z' })
  add(icon, 'path', { d: 'M70-7H104Q116-7 122 4Q111 14 97 14H72Z' })
  add(icon, 'path', { d: 'M8-7L2-34H16L20-7Z' })
}

// The words on the drawing. They are placed in pixels and stay upright, wherever the camera is.

/** Every word on the drawing knows its scene, and where its line starts. */
const notes = []
function note(scene, start, kind = '') {
  const node = add(layer, 'g', { class: `call ${kind}` })
  const line = add(node, 'path')
  add(node, 'circle', { r: 3, class: 'dot' })
  const one = { scene, node, line, start }
  notes.push(one)
  return one
}
/** A place on the screen, as seen from its middle. */
const inside = (scene, [x, y]) => [x - sizeOf(scene.screen)[0] / 2, y - sizeOf(scene.screen)[1] / 2]
const lines = []

for (const scene of order) {
  scene.marks?.forEach(([x, y, dx, dy], index) => {
    const one = note(scene, () => inside(scene, [x, y]))
    one.way = [dx, dy]
    one.number = add(one.node, 'g')
    add(one.number, 'circle', { r: 15, class: 'number' })
    add(one.number, 'text', { dy: '0.34em', 'text-anchor': 'middle' }, String(index + 1))
  })
  scene.names?.forEach(([tool, point, text, way, kind]) => {
    const { node, line } = note(scene, () => (tool ? on(spots[tool], point) : inside(scene, point)), kind)
    const side = way[0] < 0 ? -1 : 1
    const label = add(node, 'text', { 'text-anchor': side < 0 ? 'end' : 'start' }, text)
    // A shelf under the word, as the standard wants it. On a small sheet it is closer.
    lines.push(() => {
      const [dx, dy] = way.map((length) => length * Math.min(stage.height / 600, 1))
      set(label, { x: dx + side * 10, y: dy - 8 })
      set(line, { d: `M0 0L${dx} ${dy}h${side * (label.getComputedTextLength() + 20)}` })
    })
  })
}

// On the first sheet every tool is a way to its own one.
const hint = add(layer, 'g', { class: 'call hint' })
add(hint, 'rect', { height: 34, y: -17, rx: 17, class: 'number' })
add(hint, 'text', { dy: '0.34em', 'text-anchor': 'middle' })
for (const [name, node] of Object.entries(drawn)) {
  const target = sections.find((section, index) => index > 0 && (order[index].open[name] || (name === 'magnifier' && order[index].lens)))
  node.addEventListener('click', () => current === order[0] && target.scrollIntoView())
  node.addEventListener('pointerenter', () => {
    if (current !== order[0]) return
    const label = hint.querySelector('text')
    label.textContent = words.jobs[name]
    const width = label.getComputedTextLength() + 32
    set(hint.querySelector('rect'), { x: -width / 2, width })
    const [x, y] = seen(on(spots[name], tools[name].tip))
    hint.setAttribute('transform', `translate(${Math.min(Math.max(x, width / 2 + 12), stage.width - width / 2 - 12)} ${Math.max(y - 34, 30)})`)
    hint.classList.add('on')
  })
  node.addEventListener('pointerleave', () => hint.classList.remove('on'))
}

// A phone has no use for a Mac app, but it can pass the address on.
if (navigator.share && matchMedia('(pointer: coarse)').matches) {
  for (const button of document.querySelectorAll('.button, .corner')) {
    button.textContent = words.share
    button.addEventListener('click', (event) => {
      event.preventDefault()
      navigator.share({ title: 'Ricasso', url: location.href }).catch(() => {})
    })
  }
}

// The camera

let stage = { width: 1, height: 1, narrow: false }

const mix = (from, to, part) => from + (to - from) * part
const both = (from, to, part) => from.map((value, index) => mix(value, to[index], part))
const ease = (part) => part * part * (3 - 2 * part)

/** The middle of the picture on the sheet, and how many pixels a point is. */
function view(scene) {
  const [width, height] = sizeOf(scene.screen)
  const [x, y, side] = stage.narrow ? scene.near : scene.look
  const room = stage.narrow ? [stage.width, stage.height] : [stage.width * 0.6, stage.height]
  return { x: x - width / 2, y: y - height / 2, zoom: Math.min(...room) / side, tilt: scene.tilt ?? 0 }
}

/** The nearest place on the sheet where a number can be read: not cut off, and not behind the button in the corner. */
function keep([x, y]) {
  const margin = 24
  const place = [Math.min(Math.max(x, margin), stage.width - margin), Math.min(Math.max(y, margin), stage.height - margin)]
  const isBehind = !stage.narrow && place[0] > stage.width - always.offsetWidth - margin && place[1] > stage.height - always.offsetHeight - margin
  return isBehind ? [place[0], stage.height - always.offsetHeight - margin] : place
}

/** The rivet and the angle of a tool on the way from one scene to the next. */
function turn(from, to, part) {
  if (from && to && from[0] !== to[0]) return part < 0.5 ? turn(from, null, part * 2) : turn(null, to, part * 2 - 1)
  const corner = (from ?? to)[0]
  // Tools on the left open upwards against the clock, so for them "folded" is the end of the full turn.
  const home = folded(corner) || ((from ?? to)[1] > 180 ? 360 : 0)
  return [corner, mix(from ? from[1] : home, to ? to[1] : home, part)]
}

const place = (node, { x, y, angle, scale }) => node.setAttribute('transform', `translate(${x} ${y}) rotate(${angle}) scale(${scale})`)

/** The knife opens by itself once, when the page does: one tool after another, and the blade comes last. */
const opening = { start: null, each: 620, step: 110 }
const hero = order[0]
hero.order = Object.keys(hero.open)
opening.length = opening.each + opening.step * (hero.order.length - 1)
opening.isOver = calm.matches

function unfolded(name) {
  if (opening.isOver) return 1
  const time = (opening.start === null ? 0 : performance.now() - opening.start) - opening.step * hero.order.indexOf(name)
  const rest = 1 - Math.min(Math.max(time / opening.each, 0), 1)
  // A little too far and back, as a spring does it.
  return 1 - rest ** 3 * (1 - 2.2 * (1 - rest))
}

function open(now) {
  opening.start ??= now
  opening.isOver = now - opening.start >= opening.length
  draw(position())
  if (!opening.isOver) requestAnimationFrame(open)
}

let current = null
/** Where every open tool is right now, and where a point of the world is on the sheet. */
let spots = {}
let seen = (point) => point

function draw(position) {
  const index = Math.min(Math.floor(position), order.length - 1)
  const from = order[index]
  const to = order[Math.min(index + 1, order.length - 1)]
  // The first and the last part of the way the picture stands still: that is when the words are read.
  const way = Math.min(Math.max((position - index - 0.24) / 0.52, 0), 1)
  const part = calm.matches ? Math.round(way) : ease(way)
  const isStill = part === 0 || part === 1
  const scene = part < 0.5 ? from : to

  // The camera
  const [a, b] = [view(from), view(to)]
  const zoom = Math.exp(mix(Math.log(a.zoom), Math.log(b.zoom), part))
  const tilt = mix(a.tilt, b.tilt, part)
  const eye = [mix(a.x, b.x, part), mix(a.y, b.y, part)]
  const middle = stage.narrow ? [stage.width / 2, stage.height / 2] : [stage.width * 0.7, stage.height / 2]
  world.setAttribute('transform', `translate(${middle}) scale(${zoom}) rotate(${tilt}) translate(${-eye[0]} ${-eye[1]})`)
  seen = (point) => on({ x: middle[0], y: middle[1], angle: tilt, scale: zoom }, [point[0] - eye[0], point[1] - eye[1]])

  // The handle around the screen
  const size = both(sizeOf(from.screen), sizeOf(to.screen), part)
  const [width, height] = size
  set(body, { x: -width / 2 - handle.end, y: -height / 2 - handle.edge, width: width + handle.end * 2, height: height + handle.edge * 2 })
  set(cut, { x: -width / 2, y: -height / 2, width, height })
  for (const { name, node } of rivets) node.setAttribute('transform', `translate(${rivet(name, size)})`)
  const bare = mix(from.isBare ? 1 : 0, to.isBare ? 1 : 0, part)
  for (const node of [behind, body, ...rivets.map((one) => one.node)]) node.style.opacity = 1 - bare
  mac.style.opacity = bare

  // The tools
  spots = {}
  for (const [name, node] of Object.entries(drawn)) {
    let [start, end] = [from.open[name], to.open[name]]
    node.style.visibility = start || end ? 'visible' : 'hidden'
    if (!start && !end) continue
    const isOpening = from === hero && !opening.isOver
    const spot = { angle: 180, scale: tools[name].scale }
    if (tools[name].slides) {
      const slot = [width + handle.end - 50, -handle.edge / 2]
      if (isOpening) start = both(slot, start, unfolded(name))
      const [x, y] = both(start ?? slot, end ?? slot, part)
      Object.assign(spot, { x: x - width / 2, y: y - height / 2 })
    } else {
      if (isOpening) start = turn(null, start, unfolded(name))
      const [corner, angle] = turn(start, end, part)
      const [x, y] = rivet(corner, size)
      Object.assign(spot, { x, y, angle })
    }
    spots[name] = spot
    place(node, spot)
    // Letters never stand on their heads.
    if (node.mark) {
      const { x, y, width, height } = (node.box ??= node.mark.getBBox())
      const isOver = Math.cos(((spot.angle + tilt) * Math.PI) / 180) < 0
      node.mark.setAttribute('transform', isOver ? `rotate(180 ${x + width / 2} ${y + height / 2})` : '')
    }
  }

  // The magnifier in front of the screen
  const isHeld = from.lens || to.lens
  for (const node of [lens, magnifier]) node.style.opacity = isHeld ? mix(from.lens ? 1 : 0, to.lens ? 1 : 0, part) : 0
  if (isHeld) {
    const [x, y] = rivet('tr', size)
    const { scale } = from.lens ?? to.lens
    const spot = { x, y, scale, angle: mix(from.lens?.angle ?? 180, to.lens?.angle ?? 180, part) }
    place(magnifier, spot)
    const [cx, cy, r] = tools.magnifier.glass
    const middle = on(spot, [cx, cy])
    set(glass, { cx: middle[0], cy: middle[1], r: r * scale })
    enlarged.setAttribute('transform', `translate(${middle}) scale(${power}) translate(${-middle[0]} ${-middle[1]})`)
  }

  // What is in the handle
  current = scene
  for (const [name, nodes] of Object.entries(pictures)) {
    const isShown = name === scene.screen || (name === 'panel' && scene.screen.startsWith('panel')) || name === scene.message?.[0]
    for (const node of nodes) node.classList.toggle('on', isShown)
  }
  for (const node of pictures[scene.then] ?? []) node.classList.toggle('on', isStill)

  if (scene.focus && isStill) {
    const [x, y, w, h] = scene.focus
    const r = 10
    const hole = `M${x + r} ${y}h${w - 2 * r}a${r} ${r} 0 0 1 ${r} ${r}v${h - 2 * r}a${r} ${r} 0 0 1 ${-r} ${r}h${2 * r - w}a${r} ${r} 0 0 1 ${-r} ${-r}v${2 * r - h}a${r} ${r} 0 0 1 ${r} ${-r}z`
    set(shade, { d: `M0 0H${width}V${height}H0Z${hole}`, transform: `translate(${-width / 2} ${-height / 2})` })
  }
  shade.classList.toggle('on', !!scene.focus && isStill)

  // The words
  for (const one of notes) {
    const isOn = isStill && one.scene === scene
    one.node.classList.toggle('on', isOn)
    if (!isOn) continue
    const at = seen(one.start())
    one.node.setAttribute('transform', `translate(${at})`)
    if (!one.number) continue
    const [dx, dy] = keep([at[0] + one.way[0], at[1] + one.way[1]]).map((value, axis) => value - at[axis])
    const rest = 1 - 15 / Math.hypot(dx, dy)
    set(one.line, { d: `M0 0L${dx * rest} ${dy * rest}` })
    one.number.setAttribute('transform', `translate(${dx} ${dy})`)
  }
  svg.classList.toggle('index', scene === hero && isStill)
  if (scene !== hero || !isStill) hint.classList.remove('on')
  // The first and the last sheet have a button of their own.
  always.classList.toggle('on', scene !== hero && scene !== order.at(-1))
  // Words that come over the drawing need something quiet behind them.
  document.body.classList.toggle('wide', !!from.wide && part < 0.1)
}

/** 2.5 means halfway between the third and the fourth section. */
function position() {
  // On a narrow sheet the words start under the drawing, so their upper edge counts instead of their middle.
  const line = stage.narrow ? stage.height + 90 : innerHeight / 2
  const marks = sections.map((section) => {
    const box = section.getBoundingClientRect()
    return stage.narrow ? box.top : box.top + box.height / 2
  })
  if (marks[0] >= line) return 0
  const last = marks.findLastIndex((mark) => mark <= line)
  if (last === marks.length - 1) return last
  return last + (line - marks[last]) / (marks[last + 1] - marks[last])
}

let waiting = false
function refresh() {
  if (waiting) return
  waiting = true
  requestAnimationFrame(() => {
    waiting = false
    draw(position())
  })
}

/** Drawn at once: the first picture has to be there together with the words. */
function measure() {
  const box = svg.getBoundingClientRect()
  const narrow = getComputedStyle(svg.parentElement).borderBottomWidth !== '0px'
  stage = { width: box.width, height: box.height, narrow }
  svg.setAttribute('viewBox', `0 0 ${box.width} ${box.height}`)
  lines.forEach((fit) => fit())
  draw(position())
}

addEventListener('scroll', refresh, { passive: true })
addEventListener('resize', measure)
calm.addEventListener('change', refresh)
document.fonts.ready.then(measure)
measure()
if (!opening.isOver) requestAnimationFrame(open)
