# How Ricasso works, and why

The ricasso is the part of a blade next to the handle that is left unsharpened on purpose: it is where you put your finger.
This app does the same for the sharp tools of a Mac. `pmset`, `sudo`, process taps, `kill` and `rm` stay sharp, and there is
a safe place to hold them.

One menu bar app for one Mac and one person:

- **Sleep.** One key keeps the Mac awake, the next one even with the lid closed. For a time, until the morning, or while an
  app is open.
- **Sound.** A volume of its own for every app, and the output device.
- **Microphone.** One key mutes every microphone in every app. The main microphone stays the main one when AirPods connect.
- **Clipboard.** History with search, pasting without formatting, text from the screen, colors, text typed in the wrong
  keyboard layout.
- **Load.** Processor, graphics, memory, network and disk as graphs, and who causes it.
- **Battery.** Charge, capacity against the new one, cycles, temperature, power, and a diary of how it ages.
- **Warm-up.** Wakes up apps that macOS has frozen because memory ran out. Nothing is closed, nothing is lost.
- **Apps.** Removes an app together with the files it has left, finds files of apps that are gone, and caches worth
  clearing. Only into the Trash, and with a way back.

The icon opens a panel under itself, the same panel in the middle of the screen, or a window with all the pages: that is a
setting.

## The certificate

`Packaging/make-certificate.sh` puts a self-signed certificate into `~/.config/ricasso-signing`. macOS ties permissions to the
signature, and an ad-hoc signature is new in every build: without the certificate every build would ask for all permissions
again. It never goes into the repository. Whoever has it can make an app that inherits the permissions of the installed ones.

## How it is put together

| Target | What it holds |
| --- | --- |
| `RicassoCore` | Rules and state. Knows macOS only through protocols: `PowerControlling`, `SoundSystem`, `MicrophoneSystem`, `ClipStoring`, `VitalsReading`, `ProgramsSystem`. |
| `RicassoSystem` | The real side of those protocols: IOKit, Core Audio, NSPasteboard, Carbon hotkeys, Vision, the process list, the disk. |
| `RicassoUI` | Everything visible, in SwiftUI. Colors and sizes live in `Theme.swift`. |
| `Ricasso` | The app: menu bar icon, windows, and `Desk`, which connects the rest. |
| `RicassoStandIns` | Made-up macOS services for the tests and the pictures. Not a part of the app. |
| `RicassoStage` | Draws the screens and the icon into PNG files. |

## The page

`site` is one sheet of a drawing, the way engineers drew by hand: light lines on blue, drafting letters. On it lies a
folding knife, and its handle is the app: a real screen, not a picture of one. Every section opens a tool, shows the screen
it stands for, and explains it with numbers. The command that the tool replaces is engraved on the blade. No build and no
dependencies: any static server shows it, for example `python3 -m http.server -d site`.

There are two pages, `ru` and `en`, and the bare address picks one by the language of the browser. They share `style.css`,
`knife.js` with the shapes and `page.js` with the scenes, the camera and the opening. The screens are drawn by the app itself,
in both languages:

```sh
swift run RicassoStage site/shots site   # after a change in the interface
```

They are AVIF files at three pixels to a point, on the made-up data of `Site.swift`. The pictures for link previews in
`site/og` are the first sheet at 1200 by 630. The typeface is OpenGost Type B under the SIL Open Font License
(`site/fonts/OFL.txt`), untouched, because the license does not allow a changed file to keep its name. `SiteTests` checks that
both pages tell the same story, that their commands and shortcuts are the ones the app really uses, that every number in the
text has its place on a screen, and that no picture is missing.

`site/count.js` tells https://admin.ricasso.dev how often the page is opened, how far people read and what they click. No
cookies, nothing is left on the visitor's device, and no address is kept: it goes through a one-way function together with a
random salt that is thrown away at midnight, so nobody can be followed from one day to the next. It counts on ricasso.dev only.
The receiving end is a small worker and not a part of this repository. It is about the page: the app itself reports nothing
to anybody.

The page goes out with the workflow `Site`, on every push that changes it. `Packaging/site.sh` writes the address into the pages
(they say `SITE_URL` where it belongs). Nothing is published until the variable `SITE_DOMAIN` is set, so a fork does not do it
by accident.

## Checks and releases

Every push is tested on GitHub (`CI`): the tests on the oldest macOS that Ricasso runs on and on the newest there is, and after
them the app itself. It is installed on a Mac where it has never been, and used with real clicks and keys
(`Tests/CleanMac/walk.sh`). A small app hums, its volume is turned down, and a loopback device tells what would reach the
speakers. It is frozen and woken, and removed with its files and put back. Every step leaves a picture in the results of
the run.

```sh
./Packaging/release.sh --rehearse   # signs the app, tries it on clean Macs, and publishes nothing
./Packaging/release.sh              # publishes that very archive, with the notes from Packaging/notes/<version>.md
```

