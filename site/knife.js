// The knife: seven tools around one handle, and the handle holds a real screen of the app.
//
// One unit is one point of the app, and the middle of the screen is the origin. Every tool lies along the x axis to the
// right of its pivot with the edge down, and is turned from there. It is drawn larger than it is and scaled down by `scale`.
// `ricasso` is the part next to the handle that is left blunt.

const scale = 0.6

/** Around the screen: wide ends for the rivets, and a narrow edge above and below. */
export const handle = { end: 74, edge: 26, corner: 64 }

const teeth = () => {
  let path = ''
  for (let x = 660; x >= 226; x -= 24) path += `L${x + 12} 50L${x} 36`
  return path
}

/** `mark` is where the command is engraved: the start of the line, and the size of the letters. */
export const tools = {
  blade: {
    body: 'M0-50H580Q684-50 736-4Q674 62 530 62H236Q218 62 218 46V38H0A44 44 0 0 1 0-50Z',
    ricasso: 'M44-50H218V38H44Z',
    thin: ['M236 36H540Q638 34 700 2'],
    tip: [640, -36], grip: [131, -6], mark: [244, 4, 23],
  },
  screwdriver: {
    body: 'M0-42H500L530-30V22H402Q382 22 374 2A40 40 0 0 0 298 6Q292 42 262 42H0A42 42 0 0 1 0-42Z',
    ricasso: 'M42-42H200V42H42Z',
    thin: ['M500-42V22', 'M426-10H500'],
    tip: [530, -4], grip: [121, 0],
  },
  tweezers: {
    // Pulled out of its slot, not turned.
    slides: true,
    body: 'M-60-15H-14V-11L356-5Q378-3 378 0Q378 3 356 5L-14 11V15H-60Q-78 15-78 0Q-78-15-60-15Z',
    ricasso: 'M-60-15H-14V15H-60Q-78 15-78 0Q-78-15-60-15Z',
    thin: ['M-14 0H360'],
    tip: [120, 6], grip: [-46, 0],
  },
  scissors: {
    body: 'M0-40H222L466-26Q478-16 466-10L242 14Q222 34 196 24H0A32 32 0 0 1 0-40ZM196 6L242-6L450 70Q458 80 446 84L234 40Q206 44 176 58Q120 92 66 92Q56 82 66 74Q116 70 150 44Q172 24 196 6Z',
    ricasso: 'M32-40H150V24H32Z',
    thin: ['M214 8m-13 0a13 13 0 1 0 26 0a13 13 0 1 0-26 0', 'M214 2V14', 'M208 8H220'],
    tip: [466, -18], grip: [91, -8],
  },
  awl: {
    body: 'M0-26H130Q158-26 186-20L384-2Q392 2 384 6L186 22Q158 26 130 26H0A26 26 0 0 1 0-26Z',
    ricasso: 'M26-26H130V26H26Z',
    thin: ['M206 1m-9 0a9 9 0 1 0 18 0a9 9 0 1 0-18 0', 'M236 1H368'],
    tip: [388, 2], grip: [78, 0],
  },
  saw: {
    body: `M0-44H656Q688-44 688-12V36${teeth()}L200 36H0A40 40 0 0 1 0-44Z`,
    ricasso: 'M42-44H200V36H42Z',
    thin: ['M226 16H676'],
    tip: [640, -44], grip: [121, -4], mark: [230, 0, 23],
  },
  magnifier: {
    body: 'M0-34H196Q212-34 222-46A92 92 0 1 1 222 46Q212 34 196 34H0A34 34 0 0 1 0-34Z',
    ricasso: 'M34-34H190V34H34Z',
    thin: ['M268-40Q286-54 308-54', 'M260-24L264-30'],
    glass: [302, 0, 70],
    tip: [394, 0], grip: [112, 0],
  },
}

for (const tool of Object.values(tools)) tool.scale = scale

/** The four rivets of a handle around a screen of this size: top or bottom, left or right. */
export function rivet(name, [width, height]) {
  return [(name[1] === 'r' ? 1 : -1) * (width / 2 + 36), (name[0] === 'b' ? 1 : -1) * (height / 2 - 40)]
}

/** A folded tool points into the handle. */
export const folded = (name) => (name[1] === 'r' ? 180 : 0)

/** A point of a tool on the sheet. */
export function on({ x, y, angle, scale }, [px, py]) {
  const turn = (angle * Math.PI) / 180
  return [x + scale * (px * Math.cos(turn) - py * Math.sin(turn)), y + scale * (px * Math.sin(turn) + py * Math.cos(turn))]
}
