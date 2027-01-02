# Oppi for Mac: agent guide

A menu bar app beside the agentlayer plugin. It shows each agent's sidebar in a panel, keeps their heartbeats running, opens sessions in Rex or cmux, and opens files in the operator's default apps. [README.md](README.md) says what it is for; this file is what to know before changing it.

**The plugin decides, the app does.** What a click means, what a session is told and which jobs run belong to the plugin. Windows, processes, permissions and talking to Rex and cmux belong here.

| Folder | What |
| --- | --- |
| `Oppi/main.swift` | One executable, two ways in: the app, or a command the plugin runs and waits for (`open-session`, `resume-session`, `open-file`, `notify`) |
| `Oppi/Notice.swift` | A notification the plugin asked for, and the agent a click on it opens |
| `Oppi/Homes/` | The agents the operator added, the plugin's command line, path checks |
| `Oppi/Workstations/` | Rex and cmux, which only open sessions; the clipboard, for no workstation; the default apps, which open documents; and the checked shapes both take (`SessionLaunch`, `HomeFile`) |
| `Oppi/Panel/` | The icon, the panel, one web view per agent, and one more for every agent's inbox and tasks together |
| `Oppi/Heartbeat/` | The rule that keeps each heartbeat up (`HeartbeatRule`), its hidden terminal session, the ticks with no AI (`HeartbeatChecks`), and the loop over every agent |
| `Oppi/Calendar/` | What an agent may be told about the calendar (`CalendarFile`), the one file that reads it (`CalendarReader`), and when each agent's file is written or taken away (`Calendars`) |
| `Oppi/Updates.swift` | New versions, through Sparkle: this is its user interface, so none of Sparkle's own windows show |
| `Oppi/Settings/` | Agents, Heartbeat, Calendar, Notifications, Workstation, General |
| `Oppi/Screenshots.swift`, `Scripts/screenshots.sh` | The app photographing itself with made-up agents, in debug builds only |
| `Scripts/release.sh`, `Scripts/dmg/` | The download: a signed, notarized disk image, the window it opens on, and the feed that updates every copy |
| `Config/` | Signing, and where updates come from (`Info.plist`). Your own team goes in `Local.xcconfig`, which git ignores |

## Rules