A release is signed on the Mac of the maintainer and not on GitHub, because that is where the certificate stays. Whoever gets
hold of the repository or of the account still cannot hand out an app that the installed ones would accept. The archive
waits in a draft, the workflow `Clean Mac` tries it, and there the same app comes with the number 0.0.1 and has to bring itself
up to the latest release. Only then the draft is published. The page and the texts may change after a rehearsal, because they
are not in the app: the release is the commit that was tried. Any other change needs a new rehearsal.

The certificate is not a paid one from Apple, so macOS stops the app at the first start. The page, the readme and the release
notes say what to do then.

## Decisions worth knowing

**A closed lid.** On Apple silicon a power assertion does not survive a closed lid. Only the system-wide
`pmset -a disablesleep 1` does, and it needs root. Ricasso asks for the administrator's password once and installs one
`sudo` rule in `/etc/sudoers.d/ricasso-<uid>` that allows exactly two commands: that switch on and that switch off. The rule
is checked by `visudo` first. Settings can remove it.

The switch stays where it was left, even across a restart, and a Mac that never sleeps in a bag is a hot Mac. So there are
several ways back: the end of the session, a low battery or overheating, retries until the kernel confirms it, a guardian
process that waits for the app to die (`SleepGuardian`, the same executable with a flag), and a note in the preferences
that the next launch reads. "Sleep is back" is said only when the kernel says so.

All accounts of a Mac share this one switch. Ricasso announces a covered lid with the name of its power assertion, and Ricasso in
another account sees it: the last one to leave switches it back. When a person asks for sleep, it comes back at once, and
the session in the other account ends.

**Volume per app.** macOS has none. A process tap mutes the app and hands over its sound, and a private aggregate device
plays it back quieter on the same output (`PlayingTap`). `TapPlan` decides which taps are needed, `TapKeeper` keeps them in
line, and both are tested without Core Audio. What was learned the hard way:

- "Is running output" can be read but never announces a change. "Is running" and "devices" do.
- A stereo mix arrives 12 dB too quiet on a device with eight channels, such as a Studio Display. There the stream is
  copied channel by channel instead.
- A listener added with a block cannot be removed from Swift. `AudioListener` uses the plain C function.
- When the sound server restarts, it forgets every listener.
- An app at full volume is not touched at all: macOS shows an indicator for as long as a tap lives, and a running tap keeps
  the Mac from falling asleep.
- Once, on a clean Mac with macOS 26, a tap muted the app and delivered nothing for as long as it lived, and it answered like any
  other. Hundreds of taps made on purpose did not do it again (the workflow `Sound`), so the reason is not known. A tap has to
  prove itself all the same: if no sound has come through half a second after it was made, it is made anew, at most five times
  and ever more slowly (`TapKeeper.patience`), because an app may really be playing silence.
- Zero is a volume like any other. A tap that only mutes (`CATapMuted`) and is read by nobody does nothing on macOS 27: the
  app plays on at full volume. So a muted app goes through a running tap with a volume of zero. When it falls quiet, the tap
  is stopped and started anew: then it waits for the next sound without running, and lets the Mac sleep.
- An app that mentions the microphone in its `Info.plist` is asked about it as soon as it plays on a device that has one: a
  USB headset, a sound card. Until somebody answers, everything on that device stands still. Ricasso never listens, so it does
  not mention the microphone at all, and macOS hands it silence instead of a question. The streams of that microphone are
  switched off besides (`leaveOwnInputsOff`).
- FaceTime gets no fader. During a call macOS turns down everything but the call, and a call that passes through Ricasso would
  count as "everything". Calls in Safari have the same limit when Safari is turned down.

**Microphones.** The keeper takes back only what macOS switched by itself: to a device that has just appeared, or to a
headset that took the sound along. A choice made by a person in System Settings is respected. While another account is in
front, this one keeps its hands off.

**Clipboard.** The history keeps every type the source app put on the pasteboard, in the same order: a layer copied in
Figma only survives with its private types. Copies marked by password managers are turned away by their type names, before
the text is read. Apple's own apps mark passwords with a flag that has no public name; `Pasteboard.isSensitive` reads it,
and its test fails if macOS ever renames it. Copies from an iPhone nearby are skipped, because reading them makes macOS
show a window. The history lives in `~/Library/Application Support/Ricasso/Clipboard`, closed to other accounts and left out
of backups.

NSPasteboard is read on the main thread only. It is not safe anywhere else: a test with reading threads crashed within
seconds. Text from the screen is read by Vision. When the Mac is short of memory, Vision may refuse to load its model for the
neural engine, and then the processor does the reading.

Pictures of copied images are kept in a small store of our own and not in an `NSCache`. macOS empties those when memory is
short, and a picture that vanishes while it is on the screen is asked for again at once: the list flickered and the
processor never came to rest.

**Load.** The counters are read every two seconds, always, so that a graph is there when the panel opens. The graphs
themselves stand still while nobody is looking (`Monitor.isWatched`): a closed panel would go on laying them out, and a
window that is covered or minimized counts as closed. The thermometers of Apple silicon sit behind the HID system and are
looked up by name, without them one number is missing. Traffic through a VPN is not counted twice, and neither is an opened
disk image. macOS tells apps only the last 32 bits of its network counters, so they start anew every four gigabytes:
`Counters.wrapped` puts that right.

