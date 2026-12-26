<div align="center">

<img src="docs/images/icon.png" alt="Oppi's icon, a purple octopus in glasses with a tool in every arm" width="148" />

# Oppi for Mac

**Your agents, one click away in the menu bar.**

<p>
  <a href="https://agentlayer.one/docs/workstation/mac-app"><img src="https://img.shields.io/badge/Docs-agentlayer.one-7740EF.svg" alt="Documentation"/></a>&nbsp;
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-Apache_2.0-blue.svg" alt="License"/></a>&nbsp;
  <img src="https://img.shields.io/badge/macOS-26%2B-success.svg" alt="macOS 26 or later"/>&nbsp;
  <img src="https://img.shields.io/badge/Swift-6-F05138.svg" alt="Swift 6"/>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel.png" />
  <img src="docs/images/panel-light.png" alt="The Oppi panel with three agents along the top, Oppi, Nova and Scout, and Oppi's tasks, inbox and recent files below" width="440" />
</picture>

</div>

[AgentLayer](https://github.com/AgentLayer1/agentlayer-agent) gives your AI agent a memory and a list of jobs. Oppi is the optional Mac app beside it: it shows what each agent has for you, keeps their jobs running, and opens the work where you like to work.

## What it does

- **Every agent in one panel.** Inbox, tasks, projects, goals, reports and recent files, a tab per agent. The number beside the octopus is how many things wait for you.
- **Runs the heartbeat.** Turn it on for an agent and Oppi keeps its scheduled jobs going in the background, on the Claude subscription you're already signed in with. Show the session any time to see what it's doing.
- **Opens work where you work.** Press Start and the session opens in [cmux](https://cmux.com) or Rex, or copy the command for any other terminal. Documents open in your default apps, folders in Finder.
- **Stays out of the way.** Click the octopus, do the thing, click away. Or pin the panel and keep it beside your work.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/jobs.png" />
  <img src="docs/images/jobs-light.png" alt="The jobs an agent keeps, such as keeping tasks moving, each one on, on trial or available" width="320" />
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/reports.png" />
  <img src="docs/images/reports-light.png" alt="An agent's inbox with proposals and a note, and its latest reports" width="320" />
</picture>
</div>

## Get started

You need macOS 26, [Xcode 27.3](https://developer.apple.com/xcode/) or later to build it, and an [AgentLayer agent](https://agentlayer.one/docs/getting-started/quickstart) already set up, on a version of the plugin newer than 1.7.0. Oppi uses `zsh` to start things, so `bun` and `claude` must work in a `zsh` terminal.

```bash
git clone https://github.com/AgentLayer1/oppi-mac.git
```

1. Open `Oppi.xcodeproj` and press Run. The octopus appears in your menu bar.
2. Settings opens by itself. Press **Add an Agent…** and choose your agent's folder. Oppi finds the plugin from there.
3. In **Workstation**, choose where sessions open.
4. In **Heartbeat**, turn on the agents whose jobs Oppi should run.

It signs to run on your own Mac as it is. To sign with your team, see [Config/Oppi.xcconfig](Config/Oppi.xcconfig).

## The heartbeat

An agent's scheduled jobs need something awake to run them. Oppi opens an ordinary Claude session for each agent, out of sight, and keeps it there.

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-heartbeat.png" />
  <img src="docs/images/settings-heartbeat-light.png" alt="The Heartbeat settings: on or off for each agent, what runs it, and how often it checks for work" width="560" />
</picture>
</div>

- **It's your subscription.** The session signs in the way your own sessions do. An API key left in your shell profile is dropped first, so it can't bill you by the token.
- **Only one at a time.** If you already run `/heartbeat` in a terminal, Oppi leaves it alone and says which session has it.
- **It looks after itself.** A session that ends is started again. One that stops responding, or can't start, is marked on the icon, and Settings says why.
- **Quitting turns it off.** Oppi asks first, then ends each session properly.

## How it fits together

```mermaid
flowchart LR
  you([You]) -->|click| app[Oppi]
  app -->|"asks what it means"| plugin[AgentLayer plugin]
  plugin <-->|reads and writes| home[(Agent's folder)]
  plugin -->|"open this session"| app
  app --> terminal[cmux, Rex or clipboard]
```

**The plugin decides, the app shows and opens.** Oppi has no rules of its own about tasks, jobs or messages, so everything works without it and nothing is stored twice.

An agent can write anything in its own folder, and the app is built around that. Nothing in the folder ever runs as code here: the page comes from the plugin, the agent's data goes in only as values, the page has no network access, and of the files only documents in the agent's folder open, in your default apps. A web link or an HTML report you click opens in your browser, where a report's own scripts run as any page's do.

## Contributing

[AGENTS.md](AGENTS.md) is the guide to the code, for people and agents alike. The screenshots above are the app photographing itself with made-up agents:

```bash
Scripts/screenshots.sh
```

## License

[Apache 2.0](LICENSE). The terminal behind the heartbeat is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), under the MIT License.