- **Nothing in an agent's home decides what runs.** An agent can write there, and this app isn't sandboxed. The plugin's folder is kept in the app's preferences. The first agent's status line suggests it once, the operator says yes before anything in it runs, and only they change it after that. The page comes from the plugin (`workstations sidebar page`) and the home's data goes into it as values, never as a script.
- **A path from outside is resolved before it is used** (`RealPath`), and `SessionLaunch` and `HomeFile` can only be made from checked parts. Never build a shell line anywhere else.
- **A document opens in the default app for its type** (`Applications.openDocument`), never the app the file names for itself, since an agent can mark its own file to open in Terminal.
- **The panel sizes itself.** Its SwiftUI view sits inside a plain container: as the window's own content view it takes over the size limits and shrinks the window.
- **It stays open for days, so idle costs nothing.** With the panel closed the app looks at each agent's two files every 15 seconds or so, at each heartbeat's lock every 30, and does nothing else. A page out of view never draws: changing a `WKWebView` that has never been on screen leaves a screen timer running (about 120 wakeups a second each), so the page only counts until it is seen. After touching the panel or the page, check with `sample` that no `CVDisplayLink` thread is left.
- **A heartbeat is an interactive session on the operator's subscription.** Never `claude -p`, never an API key: `HeartbeatSession.command` drops one a shell profile exports. On Codex it is the plugin's own runner (`heartbeat run --engine=codex`) in the same hidden terminal, offered only where `ping` lists it, and Ctrl-C turns it off. The other engine, Checks only, has no session: it runs the plugin's `heartbeat tick --checks` about once a minute, stands aside while any session holds the lock, and ends with `heartbeat off`.
- **The plugin's lock says who runs a heartbeat.** The app reads `runner.json` and the last tick and never writes either. It starts a session only when nobody holds the lock, and quitting sends `/heartbeat off` (Ctrl-C on Codex) and waits for the lock to go. After a sleep every lock looks dead until its next beat, so a stale one is only taken over once the Mac has been awake for longer than a beat.
- **An agent's sessions gather in one place:** the Rex session named for it (emoji and name, then the name alone), or the cmux workspace at its folder, the operator's own included. Nothing is remembered between clicks, so renaming one is how the operator changes where work opens.
- **What a session prints is not trusted** (`OutputGuard`): it can't write the clipboard, and a click opens only web links.
- **The plugin decides what is worth a notification**, and how many a day. `Notice` only shows it: refused while the operator hasn't answered macOS, so the plugin shows the Mac's plain kind; silent once they said no, there or in Settings, never by another way.
- **The calendar is only ever read.** macOS has no read-only permission, so our code is what keeps that promise: `CalendarReader` is the only file that may import EventKit, it never saves or removes, and a test fails if either changes. It asks only when the operator presses Allow.
- **An agent sees only the calendars ticked for it**, and that choice lives in the app's preferences, never in a home. `CalendarFile` is the whole of what leaves the app: titles, times and calendar names. An invitation nobody answered is counted and its title goes nowhere, a log included. When in doubt, show less.
- **One copy per identity.** macOS opens whichever copy it likes when a notification is clicked, and the newest takes over, which restarts every heartbeat. So a debug build is `one.agentlayer.oppi.debug`, with preferences of its own, and `Scripts/install.sh` throws its release build away once it is in Applications.
- **An update downloads on its own and installs only on a click, or when the operator quits.** Installing ends every heartbeat properly first, with no question asked. Sparkle takes a feed and a disk image only when both carry our key's signature. A debug build never updates.
- **Click lines are forwarded unread.** The plugin's `parseLine` is the only grammar.
- **Agents meet only on screen.** The All tab draws every agent's inbox and tasks in one page, and each click names the home it came from, which must be one the page shows. No agent's data is ever written to, or handed to the plugin for, another's home.
- **Keep it thin:** one target, one test bundle, two dependencies (SwiftTerm, pinned to the newest version whose build needs no plugin approved, and Sparkle), no helper program of our own. `Workstation` is the only protocol, because it comes in kinds.
- **Tests cover what could run the wrong thing or lose data.** They use throwaway homes (`Fixture`), never a real one, and never a running cmux or Rex.
- A change to what the app and the plugin say to each other goes in both. One that breaks an older side raises `Plugin.protocolVersion` and the plugin's `ping` together. That number is the check, never the plugin's version: 1.8.0 is the first that answers with one.

## Build

Swift 6, macOS 26, Xcode 27.3, built and tested through the Xcode MCP server. Change a build setting with `xcrun xcodeproj`, or in `Config/Oppi.xcconfig` when it is about signing. The App Sandbox is off, since the app runs the operator's own tools, and the hardened runtime is on for a build signed with a team.

After a change to the panel, the page or Settings, run `Scripts/screenshots.sh` and look at the pictures in `docs/images/` before committing them. They are the README's, the plugin's and the site's, so no real name or path may show.

## Release

The site's download button and the README point at `releases/latest/download/Oppi.dmg`, so every release carries a file of exactly that name. Every Oppi already installed reads `releases/latest/download/appcast.xml`, so that goes with it.

The key that signs updates is in the maintainer's Keychain, account `oppi`, and its public half is `SUPublicEDKey` in `Config/Info.plist`. With another key, installed copies refuse every update for 20 days, and then take one only by hand, so keep an exported copy somewhere safe (Sparkle's `generate_keys --account oppi -x <file>`), never in this repository.

1. Raise `MARKETING_VERSION` with `xcrun xcodeproj`, and commit.
2. Run `Scripts/release.sh` in a terminal. It builds, signs with Developer ID, makes the disk image, has Apple notarize it, writes the feed, and prints the line that publishes both. The build number is the commit count, so commit first.
3. Open the image and drag Oppi across before publishing.
