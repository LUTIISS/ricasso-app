// Counts the views and the clicks of this page, for https://admin.ricasso.dev. No cookies, nothing is left on your device,
// and nobody can tell from it who you are. What becomes of it is written down in docs/HOW-IT-WORKS.md.

const address = 'https://admin.ricasso.dev/hit'
/** A section has been seen once its heading was on the screen for this long. Flying past does not count. */
const glance = 1000

/** A word in the address says it best, like ?from=telegram: the apps where links are shared keep to themselves who sent whom. */
function whereFrom() {
  const here = new URL(location.href)
  const told = here.searchParams.get('from') ?? here.searchParams.get('utm_source') ?? new URLSearchParams(here.hash.slice(1)).get('from')
  if (told !== null) {
    // Whoever passes the link on should not tell the same story again.
    for (const name of [...here.searchParams.keys()]) if (name === 'from' || name.startsWith('utm_')) here.searchParams.delete(name)
    if (here.hash.startsWith('#from=')) here.hash = ''
    history.replaceState(history.state, '', here)
  }
  return told ?? (document.referrer ? new URL(document.referrer).hostname : null)
}

/** What a link is for. `null` for everything that is not worth a line. */
function nameOf(link, wasStopped) {
  if (link.matches('.language')) return 'language'
  // On a phone the button passes the address on, and the archive stays where it is.
  if (link.pathname.endsWith('.zip')) return wasStopped ? 'share' : 'download'
  if (link.hostname === 'github.com') return 'github'
  if (link.hostname === 'ssadovskiy.com') return 'author'
  return null
}

function start() {
  const sections = [...document.querySelectorAll('section')]
  const known = { visit: crypto.randomUUID(), language: document.documentElement.lang, source: whereFrom(), hasTouch: navigator.maxTouchPoints > 1 }
  let furthest = 0

  // Only the time when the page is really on the screen.
  let before = 0
  let since = document.visibilityState === 'visible' ? performance.now() : null
  // A tab that was opened in the background and closed again was never seen by anybody.
  let wasSeen = since !== null
  const seconds = () => Math.round((before + (since === null ? 0 : performance.now() - since)) / 1000)

  // Whoever scans new addresses opens the page in a real browser as well, waits a moment and is gone. A person moves something.
  let isAlive = false

  let last = ''
  /** Everything there is to say, every time: so it does no harm when a message gets lost. */
  const tell = (click = null) => {
    if (!wasSeen || !isAlive) return
    const message = JSON.stringify({ ...known, furthest, seconds: seconds(), click })
    if (message === last) return
    last = click ? '' : message
    navigator.sendBeacon(address, message)
  }

  const waiting = new Map()
  const watch = new IntersectionObserver((entries) => {
    for (const { target, isIntersecting } of entries) {
      clearTimeout(waiting.get(target))
      if (isIntersecting) waiting.set(target, setTimeout(() => (furthest = Math.max(furthest, sections.indexOf(target.parentElement))), glance))
    }
  }, { threshold: 1 })
  for (const section of sections) watch.observe(section.firstElementChild)

  let isReady = false
  const signs = ['pointermove', 'pointerdown', 'touchmove', 'wheel', 'keydown', 'click']
  const onLife = () => {
    isAlive = true
    for (const sign of signs) removeEventListener(sign, onLife)
    if (isReady) tell()
  }
  for (const sign of signs) addEventListener(sign, onLife, { passive: true })

  const onClick = (event) => {
    if (!(event.target instanceof Element) || event.button > 1) return
    const link = event.target.closest('a')
    const what = link ? nameOf(link, event.defaultPrevented) : event.target.closest('.index .tool') ? 'tool' : null
    if (!what) return
    // The small button in the corner belongs to no section, so the one behind it counts. A tool can be clicked on the first
    // sheet only, and by now it may have carried the page away.
    const behind = what === 'tool' ? sections[0] : sections.findLast((section) => section.getBoundingClientRect().top <= innerHeight / 2)
    tell({ what, place: (event.target.closest('section') ?? behind ?? sections[0]).id })
  }
  addEventListener('click', onClick)
  addEventListener('auxclick', onClick)

  // The page comes first.
  const begin = () => setTimeout(() => {
    isReady = true
    tell()
  }, 1500)
  if (document.readyState === 'complete') begin()
  else addEventListener('load', begin)

  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') {
      since = performance.now()
      if (!wasSeen) begin()
      wasSeen = true
      return
    }
    before += since === null ? 0 : performance.now() - since
    since = null
    tell()
  })
  addEventListener('pagehide', () => tell())
}

// A copy of the page on somebody's disk has nothing to count.
if (location.hostname === 'ricasso.dev') {
  // A browser may prepare the page before anybody has asked for it.
  if (document.prerendering) document.addEventListener('prerenderingchange', start, { once: true })
  else start()
}
