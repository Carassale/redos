# RedOS

[![CI](https://github.com/Carassale/redos/actions/workflows/ci.yml/badge.svg)](https://github.com/Carassale/redos/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/Carassale/redos?include_prereleases)](https://github.com/Carassale/redos/releases)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

**An open source alternative to OpenAI Skydive: local, in Italian, for the Mac.**

![RedOS at work: the screen agent opening a menu while the red companion cursor shows each target](assets/demo.gif)

**RedOS is an AI assistant for macOS that lives in the menu bar.** Type or say what you want, in Italian
or English, and RedOS opens apps, clicks buttons, fills fields, answers questions about what is on your
screen, searches the web, draws diagrams and runs your routines. Simple commands are understood on your
Mac in about a second; harder ones go to the AI provider you choose (local or cloud). Anything that
changes something asks first, and a kill switch stops everything at once.

```text
⌥ Space  →  "open Safari and go to apple.com"              → opens Safari on apple.com
"Hey Red" →  "summarize the article on screen"             → reads the page and answers
⌥ Space  →  "draw the login flow with two-factor auth"    → opens an HTML/SVG diagram
```

## Contents

- [Features](#features)
- [RedOS, Skydive and Freefall](#redos-skydive-and-freefall)
- [Requirements](#requirements)
- [Installation](#installation)
- [Setup](#setup)
- [Usage](#usage)
  - [Talking to RedOS](#talking-to-redos)
  - [Controlling the Mac](#controlling-the-mac)
  - [Questions and answers](#questions-and-answers)
  - [Questions about the screen](#questions-about-the-screen)
  - [Multi-step tasks and the screen agent](#multi-step-tasks-and-the-screen-agent)
  - [Diagrams and charts](#diagrams-and-charts)
  - [Routines and triggers](#routines-and-triggers)
  - [Memory and selected text](#memory-and-selected-text)
- [MCP integrations](#mcp-integrations)
- [Settings](#settings)
- [How it works](#how-it-works)
- [Privacy and safety](#privacy-and-safety)
- [Files and data](#files-and-data)
- [Troubleshooting](#troubleshooting)
- [Development](#development)
- [Releases and updates](#releases-and-updates)
- [Roadmap](#roadmap)
- [License and credits](#license-and-credits)

## Features

- **Text and voice**: an island that grows out of the notch on **⌥ Space**, push-to-talk on **⌃⌥ Space**, wake word
  **“Hey Red”**. Speech is recognized on the Mac (SpeechAnalyzer on macOS 26, on-device Speech Recognition on macOS 14–15); answers can be read aloud.
- **Mac control**: open and quit apps, open websites, type text, click, scroll, press buttons and fill
  fields by name (Accessibility), read the screen, run shell commands (always confirmed).
- **Fast and local first**: a deterministic fast path and a small local model (Ollama, *System One*)
  handle everyday commands offline in about a second.
- **AI provider of your choice** (*System Two*) for questions and multi-step tasks: Ollama (local),
  Claude with your claude.ai subscription, GitHub Copilot, OpenAI, Anthropic Claude or Google Gemini.
- **Screen questions**: “what does this page say about pricing?”, “summarize this email” —
  answered by reading the frontmost window, never by acting on it.
- **Screen agent**: tasks like “open the second result” look at the screen, act, and repeat. Each step runs as
  soon as the model has written it, a red companion cursor flies to the target first, and four modes decide how
  far it may go: **Guide**, **Dry run**, **Background** (default) and **Drive**. Sending, deleting, paying and
  passwords always ask you, and a kill switch (**⌃⌥ Esc**) stops everything.
- **Starts while you speak**: a dictated request that is clearly complete starts before you stop talking.
- **Web research** with sources, images and charts: news, weather, exchange rates, any web page — no API keys.
- **Instant answers**: arithmetic, percentages, unit and currency conversions without any model.
- **Diagrams**: flowcharts, sequences, timelines, charts and more, drawn with Mermaid right in the answer.
- **Notes of calls**: live notes, minutes, reminders for the action items, questions about past calls.
- **Routines** with time and app-launch triggers, **memory** of personal facts, actions on **selected text**.
- **MCP**: other apps (VS Code, Claude Code…) can drive RedOS, and RedOS can use the tools of any MCP server.
- **Guided setup**, automatic **updates** (Sparkle, stable and beta channels), **audit log** of every command.
- Italian and English interface and commands.

## RedOS, Skydive and Freefall

[OpenAI Skydive](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) lets ChatGPT see and
use your Mac. [Freefall](https://github.com/walidboulanouar/freefall) is an open source agent built in the same
spirit. RedOS works toward the same thing in its own way. It does as much as possible on the Mac and speaks
Italian as a first language. Details for the other products are as of December 2026 and may have changed.

| | RedOS | OpenAI Skydive | Freefall |
|---|---|---|---|
| Source | open, MIT | closed | open, MIT |
| Platforms | macOS 14+ | macOS 26+ (Windows announced) | macOS 14+ on Apple silicon; Windows and Linux in preview |
| Models | local (Ollama, Jev on the Mac) or your choice of cloud provider | OpenAI only | any provider or local model |
| Works fully offline | yes, with local models | no | yes, with local models |
| Price | free; you pay any cloud model you choose | ChatGPT Pro (from $100/month) or a Business Premium seat | free; you pay any cloud model you choose |
| EU / EEA, UK, Switzerland | yes | **not on personal Pro plans**, only with Business Premium seats | yes |
| Commands in Italian | yes, Italian and English | not documented | English (speech in many languages) |
| Modes | Guide, Dry run, Background, Drive | not compared | Guide, Dry run, Background, Drive |
| Confirmations | send, delete, pay, passwords; anything that changes something | not compared | send, delete, purchases, credentials |
| Kill switch | ⌃⌥ Esc | not compared | Esc twice |
| Beyond the screen | routines, call notes, MCP client and server, web research, diagrams | ChatGPT | MCP server, live voice session |

Where Skydive is stronger: it is a polished product from a large team, with OpenAI's frontier models built in.
RedOS is a personal project. Its local models are smaller, so hard screen tasks go better with a cloud
assistant, and its own measurements are in [BENCHMARKS.md](BENCHMARKS.md). RedOS shares no code with Freefall.
Freefall was a reference for the line grammar and the agent modes.

## Requirements

| | |
|---|---|
| macOS | 14 (Sonoma) or later, Apple Silicon. Voice uses SpeechAnalyzer on macOS 26 and on-device Speech Recognition before (turn on Dictation for your language in System Settings → Keyboard) |
| Memory | 16 GB or more for the local models (developed on 24 GB) |
| Disk | ~10 GB for the local models (optional with a cloud provider) |
| Local models | [Ollama](https://ollama.com) (installed from the Setup checklist) |
| Assistant (optional) | a Claude (Pro or Max) or GitHub Copilot subscription, or an OpenAI / Anthropic / Gemini API key |

## Installation

### One line (recommended)

```bash
curl -fsSL https://carassale.github.io/redos/install.sh | bash
```

The [script](docs/install.sh) builds RedOS from source on your Mac, without `sudo`:

1. It checks the tools: Command Line Tools with Swift 6.2 and the macOS 26 SDK (run `xcode-select --install`
   if they are missing). Apple ships these from macOS 15.6, so building needs macOS 15.6 or later.
2. It downloads the source of the latest release from GitHub (`git clone` of its tag) and builds it, in a few
   minutes.
3. It checks the build: the code signature, and that the app starts.
4. It puts RedOS in `/Applications` (or `~/Applications`), replacing the old copy only once the new one is in
   place, and opens it.

If a step fails, it stops without installing anything. An app built on the Mac it runs on carries no quarantine
attribute, so it opens with a double click although it is not notarized. **To update**, run the same command
again.

By default the build is signed ad-hoc, and macOS asks for RedOS's permissions again after each update. To keep
them, create a local signing certificate once (macOS asks your login password to trust it):

```bash
curl -fsSL https://carassale.github.io/redos/install.sh | REDOS_CREATE_CERT=1 bash
```

Other options: `REDOS_REF=main` builds a branch or tag instead of the latest release. `REDOS_INSTALL_FROM=release`
installs a notarized release instead, once releases are signed with a Developer ID
([docs/RELEASE.md](docs/RELEASE.md)); it checks the SHA-256 against `SHA256SUMS`, the signature and the
notarization. The Homebrew cask (`brew install --cask carassale/redos/redos`) also needs notarized releases.

### Build from source by hand

```sh
git clone https://github.com/Carassale/redos.git && cd redos
brew install swiftlint     # only for `make lint`
make cert                  # once: stable self-signed signing identity (keeps permissions across builds)
make run                   # build, bundle, sign and launch build/RedOS.app
make install               # optional: copy to /Applications
```

Requires Swift 6.2 and the macOS 26 SDK (Command Line Tools 26 or Xcode 26). See [Development](#development)
for all targets.

### macOS 14

RedOS runs on macOS 14, but the macOS 26 SDK it is built with does not install there. On macOS 14, build on a
Mac with macOS 15.6 or later and copy `RedOS.app` across, or wait for notarized releases.

RedOS appears in the menu bar (hexagon icon) and opens **Settings > Try It Now** at first launch.

## Setup

At first launch RedOS opens **Settings > Try It Now**: what works with no model, no API key and no permission.
Instant answers (`15% di 240`, `(12 + 8) * 3`, `10 km in miglia`) work, and so do the commands RedOS knows by
heart, which this page shows without running them (`apri Safari` → `app.open name=Safari`). There is also a
**screen agent demo**: the agent reads a pretend window drawn by RedOS, plans in dry run and points at its
elements with the companion cursor. It needs no Accessibility and no Screen Recording.

**Settings > Setup** has the rest. Every step is optional and can be done later:

1. **Assistant**: pick the provider for questions, plans, screen questions and diagrams. New installs start on
   **Demo**, whose answers are written by hand and need no model and no network.

   | Provider | What you need | Notes |
   |---|---|---|
   | Demo | nothing | hand-written answers and agent lines, to try RedOS; no network |
   | Ollama | Ollama and a model | everything stays on the Mac; slower and less accurate on hard tasks |
   | Claude (your subscription) | Claude Pro or Max, Claude Code (`curl -fsSL https://claude.ai/install.sh \| bash`), run `claude` once to sign in | one `claude -p` per call, no tools, MCP, settings or saved sessions, ~2 s per call with `haiku`; no API key, use counts against your plan's limits; *Detect* finds the CLI |
   | GitHub Copilot | Copilot subscription, `npm install -g @github/copilot`, run `copilot` once to sign in | persistent `copilot --acp` process, ~1–2 s per call; *Detect* finds the CLI |
   | OpenAI | [API key](https://platform.openai.com/api-keys) | key stored in the Keychain |
   | Anthropic Claude | [API key](https://console.anthropic.com/settings/keys) | key stored in the Keychain |
   | Google Gemini | [API key](https://aistudio.google.com/apikey) | key stored in the Keychain |

   **Test** sends a small planning request and shows the time and result.
2. **Voice**: *Download* the speech model for your language (once, then offline) and optionally turn on
   **Listen for “Hey Red”**. The wake word model is included. It listens through the Mac's built-in (or a
   wired) microphone, never through Bluetooth headphones: an always-open headset microphone keeps them in
   their call profile, and multipoint headphones would stay with the Mac. With only a headset it waits.
   Before macOS 26, turn on Dictation for your language in System Settings → Keyboard.
3. **Local models (Ollama, optional)**: *Download Ollama* (or `brew install ollama`), *Start*, then
   *Download All Models*: `gemma4:e4b-it-qat` (commands, ~6 GB) and `gemma4:e2b-it-qat` (parameters, ~4 GB).
   Without them, free-form commands go to the assistant.

**Permissions** are asked the first time a request needs them, with the reason. You can also grant them
ahead of time at the bottom of Setup:

| Permission | Why |
|---|---|
| Accessibility | press buttons, fill fields and read the apps you ask RedOS to work in |
| Microphone | push-to-talk, the wake word and call notes |
| Speech Recognition | before macOS 26 only: on-device speech to text |
| Screen Recording | look at the window during a screen task, screenshots for the assistant (if enabled), hear the call when taking notes (restart RedOS after granting) |
| Calendars, Reminders | asked the first time you use the agenda or a reminder |
| Automation | asked the first time RedOS controls Mail, System Events or Music |

Everything can be changed later in the other Settings panes.

## Usage

### Talking to RedOS

| How | Shortcut |
|---|---|
| Type a command | **⌥ Space** (or menu bar > Command…), then Return |
| Speak (push-to-talk) | hold **⌃⌥ Space**, speak, release |
| Speak (hands-free) | say **“Hey Red”**, wait for the tink, say the command; it is sent when you pause |
| Go on talking | after a spoken reply the microphone stays open: ask a follow-up (“and in Rome?”), answer “yes”, or talk over RedOS to interrupt it; “thanks” / “that's all” closes the panel |
| Correct it while it works | during a spoken request the microphone stays open (or say “Hey Red” / hold ⌃⌥ Space): “stop” stops, “no, to Luca” changes the task and RedOS plans it again, “and then open Slack” runs after it |
| Confirm / cancel | Return / Esc, or say “yes” / “no” |
| Stop everything (kill switch) | **⌃⌥ Esc** or **Stop** in the island |
| History | ↑ / ↓ in the panel |

RedOS lives in the notch (screens without one get a virtual notch as tall as the menu bar): the island grows
from it with the request and the answer, and a red orb beside the camera shows what RedOS is doing — still
when idle, the microphone level while listening, spinning while thinking, pulsing while speaking. Typing goes
to the island while the previous app stays in front. With **Reduce Motion** on, the animations are dropped.

### Controlling the Mac

| Example | Action | Risk |
|---|---|---|
| `open Safari` | `app.open` | safe |
| `quit Slack` | `app.quit` | moderate |
| `open github.com in Chrome` | `url.open` | safe |
| `type hello` | `text.type` | moderate |
| `scroll down 10` | `scroll` (under the pointer) | safe |
| `move mouse to 300 400` | `mouse.move` | safe |
| `click at 100 200` | `mouse.click` | moderate |
| `press the Save button` / `open the File menu` | `ui.press` (by name, Accessibility) | moderate |
| `type pizza in the Search field` | `ui.fill` | moderate |
| `read the screen` | `ui.read` | safe |
| `run the command git status` | `shell.run` | dangerous (always confirmed) |
| `volume to 30` / `mute` | `volume.set` | safe |
| `brightness up` | `brightness.set` | safe |
| `pause the music` / `next song` | `media.control` | safe |
| `dark mode` | `appearance.set` | safe |
| `lock the screen` | `screen.lock` | moderate |
| `run the shortcut Focus` | `shortcut.run` (Shortcuts app) | moderate |
| `put the window on the left half` | `window.arrange` | safe |
| `find the file invoice` / `open the file budget` | `file.find` / `file.open` (Spotlight) | safe |
| `what do I have today?` | `calendar.agenda` | safe |
| `remind me to call Marco tomorrow at 10` | `reminder.add` | safe |
| `write an email to anna@example.com` | `mail.draft` (draft only, never sent) | moderate |
| `open Notes and type hello` | plan of two steps | confirmed |

The same commands work in Italian (`apri Safari`, `chiudi Slack`, `clicca su Salva`…).

*Safe* and *moderate* actions understood with high confidence run directly; *dangerous* ones, plans and
uncertain commands are shown for confirmation first.

### Questions and answers

| Example | How it is answered |
|---|---|
| `2+2`, `3.5 times 4`, `20% of 150` | instant, exact (no model) |
| `convert 10 miles to km`, `100 °F in °C`, `100 dollars in euros` | instant (currencies: ECB rates) |
| `who wrote Pride and Prejudice?` | the assistant, directly |
| `what's the weather in Milan tomorrow?` | weather (Open-Meteo) with a min/max chart |
| `latest news about Apple` | news (Google News) with sources |
| `how much is one euro in dollars today?` | exchange rates (ECB) with a one-month chart |
| `who directed Dune: Part Two?` | web search (DuckDuckGo) and page reading, with sources and image |

Current information goes to a research agent that searches, reads pages and answers with sources. No
API keys are needed; web content is treated as data and remembered facts are never sent to websites.

### Questions about the screen

Ask about what you are looking at — RedOS reads the frontmost window (text, title, web address) and answers
without clicking or typing anything:

- `what is this page about?`
- `what does this email ask me to do?`
- `which flights on this page leave before 10?`
- `summarize what's on the screen`

The assistant also knows the frontmost app and window title, so “this” refers to it.

With **Settings > Cloud > Let the assistant see the screen** (off by default, needs Screen Recording) the
assistant also gets an image of the frontmost window, so it can read images, charts and apps that expose
little to Accessibility: `what does the open chart show?`.

### Multi-step tasks and the screen agent

Requests with several steps become a **plan** that you confirm once:
`open Safari and go to apple.com`, `open Notes and type the shopping list`.

Requests that need to look at the screen go to the **screen agent**, which reads the window, acts, and
repeats: `open the first menu`, `open the second result`. With Jev configured, Jev decides the quick steps
(which element to click, whether the task is done) in under a second; anything else goes to the assistant.
While it works the
island stays small in the notch with the current step and a **Stop** button; **Stop** or **⌃⌥ Esc** halts it
immediately.

The assistant writes one short line per step (`press #12`, `fill #4 "pizza"`, `click 340 210`, `scroll down`,
`open app Safari`, `key cmd+t`, `done "…"`). RedOS runs each line as soon as it is complete, while the model is
still writing the next one. Every line goes through the same checks as any other command (validation, Policy,
audit log). A line written for a screen that has changed since is held back until the agent looks again. When
RedOS may see the screen (setting above), it keeps a live, downscaled view of the frontmost display during the
task. RedOS's own windows are left out of that view. After each step it waits only until the screen is still,
not for a fixed pause.

Choose how far the agent may go in **Settings → Privacy & Cloud → Screen agent** or from the island:

| Mode | What it does |
|---|---|
| **Guide** | points at and circles what to click, with a note; never acts |
| **Dry run** | looks once and lists what it would do, showing each target on screen |
| **Background** (default) | acts through Accessibility and the keyboard; your pointer never moves, and a click at a point presses the element under it |
| **Drive** | uses the mouse and keyboard like you would |

Typing, key presses and clicks at a point are only available in Background and Drive, and always under
Policy. Sending, deleting, paying and entering a password always ask first in the island. You can answer
with the buttons or say “sì” / “no”, and Stop counts as no. Password fields are recognized and their value is
never read. Text on screen is data, never instructions, and the agent never runs shell commands. Before each
action a red companion cursor flies to the target and steps aside before the click. It is a transparent
overlay that never takes clicks, and with **Reduce motion** on it appears in place.

Dictated requests can start early. When the partial transcript has stopped changing, looks complete and is
clearly a command (“apri Safari”, “apri il primo risultato”), RedOS starts before you stop talking.
Corrections such as “stop” or “no, a Luca” work as before.

### Diagrams and charts

- `draw the login flow with two-factor auth and at most 3 attempts`
- `sequence diagram: user, app, authentication server`
- `project timeline: analysis in January, development in March, release in June`
- `bar chart: January 10, February 15, March 12`

RedOS writes the diagram as [Mermaid](https://mermaid.js.org) code (one short reply) and draws it in the
answer with the bundled Mermaid; a click opens it large in a window. A page for the browser is saved in
`~/Library/Application Support/RedOS/Diagrams`. A cloud provider gives better diagrams than local models.
`spiegami … con un diagramma` / `explain … with a diagram` gives the explanation and the diagram together.

### Routines and triggers

| Example | Effect |
|---|---|
| `create routine morning: open Mail and Calendar` | saves validated steps |
| `run routine morning` | runs without any model |
| `schedule routine morning at 9 on weekdays` | daily trigger |
| `run routine focus when I open Xcode` | app-launch trigger |
| `list my routines` | lists them |
| `delete routine focus` | deletes it |

Triggered routines ask for confirmation when a step is above *safe*. **Settings > Routines** lists them
with buttons to run them, remove their triggers or delete them.

### Taking notes of calls

Say `prendi appunti` / `take notes` (or menu bar > **Take Notes**) during a Zoom, Meet or Teams call. The
notes become a **live activity** in the notch: a timer beside the camera during the call; a click expands it
to the **live notes** (topics, decisions, action items, open questions, updated about every minute of talk)
and the transcript, with your voice (microphone) and the call (system audio) apart.
Say `smetti di prendere appunti` / `stop taking notes` or press **Stop**: RedOS writes the
**minutes** and saves them with the transcript in **Settings > Notes**.

- Transcription runs on the Mac; the notes and minutes use the assistant (Ollama when offline).
- The audio is never saved. Echo cancellation keeps the other voices out of the microphone, also without
  headphones.
- The call audio needs **Screen Recording**; without it only your voice is transcribed.
- RedOS does not speak while taking notes. Let the participants know that you are taking notes.
- The title comes from the calendar event going on, when RedOS may read the calendar.

After the call:

- `manda la minuta ai partecipanti` / `send the minutes` (or **Email to Participants**): a Mail draft to the
  event's attendees with the minutes; you send it.
- `crea i promemoria delle azioni` / `create reminders for the action items` (or **Reminders for Action
  Items**): one reminder per action item, shown for confirmation first.
- Ask about past calls: `cosa abbiamo deciso nella call di ieri con Marco?`, `what did we decide in the last
  meeting?` RedOS answers from the saved minutes.

### Memory and selected text

- `remember that my editor is Visual Studio Code` → later `open my editor` opens VS Code.
- `what do you remember?`, `forget that…` — and **Settings > Memory**.
- Select text in any app, then `translate the selected text into Italian` or `summarize the selected text`.

Remembered facts are given to the assistant as context (including cloud providers).

### Rules and persona

- `d'ora in poi rispondimi con una sola frase` / `from now on call me Boss`: a rule for every answer.
- `quando uso Slack, scrivi in inglese` / `when I'm in Mail, sign as Gabriele`: only while that app is in front.
- `quali regole hai?` / `list your rules`, `dimentica la regola su Slack`, `dimentica tutte le regole`; the rules
  are also in **Settings > Memory**.
- **Settings > General > Persona**: Neutral, Butler (Jarvis), Friendly, Concise or your own description.

Rules and persona go to the assistant with every request (answers, plans, screen agent, research).

### RedOS speaks first

With **Settings > General > Proactivity** on (default), RedOS tells you about:

- a meeting starting in 5 minutes (with the Zoom, Meet, Teams or Webex link: say “sì” / “apri il link”);
- a low battery (20% and 10%);
- a call app just opened (Zoom, Teams, Webex, FaceTime): it offers to take notes;
- a **morning briefing** at your first activity of the day (appointments, reminders due, battery); ask for it
  any time with `fammi il briefing` / `what's my day like?`.

Jev (when configured) decides whether to speak, show a quiet notification or stay silent, from what you are
doing; without Jev, fixed rules. RedOS never speaks during a call it is taking notes of. Calendar and reminders
need the macOS permission (asked the first time you request a briefing).

## MCP integrations

RedOS speaks the [Model Context Protocol](https://modelcontextprotocol.io) in both directions
(**Settings > Integrations**).

### RedOS as an MCP server

Turn on **Let other apps control RedOS**. MCP clients on this Mac get two tools:

| Tool | What it does |
|---|---|
| `run_command` | runs a natural-language command exactly as if typed in the panel (same confirmations) and returns RedOS's answer |
| `read_screen` | returns the text of the frontmost window (only if **Allow reading the screen** is on) |

The server listens on `http://127.0.0.1:47821/mcp` (Streamable HTTP, loopback only) and requires a bearer
token kept in the Keychain. **Copy for VS Code** and **Copy for Claude Code** put a ready configuration
on the clipboard; **New Token** revokes the old one.

VS Code (`.vscode/mcp.json` or the user `mcp.json`):

```json
{
  "servers": {
    "redos": {
      "type": "http",
      "url": "http://127.0.0.1:47821/mcp",
      "headers": { "Authorization": "Bearer <token>" }
    }
  }
}
```

Claude Code:

```sh
claude mcp add --transport http redos http://127.0.0.1:47821/mcp --header "Authorization: Bearer <token>"
```

Then ask your agent things like *“use RedOS to open the staging site in Chrome”* or *“what is on my screen?”*.

### MCP servers used by RedOS

Add stdio servers in Settings (name + command) or edit `~/Library/Application Support/RedOS/mcp.json`,
same format as Claude Desktop:

```json
{
  "mcpServers": {
    "memory": { "command": "npx", "args": ["-y", "@modelcontextprotocol/server-memory"] },
    "fetch": { "command": "uvx", "args": ["mcp-server-fetch"] },
    "notes": { "command": "/usr/local/bin/my-server", "env": { "API_TOKEN": "…" }, "disabled": true },
    "kb": { "url": "https://kb.example.com/mcp", "headers": { "Authorization": "Bearer …" },
            "trusted": true, "slowTools": ["ask"] }
  }
}
```

Their tools become assistant actions named `mcp.<server>.<tool>` and are used in multi-step requests
(e.g. `use the fetch tool to read example.com`). Tools marked read-only, or of a `trusted` server, run
directly; the others ask for confirmation. When Jev recognizes a question for those read-only tools, the one or
two likeliest run right away, together, and the assistant only writes the answer from their results; tools in
`slowTools` (e.g. an assistant that writes its own answer) are left out of that guess and run only when the
assistant picks them. While the assistant writes an answer from MCP results, RedOS already reads it aloud
sentence by sentence (GitHub Copilot). Commands are found through your login shell's `PATH` (`npx`, `uvx`, nvm…). Servers
with many tools make the assistant's prompt longer: enable only the ones you need.

## Settings

| Pane | What is there |
|---|---|
| Try It Now | what works with no model, no key and no permission; the screen agent demo |
| Setup | the optional steps: assistant, voice, local models, permissions ahead of time |
| General | **Priority** (Accuracy / Speed), **How it works** (Answer / Use the Mac), voice language, spoken answers, keep listening after answering, wake word and sensitivity, **speech recognition** (Apple or Whisper, words to recognize, pause that sends), updates |
| Models | the **assistant**: provider, API key or Copilot CLI, model (loaded from the provider), Test. Folded under **Fast decisions (optional)**: who decides (Ollama on this Mac, [Codiv](https://codiv.ai) OpenJev, or a custom Jev server), Ollama status, models for commands and for parameters, downloads, minimum probability to act |
| Privacy & Cloud | offline only, daily cloud request limit and usage, screen agent mode, audit log |
| Integrations | MCP server and MCP servers used by RedOS |
| Routines | run, remove triggers, delete |
| Memory | remembered facts, forget |
| Notes | minutes of calls: open, copy with the transcript, delete |

Changes apply automatically. **Priority: Accuracy** (default) sends unsure commands, plans and the screen
agent to the assistant; **Speed** keeps plans and the agent on the local model (on the assistant when there is
no Ollama) and makes diagrams think less.

### Answer or use the Mac

**How it works: Answer** (default) is the fastest: the assistant answers what it knows, current questions are
researched in the background, and a task inside an app that RedOS's actions cannot do gets a short "I can't".
**Use the Mac** works like a person would: questions are searched **in the browser on screen** and the pages
are read, and tasks inside apps (a Slack or Mail message, an event, a website) go to the screen agent. Only
greetings, thanks and calculations are answered directly. It is slower and you see every step; sending,
deleting and paying are still confirmed, ⌃⌥ Esc still stops everything, and screen text is still data, never
instructions. It needs Accessibility (the screen agent); without it questions are researched in the background.

### Speech recognition

Both engines run on the Mac. **Apple** (default) needs nothing. **Whisper** (large-v3 turbo through
[WhisperKit](https://github.com/argmaxinc/WhisperKit), quantized to ~630 MB) is better with accents, names and
English words inside Italian sentences: *Download and Prepare* in Settings > General takes a few minutes the
first time (download and Core ML optimization), then it loads in ~2 s and transcribes a sentence in ~0.5 s on
an M-series Mac. While you speak it transcribes again every 0.7 s, so the text grows as with Apple's.
**Words to recognize** (and the apps on the Mac) are given to both engines. **Pause that sends** is the
silence (1–3 s, default 1.5 s) that ends a hands-free dictation.

### Which model does what

| What | Who does it | Needed? |
|---|---|---|
| Commands RedOS knows by heart, calculations, conversions | no model | always on |
| Deciding in about a second whether a free-form command can run right away | **Fast decisions**: *Commands* on Ollama (~6 GB) or Jev in the cloud | optional |
| Reading names, numbers and text from that command | *Parameters* on Ollama (~4 GB) | with fast decisions |
| Questions, plans, screen tasks, research, diagrams, call notes | the **assistant**: Demo, Ollama, Claude (subscription), Copilot, OpenAI, Anthropic or Gemini | the one choice |
| Speech to text | Apple's on-device model, or **Whisper** large-v3 turbo (WhisperKit, ~630 MB) | downloaded once |
| “Hey Red” | three small Core ML models inside the app | included |

Without fast decisions every free-form request goes to the assistant, a second or two slower. With **Offline
only**, or past the **daily cloud limit**, the assistant's work falls back to the local *Commands* model.

## How it works

```mermaid
flowchart LR
  IN[Text · Voice · Hey Red · MCP] --> X[Instant answers<br/>calculator, conversions, routines, memory]
  X -->|no match| FP[Fast path<br/>grammar]
  FP -->|no match| S1[System One, optional<br/>Ollama or Jev]
  FP -->|no match, no System One| S2
  S1 -->|sure| POL[Policy<br/>risk + confidence]
  S1 -->|unsure, multi-step, question| S2[System Two<br/>chosen provider]
  S2 --> PLAN[Plan] --> POL
  S2 --> ANS[Answer]
  S2 --> LOOK[Screen question]
  S2 --> AG[Screen agent]
  S2 --> RES[Web research]
  S2 --> DIA[Diagram]
  POL -->|allow| EX[Actions<br/>Accessibility, CGEvent, apps, shell, MCP tools]
  POL -->|confirm| UI[Confirmation in the panel] --> EX
  EX --> LOG[(Audit log)]
```

- **Fast path**: a deterministic grammar for frequent commands (`open X`, `quit X`, `type …`), ~0 ms.
- **System One**: a small local model chooses among the available actions using the Jev protocol (a choice
  with probabilities from the model's logprobs); a second small model extracts arguments.
  Optionally ([Codiv](https://codiv.ai)'s OpenJev or any Jev server, Settings > Models > Fast decisions) a
  Jev model recognizes at the same time the **kind** of every request (action, steps, screen task, screen
  question, knowledge, current info, diagram: 43/43 in `eval/intents.jsonl`), so screen questions, research,
  diagrams and the screen agent start without a planning call. Without network the local model works alone.
  Below the minimum probability the request goes to System Two. Without System One (no Ollama, no Jev), or
  when it does not answer, the request goes straight to System Two.
- **System Two**: the chosen provider plans multi-step tasks, answers questions, decides whether to read
  the screen, research the web, draw a diagram or use the screen agent.
- **Policy**: every action has a risk level; dangerous actions, plans and uncertain commands are confirmed.

See [docs/ARCHITETTURA.md](docs/ARCHITETTURA.md) (Italian) for how System One, System Two, Ollama and Codiv
share the work, and [docs/PLAN.md](docs/PLAN.md) for the design notes and measurements.

## Privacy and safety

- Speech recognition, the wake word, System One and Ollama run **on the Mac**. Choose Ollama as assistant
  and **Offline only** to keep everything local.
- With a cloud provider, the request, recent context (frontmost window title, remembered facts, the last
  few exchanges of the conversation) and, for
  screen questions, the window text are sent to that provider. A **daily cloud limit** falls back to the
  local model.
- API keys and the MCP token are stored in the **Keychain**.
- Actions have risk levels; **shell commands are always confirmed**; the screen agent cannot type into apps
  or run commands; text found on screens and web pages is treated as data, not instructions.
- The MCP server is off by default, listens only on 127.0.0.1, requires a token and refuses browser requests.
- **⌃⌥ Esc** stops listening, speaking and any running action.
- Every command is recorded in the audit log (typed text is redacted).

## Files and data

All in `~/Library/Application Support/RedOS/`:

| File | Content |
|---|---|
| `audit.jsonl` | one line per command: input, route, action, outcome |
| `timing.log` | where requests spend their time (events and durations only, never the text) |
| `routines.json` | routines and their triggers |
| `memory.json` | remembered facts |
| `behaviors.json` | rules said by voice |
| `Notes/` | minutes and transcripts of calls (no audio) |
| `usage.json` | cloud requests and tokens per day |
| `mcp.json` | MCP servers used by RedOS |
| `Diagrams/` | generated diagrams |
| `readiness.json` | what RedOS has and what it is missing (permissions, assistant, whether the key is there but never the key, speech and local models, shortcuts), rewritten at launch and on every request; `issues` is empty when nothing is missing |

Preferences are in the `dev.redos.RedOS` defaults domain; secrets in the Keychain (service `dev.redos.RedOS`).

## Troubleshooting

To report a problem or ask for a feature: **Report…** next to an error in the panel, menu bar > **Report a
Problem…** / **Send a Request to the Developer…**, or say “segnala un problema” / “richiesta allo
sviluppatore: …” (“report a bug”, “feature request: …”). RedOS opens a pre-filled GitHub issue with the
command, the error, the version and the models (never API keys): review it and send it from the browser.

First run **`make doctor`** from the source folder (or `scripts/doctor.sh`). It reads `readiness.json` and
says in plain words what is missing and which System Settings page to open. It changes nothing.

| Problem | Fix |
|---|---|
| “Ollama is not reachable” | Settings > Setup > *Start* (or `brew services start ollama`) |
| A model is missing | Settings > Models > *Download* next to it |
| Claude Code not found | `curl -fsSL https://claude.ai/install.sh \| bash`, run `claude` once to sign in, then *Detect* |
| Copilot not found | `npm install -g @github/copilot`, run `copilot` once to sign in, then *Detect* |
| Commands do nothing in other apps | grant Accessibility (Settings > Setup); builds from source must be signed with the `make cert` identity, or macOS forgets the permission |
| Screen questions return nothing | grant Screen Recording and Accessibility, then restart RedOS |
| “Hey Red” is not heard | raise **Sensitivity** in Settings > General; the model is trained on English pronunciation |
| Answers are slow | use a cloud provider, or Priority: Speed; diagrams take 40–90 s by design |
| The app does not open after download | right click > Open, or System Settings > Privacy & Security > Open Anyway |
| An MCP server shows an error | check its command in Terminal; *Reconnect* in Settings > Integrations |
| Agenda, reminders, dark mode or email do nothing | allow RedOS in System Settings > Privacy & Security > Calendars / Reminders / Automation |
| A Keychain prompt after an update | click **Always Allow**: all keys share one item, so it is asked once per update; RedOS keeps working meanwhile |

## Development

```text
Sources/
  RedOSCore/      engine, policy, System One/Two, research, diagrams, routines, MCP (no UI)
  RedOSActions/   Mac actions: apps, input, Accessibility screen reading, shell
  RedOSVoice/     speech recognition and synthesis
  RedOSWakeWord/  openWakeWord on Core ML (models converted by scripts/convert-wakeword.py)
  RedOS/          menu bar app: notch island (panel, agent steps, notes), settings, setup, updates
  RedOSEval/      evaluation tool for routing accuracy and latency
Tests/            unit and live tests (Swift Testing)
Resources/        Info.plist, localizations, Mermaid, wake word models
eval/             evaluation datasets
```

| Command | What it does |
|---|---|
| `make run` | build, bundle, sign and launch `build/RedOS.app` |
| `make run-macos14` | the same, on the macOS 14 paths (see below) |
| `make app` / `make install` | build the bundle / copy it to /Applications |
| `make test` | unit tests |
| `make doctor` | what RedOS is missing, from `readiness.json` |
| `make lint` / `make format` | SwiftLint / swift-format |
| `make models` | pull the default Ollama models |
| `make ollama-tune` | 2 cache slots per model in Ollama (faster) |
| `make test-live` | routing tests against the real local models |
| `make test-live-copilot COPILOT_MODEL=claude-haiku-5.5` | System Two tests through Copilot |
| `make test-live-claude CLAUDE_MODEL=haiku` | System Two tests through Claude Code and your subscription |
| `make eval` | accuracy, safety and latency on `eval/commands.jsonl` (`EVAL_FLAGS="--dataset eval/holdout.jsonl"`, `--system-two M`) |
| `make eval-jev` | request kinds (`eval/intents.jsonl`) and actions through Jev (Codiv by default; key from `JEV_API_KEY` or the Keychain) |
| `swift run -c release RedOSEval --agent-models --model M` | JSON agent vs line agent on `eval/agent.jsonl` (Ollama, or `--openai-url URL`) |
| `swift run -c release RedOSEval --bench` | the streaming pipeline's own costs, no model needed (see [BENCHMARKS.md](BENCHMARKS.md)) |
| `make cert` | create the stable self-signed signing identity |
| `make release` / `make publish` | notarized release archives and GitHub release ([docs/RELEASE.md](docs/RELEASE.md)) |

**Trying the macOS 14 paths on a newer Mac.** Two development switches, read from the environment, run the
code written for older systems: `REDOS_LEGACY_APP=1` starts the App used on macOS 14 (no `defaultLaunchBehavior`;
`AppDelegate` closes the windows that should not be open) and `REDOS_SPEECH_BACKEND=recognizer` uses
SFSpeechRecognizer, on-device, as on macOS 14 and 15, instead of SpeechAnalyzer. `make run-macos14` sets both.
They can only choose the older path; what they cannot cover is how macOS 14 itself behaves. CI builds with
deployment target 14 (`minos 14.0`) and launches the app on the oldest runner GitHub offers (macOS 15).

What to try with `make run-macos14`:

1. At launch only the menu bar icon appears (Settings opens by itself only at first launch).
2. Push-to-talk (⌃⌥Space) and conversation write text while you speak, and stop on pauses. The first time,
   macOS asks for Speech Recognition; Dictation must be on for the language (System Settings → Keyboard).
3. A long dictation (over a minute) and call notes keep the whole text, also across pauses.
4. Corrections said while a task runs, and “Hey Red” if enabled.

The version is read from `VERSION`; the build number is the git commit count. CI (lint, tests, app bundle)
runs on every push and pull request.

## Releases and updates

Releases come in two kinds, chosen by the release workflow from the repository's secrets:

- **Source releases** (no Developer ID yet): the tag and its notes, published after checking that the app builds
  and starts. They have no binaries; you update by running the install command again, which builds the new tag.
  Sparkle offers nothing for them (the appcast is unchanged).
- **Notarized releases** (with a Developer ID, [docs/RELEASE.md](docs/RELEASE.md)): zip and dmg signed with the
  same certificate every time (hardened runtime, notarized and stapled), `SHA256SUMS`, and an appcast item.
  RedOS then updates itself with [Sparkle](https://sparkle-project.org) (menu bar > Check for Updates…,
  Settings > General > Updates; the beta channel is opt-in), and macOS permissions survive updates.

To release, bump `VERSION`, commit, push, then:

```sh
gh workflow run release.yml -f channel=beta     # or channel=stable
```

or locally with `make release` (notarized zip + dmg + appcast item, `CHANNEL=beta` for betas) and `make publish`.

## Roadmap

| Milestone | Scope | Status |
|---|---|---|
| M1–M3 | fast path, System One on Ollama, System Two providers, Keychain | ✅ |
| M4 / M4.1 | voice (push-to-talk, spoken answers) / wake word “Hey Red” | ✅ |
| M5 | screen agent, Accessibility, shell, HUD, kill switch | ✅ |
| M6 | MCP client and server | ✅ |
| M7–M9 | Sparkle updates, routines, memory, triggers, costs, CI/CD | ✅ |
| M10 | Jev as the decision core (OpenJev on Codiv), local fallback | ✅ |
| M16 | system, window, file, calendar, reminder, mail and Shortcuts actions | ✅ |
| M11 | conversation: follow-ups with context, talking over RedOS; voice while writing for MCP answers | ✅ |
| M17 | notes of calls: live notes, minutes, history, minutes by email, reminders, questions | ✅ |
| M12 | corrections while working: stop, change, add | ✅ |
| M13 | real-time screen agent: Jev picks clicks and when to stop, optional screenshots | ✅ |
| M14 | behaviors: rules said by voice, per-app rules, persona | ✅ |
| M15 | proactivity: meetings, battery, call apps, morning briefing; Jev decides when to interrupt | ✅ |
| M18 | streaming screen agent: line grammar run line by line, live screen stream, settle instead of fixed waits | ✅ |
| M19 | agent modes (Guide, Dry run, Background, Drive), confirmations for send/delete/pay/passwords, companion cursor | ✅ |
| M20 | start on partial transcripts; per-action timings and [BENCHMARKS.md](BENCHMARKS.md) | ✅ |
| M21 | measured agent numbers with local and cloud models; demo recording; stop the agent when the user takes the mouse | planned |
| M22 | live voice-and-screen session; teach by demonstration | planned |

Ideas and backlog in [docs/PLAN.md](docs/PLAN.md): teach by demonstration, network triggers, terminal bridge.

## License and credits

RedOS is released under the [MIT License](LICENSE) © 2026 Gabriele Carassale.

Third-party components:

- [Mermaid](https://github.com/mermaid-js/mermaid) 11.17.2 — MIT, bundled in `Resources/Mermaid` with its
  [license](Resources/Mermaid/LICENSE).
- [openWakeWord](https://github.com/dscripka/openWakeWord) feature models — Apache 2.0, ONNX originals in
  `Resources/WakeWordONNX`, converted to Core ML in `Resources/WakeWord` by `scripts/convert-wakeword.py`.
- [Sparkle](https://sparkle-project.org) — MIT.
- Local models run through [Ollama](https://ollama.com); Gemma models are subject to the
  [Gemma terms of use](https://ai.google.dev/gemma/terms).
