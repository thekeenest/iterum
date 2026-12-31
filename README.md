<div align="center">

<img src="docs/assets/icon.png" width="128" alt="Iterum" />

# Iterum

**Your best prompts, one keystroke from every agent.**

The agent-native prompt library for Mac, for people who work in Claude Code, Codex, Pi and every other coding agent.<br/>
Write a prompt once. Run it again in any live session, with the right context filled in.

<p>
<img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-111?logo=apple&logoColor=white" />
<img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-111?logo=swift&logoColor=white" />
<img alt="Local only" src="https://img.shields.io/badge/data-local%20only-111" />
<img alt="MIT" src="https://img.shields.io/badge/license-MIT-111" />
</p>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/hero-light.png" />
  <img src="docs/assets/hero.png" alt="Iterum: a prompt with blanks on the page; on the right, three runs into live agents (one done with its summary, one sent, one queued) and the branch and diff read from the agent's folder" width="100%" />
</picture>

</div>

<br/>

*iterum*, Latin: **again**. Website: [useiterum.com](https://useiterum.com)

## Write it once

Prompts live in spaces and projects, on a page built for long text. Drag prompts between projects and projects between spaces; hold a dragged prompt near the top or bottom of the list and the list scrolls, faster the closer you get to the edge. A new prompt goes to the project you are working in, which the sidebar marks. A 4 MB spec opens instantly. Blanks are plain text you can read:

| You write | You get |
|---|---|
| `{{file}}` | a blank you fill in |
| `{{lang = Swift}}` | a blank with a default |
| `{{tone: terse \| warm}}` | a choice |
| `{{> Staff Engineer}}` | another prompt, included |
| `{{@date}}` `{{@clipboard}}` | filled at use time |
| `{{@branch}}` `{{@status}}` `{{@diff}}` `{{@folder}}` | read from the folder of the agent you send it to |

`{{@diff}}` sends a diffstat and, when the change is small, the diff itself. It never inlines `.env` files, keys or anything named like a secret.

Paste or drop images and files right where they belong in the text. Each one shows as a chip with its name, and a picture shows under its line. Iterum keeps its own copy. Copy and Run put the file's path in its place, which is what Claude Code, Codex and other agents open.

⌘F finds inside the prompt: every match is marked as you type, and ↩ steps through them. Match case, whole words and regular expressions are one click each. ⌥⌘F adds Replace, which can rename a blank everywhere at once; one undo takes it all back.

Code goes in fenced blocks (```` ``` ````). Each block shows as one panel with its language, syntax colours and a **Copy** button that copies just the code. ⌥⌘C wraps the selected lines in a block, and Return after an opening fence closes it for you.

## Run it anywhere

<img src="docs/assets/run-picker.png" alt="Run in…: live agent sessions across harnesses, two picked, Run in 2" width="100%" />

**Run** (⌘R) lists the agent sessions open on your Mac and types the prompt into the one you pick. It works with whatever you already use:

- **Harnesses:** Claude Code, Codex, Pi, OpenCode, Gemini CLI, Cursor Agent, Amp, Kimi, Qwen, Copilot, Goose, Droid, Aider, Crush, Kiro and more, including wrappers with their own config directory.
- **Where they run:** herdr, tmux, Terminal and iTerm2.

Pick several agents with ⇥ to send one prompt to all of them, each with its own branch and diff. An agent that is mid-turn gets the prompt when its turn ends instead of mid-thought. ⌥⌘↩ runs it again in the last agent. Or start a fresh thread in any harness, in any folder.

## Know when it's done

After a run, Iterum follows the agent's turn from the harness's own session records, not by scraping the screen. This works for Claude Code, Codex, Pi and the wrappers built on them:

- **done**, with the first line of the answer
- **needs you**, when the agent stops for a permission or a question
- **queued** and **sent**, for everything still on its way

When Iterum is in the background you get a notification. Click it, or a run, to jump to that agent's pane.

## From anywhere

<img src="docs/assets/quick-panel.png" alt="Quick Panel: search on the left, the prompt on the right, shortcuts along the bottom" width="72%" />

**⌥⌘P** opens the Quick Panel over any app. Type a few letters, fill the blanks, then:

- **↩** pastes into the frontmost app
- **⌥↩** runs it in the last agent
- **⌘R** picks where to run it

## Where your agents can reach it

- **MCP server.** Agents search, render and save prompts in your library. Pinned prompts show up as slash commands.
  ```bash
  claude mcp add iterum -- iterum mcp
  codex mcp add iterum -- iterum mcp
  ```
- **Slash commands.** Mark a prompt as an agent command (⇧⌘T) and it becomes `/name` in Claude Code and Codex. Blanks become arguments.
- **Harvest.** Iterum reads your local Claude Code and Codex history and finds the prompts you keep retyping, so you can save them with one click.

## Command line

```bash
iterum cast "Review this change" --to %3 --to codex --when-idle --wait
iterum cast "Hunt a bug" --var symptom="checkout 500s" -c
iterum agents
iterum reply %3
iterum search flaky
cat spec.md | iterum add "Payments spec" --project Work
```

`--to` takes an agent from `iterum agents`: its pane, harness, folder or thread title. `--when-idle` waits for each agent to finish its turn, and `--wait` prints each reply. Run `iterum help` for everything else.

## Install

Requires macOS 26, on Apple silicon or Intel.

**Download** [Iterum.dmg](https://github.com/thekeenest/iterum/releases/latest/download/Iterum.dmg), open it and drag Iterum to Applications. This build is not notarized yet, so macOS blocks the first launch: open **System Settings ▸ Privacy & Security** and click **Open Anyway**. The `iterum` command line tool is inside the app: Settings ▸ Agents ▸ Install to `~/.local/bin`.

**Or build it** with the Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/thekeenest/iterum && cd iterum
scripts/build-app.sh --install
```

This builds `Iterum.app` into `/Applications` and links the `iterum` command into `~/.local/bin`.

To press ⌘V or type into a terminal for you, Iterum asks for Accessibility and Automation access the first time it needs them.

## Keyboard

| | |
|---|---|
| ⌥⌘P | Quick Panel, from any app |
| ⌘↩ | Copy with blanks filled |
| ⌘R | Run in… |
| ⌥⌘↩ | Run again in the last agent |
| ⌘J | Fill blanks |
| ⌥⌘C | Code block |
| ⌘N / ⇧⌘N / ⌥⌘N | New prompt / project / space |
| ⌘K | Search |
| ⌘F / ⌥⌘F | Find / Find and replace in the prompt |
| ⌘G / ⇧⌘G | Next / previous match |
| ⇧⌘T | Make it an agent command |
| ⇧⌘H | Harvest |
| ⇧⌘L | Dark, light, system |

## Fast

With 50,000 prompts and one 4 MB prompt in the library, on an M4:

| | |
|---|---|
| Full-text search | 0.1 ms |
| Open a 4 MB prompt | 0.5 ms |
| Save a 4 MB prompt | 53 ms |
| List 5,000 prompts | 104 ms |

Swift 6, SwiftUI, AppKit, TextKit 2 and SQLite with FTS5. No dependencies. Check it on your machine with `swift run -c release iterum-bench`.

## Your data

Your library is one SQLite file and an attachments folder in `~/Library/Application Support/Iterum`. Iterum has no account, no telemetry and makes no network calls. Export everything to Markdown at any time, or set `ITERUM_HOME` to keep the library in a synced folder.

## License

MIT © [thekeenest](https://github.com/thekeenest)