**Frozen apps.** When there is no room left for the swap, macOS pauses the hungriest apps. In the process list they look
awake. Two things together give them away: a flag of the kernel (`PROC_FLAG_PA_SUSP`), which stays for good, even after the
app has gone on, and the suspend count of the task, which is true right now but also counts background pages of the browser.
`SIGCONT` wakes both kinds, the paused and the stopped, and goes only to them: helpers that macOS has put to sleep on purpose
are left alone. Whether somebody has really woken up is looked at before it is said. `FreezeWatch` looks for them in the background, every ten seconds
while memory is short and once a minute otherwise, and says so when macOS has frozen something.

**Battery.** Health is the measured capacity against the capacity of a new battery. macOS has a verdict of its own, smoothed
and a few percent higher, the one in System Settings and the one Apple goes by. No interface tells it, only
`system_profiler`, so it is asked once an hour, shown next to the measured one, and decides whether the battery is worn. The
diary is `~/Library/Application Support/Ricasso/battery.json`, one
line a day.

**Removing apps.** `TraceRules` decides by the name alone whose a file is, and it is strict on purpose: an identifier has to
match from the beginning and up to a dot, a name as a whole, and what two installed apps could both claim belongs to
neither. Whatever only resembles the name is shown and never chosen. Under all this lies `ProgramsOnDisk.isAllowed`: apart
from apps, only things inside of a short list of folders can be moved at all, whatever the interface asks for. Nothing is
deleted here. Everything goes to the Trash the way Finder does it, with a password for what belongs to the administrator,
and one press brings it back.

**The idle cost is close to zero**, 0.15 % of a core with everything closed. Finding out how much room every app takes means
reading all of its folders, so that goes on only while the window is open (`Programs.isWatched`). The walk on the clean Mac
measures the load at the end and fails above two percent.

**Updates.** Once a day the app asks GitHub for the address of the latest release, fetches the archive when the number is
higher, and puts it in its own place (`Updates` decides, `SelfUpdate` does it). It follows wherever GitHub leads, so the
repository may move and get another name. It is the only thing in Ricasso that goes
online, all of it is in `GitHubWeb`, and it sends nothing but its name. What makes it safe is the signature: an archive has to
fulfil the same rule macOS ties the permissions to, our identifier and our certificate (`Signature`). So whoever gets hold of
the releases still cannot hand out an app of their own, and an old version with a known hole is refused by its number. It is
checked twice, after fetching and right before the exchange.

Quitting gives back everything the app holds, a muted microphone too. That is why nothing is offered or installed while the
microphone is muted, an app that plays is turned down, files are being moved, or the Mac works with its lid closed
(`Updates.Hold`). With the lid open a second of ordinary sleep changes nothing. So the old version gives sleep back as always,
leaves word of what was chosen and when it ends (`SleepSession`), and the new one goes on with it. What nobody has
installed takes its place at the next start, before anything is held. The app cannot open its own successor, because the new
one would find it running and step back: the shell waits and does it (`Successor`).

The certificate is good until 2046. Should it ever change, one more version has to go out with the old one, and that version
has to know the new one. Whoever misses it installs the next by hand, and gives the permissions again.

A build without the certificate cannot tell its successor from a stranger's app, so it never updates itself. Neither does an
app that belongs to another account or lies where nobody may write. No framework was used: for one archive without
deltas it would bring more code than all of this, and windows of its own.

**Two languages.** Every phrase is written twice, side by side: `L("Микрофон выключен", "Microphone muted")`. No string files
and no keys: whoever changes one version sees the other. The app follows macOS, and the settings can overrule it. A record
of settings without a language comes from the time when the app spoke only Russian, and stays Russian. The language is one
for the whole process, so the English screens have a test target of their own, and there no word may contain a Russian
letter.

**Lists behind the arrows** are drawn by the app (`Dropdown`) and are not menus of macOS: those open next to the arrow, indent
every line differently, and cannot be read by the tests.

**The window moves only by its glass.** With `isMovableByWindowBackground` a click with the smallest slip of the hand drags
the whole window along, and so does every fader.

## Tests

Names are sentences about what the user gets. The interface is tested in a window outside of every screen
(`Tests/RicassoUITests/Bench.swift`): buttons are pressed by their accessibility names, the faders are moved with mouse
events. The same tests therefore fail when something loses its name for VoiceOver. On the bench lists lie flat, because
SwiftUI does not tell what is inside of a scroll view. Removing apps is tested on a disk made up in a temporary folder, with
a Trash of its own.

Three tests need the keyboard: what is in focus when a window opens. They run only where nobody types (`Keyboard.isFree`), in
an account that is not in front, and on the machines of GitHub.

What needs a whole Mac to itself is left to the clean Macs, see above. And this nobody tests but a person:

- The lid being really closed, and the password dialogs.
- An app that macOS itself has paused. In the tests it is stopped by a signal.

## Finding out what went wrong

```sh
/usr/bin/log show --last 1h --predicate 'subsystem == "com.sergeyaik.ricasso"'
```

The journal holds facts about the system and never the contents of the clipboard.
