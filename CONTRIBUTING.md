# Working on Ricasso

Bug reports, ideas and pull requests are welcome, in English or in Russian. So are forks: take what you need.

Start with [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md) before you change anything in sleep or sound. Most of what looks odd there has a
reason, and the reason is written down.

```sh
swift test                      # everything
swift run RicassoStage shots    # pictures of every screen, on made-up data
```

## Rules that keep it together

- Every change comes with a test. Its name is a sentence about what the user gets. Break the code once to see the test fail.
- The interface speaks Russian and English, in plain words and without exclamation marks. Every phrase is `L("по-русски",
  "in English")`, both at once. Code, comments and commits are English.
- Steel blue means "on", coral means "you are muted" and "this goes to the Trash", amber means "have a look at this". No other
  colors carry a meaning, and no hex values outside `Theme.swift`. The look is dark in both themes of macOS.
- After a change in the interface look at the pictures. The page shows the same screens: `swift run RicassoStage site/shots site`
  brings it up to date.
- Removing files is the sharpest tool here. A new rule in `TraceRules` or `isAllowed` needs a test for what it must not take.
  Nothing is ever deleted, only moved to the Trash.
- `GitHubWeb` is the only place that goes online, and only to look for a new version. No statistics, no other address: the page and
  the settings promise it.
- After a change in anything that runs in the background measure the idle load: `ps -o cputime=` twice, 40 seconds apart. It is
  0.15 % of one core.
- All accounts of a Mac share Core Audio and the sleep switch. Every new rule there needs a test with two of them.
- What the page says about commands, shortcuts and numbers has to be true, see `SiteTests`.

## Tests leave the Mac alone

People run them on the Mac they work on. So they never touch the general pasteboard, the default devices, any mute switch,
`pmset`, the real Library or the real Trash. Use `NSPasteboard.withUniqueName()`, a temporary folder and the stand-ins. A test window
never becomes key: it would take the keyboard away from whoever is typing. Everything that needs a Mac of its own belongs into
`Tests/CleanMac`, which runs on GitHub only.
