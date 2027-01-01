<div align="center">

<img src="docs/images/icon.png" alt="Oppi's icon, a purple octopus in glasses with a tool in every arm" width="140" />

# Oppi for Mac

### Your AI agents, one click away in the menu bar.

See what they did, what they need from you, and what comes next.

<p>
  <a href="https://agentlayer.one/docs/workstation/mac-app"><img src="https://img.shields.io/badge/Docs-agentlayer.one-7740EF.svg" alt="Documentation"/></a>&nbsp;
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-Apache_2.0-blue.svg" alt="License: Apache 2.0"/></a>&nbsp;
  <img src="https://img.shields.io/badge/macOS-26%2B-success.svg" alt="macOS 26 or later"/>&nbsp;
  <img src="https://img.shields.io/badge/Swift-6-F05138.svg" alt="Swift 6"/>
</p>

**Download coming soon** · **[Get started](#get-started)** · **[Read the docs](https://agentlayer.one/docs/workstation/mac-app)** · **[Meet Oppi](https://agentlayer.one/oppi)**

<br />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview.png" />
  <img src="docs/images/overview-light.png" alt="The Oppi panel three times, on an agent's jobs, on its tasks and inbox, and on its reports, with three agents along the top: Oppi, Nova and Scout" width="900" />
</picture>

</div>

## What is this?

[AgentLayer](https://github.com/AgentLayer1/agentlayer-agent) turns Claude Code, Codex or Antigravity into an agent that remembers your work and looks after [jobs of its own](https://agentlayer.one/docs/use/responsibilities), such as a morning brief or keeping your tasks moving. Everything it knows is a folder of plain files on your computer.

Oppi is the Mac app for it. It sits in your menu bar, shows what each agent has for you, and keeps their jobs running. It's optional: your agents work without it.

## What it does

| | |
|---|---|
| 📥 **One inbox** | What your agents [propose](https://agentlayer.one/docs/use/proposals) and what they [noticed](https://agentlayer.one/docs/use/notes). Start it, put it off, or dismiss it. The number beside the octopus is how many things wait for you |
| 🗂️ **Every agent, one panel** | Tasks, projects, goals, reports and recent files, with a tab for each agent |
| 💓 **Jobs that keep running** | Switch on an agent's [heartbeat](https://agentlayer.one/docs/use/heartbeat) and Oppi runs it out of sight: in Claude Code, on the plan you already have, or with no AI at all |
| 🔔 **A tap on the shoulder** | A notification when a job has something for you. New cards send at most ten a day for each agent. Click it and the panel opens on that agent. Or turn them off |
| 📅 **Your week, if you share it** | Tick the calendars each agent may see, and it plans around your day. It gets titles, times and calendar names, never places, notes or guests. Nothing is shared until you tick it |
| 🚀 **Work opens where you work** | Press Start and a session opens in [Rex](https://superlogical.com/rex) or [cmux](https://cmux.com), already briefed. Any other terminal: Oppi copies the command |
| ✨ **Always current** | A new version downloads quietly, and a button by the gear installs it when you're ready |
| 📌 **Out of the way** | Click the octopus, do the thing, click away. Or pin the panel beside your work |

## Get started

You need a Mac on macOS 26 or later, and [an AgentLayer agent](https://agentlayer.one/docs/getting-started/quickstart) on version 1.8.0 or later of the plugin.

**The download is coming soon.** Until then, [build it from source](#contributing): one script puts Oppi in Applications and opens it.

The octopus appears in your menu bar, and Settings opens. Then:

1. **Add your agent.** Press **Add an Agent…** and choose its folder, such as `~/Documents/Agents/Oppi`. If macOS asks whether Oppi may open files in your Documents folder, allow it.
2. **Choose your terminal** in **Workstation**. We recommend [Rex](https://superlogical.com/rex/download): it's free, and your sessions keep running when you close its window.
3. **Turn on the heartbeat** in **Heartbeat**, for each agent whose jobs should run. Choose **Run with** first: **Claude**, **Codex**, or **Checks only** if you have neither.
4. **Allow notifications** when macOS asks, if you want them. **Notifications** in Settings turns them off again.

The [docs](https://agentlayer.one/docs/workstation/mac-app) walk through each part of the panel.

## The heartbeat

An agent's jobs need something awake to run them. For each agent, pick what does it:

- **Claude** runs every job, in an ordinary Claude Code session that Oppi opens out of sight and looks after.
- **Codex** runs every job too, each in a short Codex turn of its own, on your ChatGPT plan. It shows for an agent that is set up for Codex. Web news and the web scout need a search key there.
- **Checks only** runs reminders and checks, such as pull requests, CI and new versions, with no AI. Briefs, task suggestions and brain refreshes need Claude or Codex.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-heartbeat.png" />
  <img src="docs/images/settings-heartbeat-light.png" alt="The Heartbeat settings: on or off for each agent, what runs it, and how often it checks for work" width="560" />
</picture>
</div>

- **Claude uses your plan.** The session signs in the way your own do, or on the agent's [own account](https://agentlayer.one/docs/run/billing). An API key left in your shell profile is dropped first, so it can't bill you by the token.
- **One per agent.** If you already run `/heartbeat` in a terminal, Oppi leaves it alone and says which session has it.
- **It looks after itself.** A session that ends is started again. One that can't start or stops responding is marked on the icon, and Settings says why.
- **Quitting turns it off.** Oppi asks first, then ends each heartbeat properly. Turn on **Open at login** in General to have it back after a restart.

## How it fits together

```mermaid
flowchart LR
  you([You]) -->|click| app[Oppi]
  app -->|"asks what it means"| plugin[AgentLayer plugin]
  plugin <-->|reads and writes| home[(Agent's folder)]
  plugin -->|"open this, tell you that"| app
  app --> terminal[Rex, cmux or clipboard]
```

**The plugin decides, the app shows and opens.** Oppi has no rules of its own about tasks, jobs or messages, so nothing is stored twice.

### Safe by design

An agent can write anything in its own folder, so nothing in there ever runs as code in Oppi:

- The page comes from the plugin, and the agent's data goes into it only as values.
- The page has no network access.
- Of the files, only documents inside the agent's folder open. A web link or an HTML report you click opens in your browser, where a report's own scripts run as any page's do.
- Once a day Oppi asks GitHub whether there's a newer version, which you can switch off. It sends nothing else anywhere. Your agents' own sessions talk to Claude, as they do in a terminal.
- Oppi only reads your calendar, and only once you allow it. Each agent's folder gets the calendars you ticked for that agent, and unticking one takes its events away. What an agent has already read may still be in its reports and session notes.
- An update is only installed when it carries our signature.

[What it can reach](https://agentlayer.one/docs/workstation/mac-app#what-it-can-reach) has the details.

## Contributing

Issues and pull requests are welcome. [AGENTS.md](AGENTS.md) is the guide to the code, for people and agents alike.

To build the app you use from source, with [Xcode 27.3](https://developer.apple.com/xcode/) or later, clone this repository and run `Scripts/install.sh`: it builds Oppi and puts it in Applications. To sign it with your own team, see [Config/Oppi.xcconfig](Config/Oppi.xcconfig).

To work on the app, open `Oppi.xcodeproj` and press Run. That copy has settings of its own, so it leaves the Oppi you use alone.

The pictures above are the app photographing itself with made-up agents. To take them again:

```bash
Scripts/screenshots.sh
```

## License

[Apache 2.0](LICENSE), from the makers of [AgentLayer](https://agentlayer.one). The heartbeat's terminal is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) and updates come through [Sparkle](https://sparkle-project.org), both under the MIT License.
