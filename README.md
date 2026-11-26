<div align="center">

<img src="docs/assets/icon.png" width="148" alt="Reprise icon" />

# Reprise

### Prompts you play again.

A native Mac prompt studio for people who live in Claude Code, Codex, Cursor and every other agent.<br/>
Templates, projects, a summon-anywhere panel, an MCP server, and an editor that doesn't choke on a 4 MB prompt.

<p>
<img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-000?logo=apple&logoColor=white" />
<img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" />
<img alt="5.0 MB" src="https://img.shields.io/badge/app-5.0%20MB-555" />
<img alt="Local-first" src="https://img.shields.io/badge/data-100%25%20local-555" />
<img alt="MIT" src="https://img.shields.io/badge/license-MIT-555" />
</p>

<img src="docs/assets/coral.png" alt="Reprise: spaces and projects on the left, the prompt list, the page with highlighted blanks, and the blanks with Copy Prompt on the right" width="100%" />

</div>

> **reprise** */rɪˈpriːz/*: in music, a theme that returns, often with variations.
> That's what a good prompt is. You write it once, and you play it again with different details, hundreds of times.

---

## Why

If you work with agents all day, you already have a prompt library. It's just in the worst possible places:

- **Apple Notes.** Paste a 60k-character spec and scrolling starts to stutter; at 130k it [becomes unusable](https://discussions.apple.com/thread/255765334).
- **Your shell history.** That 600-word "act as a staff engineer…" preamble, retyped or re-pasted for the 40th time.
- **Scattered `.md` files, Raycast snippets, browser extensions.** No variables, no projects, nothing your agents can reach.

Reprise is one fast, beautiful home for all of it, wired directly into the tools where prompts are used.

## What it does

### ⌥⌘P: summon, type, paste
A Spotlight-style panel over any app. Fuzzy full-text search, ↑↓, ↩. Templates turn into a tiny inline form (Tab between blanks), and the result is pasted straight into your terminal. It never steals focus from your agent.

<img src="docs/assets/quick-panel.png" alt="Quick Panel" width="70%" />

### Templates that read like plain text
| Syntax | Meaning |
|---|---|
| `{{file}}` | a blank you fill in |
| `{{lang = Swift}}` | a blank with a default |
| `{{tone: terse \| friendly \| formal}}` | a choice (first option is the default) |
| `{{@date}}` `{{@time}}` `{{@clipboard}}` `{{@uuid}}` | built-ins, resolved when used |
| `{{> Staff Engineer}}` | **include** another prompt by name, so you write a role preamble once and reuse it everywhere |
| `\{{literal}}` | escape |

Reprise remembers the values you used last time, shows a live preview with a token count, and never mistakes code like `style={{ color: 'red' }}` for a variable.

### One action: Copy
The page is the biggest thing on screen: you write there, with blanks highlighted in the text, and the token count and save state on the line under the title. Beside it, the inspector lists the prompt's **blanks**. Fill them in and press **Copy Prompt** (⌘↩) to put the prompt on the clipboard with the blanks filled and includes expanded. That's the only way to get a prompt out. Includes, files, agent commands and history stay folded below the blanks until you open them.

### Spaces → Projects → Prompts, all yours
Two levels you define: **spaces** for broad areas (Engineering, Research, a client) and **projects** inside them (Daily Agent Work, Deep Dives). You manage both in the sidebar. **+** next to Spaces adds a space, and hovering a space shows **+ New Project**. Double-click any name to rename it in place. Right-click to recolor, move a project to another space, or delete it. Deleting never deletes prompts: they move to another project first. The place line under each prompt's title (ENGINEERING / DAILY AGENT WORK ⌄) is a menu with every project, plus New Project and New Space. Every space, project and prompt has a **required name** and its own color. New ones get a random shade drawn from an effectively infinite **OKLCH** pool, so every hue has the same perceived brightness and they all look good together. In the editor, click the color key for another random shade or for "shades near this one". Drag prompts between projects.

### Agent-native, not agent-adjacent
- **MCP server:** `claude mcp add reprise -- reprise mcp`. Agents can `search_prompts`, render with `get_prompt`, and **`save_prompt`** ("save that as a Reprise template"). Pinned prompts appear as native `/mcp__reprise__…` commands with their variables as arguments.
- **Slash commands:** mark a prompt as an *Agent Command* (⇧⌘T) and it's published to `~/.claude/commands/<slug>.md` (`/slug`) and `~/.codex/prompts/<slug>.md` (`/prompts:slug`). Variables become `$1 $2…` with an `argument-hint`. Reprise only manages files it wrote and never touches yours.
- **CLI:** `reprise cast "Hunt a bug" --var symptom="login 500s" -c`, plus `ls`, `search`, `add` (from stdin), `export`, `sync`.
- **Harvest:** reads `~/.claude/history.jsonl` and `~/.codex/history.jsonl` locally, clusters near-duplicates, and ranks the prompts you keep retyping by how much retyping they cost you. One click turns them into templates.

### Images, files and links, the way agents want them
Paste a screenshot (⌘V) or drop files onto a prompt and they're copied into the library, so they never break when Downloads gets cleaned. When you use the prompt, absolute paths and URLs are appended, which is exactly what Claude Code and Codex read. Thumbnails, Quick Look, drag-out and copy-image all work.

### An editor built for long prompts
AppKit **TextKit 2** with viewport-based layout, so a 4 MB prompt scrolls like a 4 KB one. Markdown, XML-style prompt tags (`<task>`, `<context>`), code fences, links and template placeholders are highlighted **incrementally**: only the paragraphs you touch are re-styled. Smart quotes and autocorrect are off by default, because prompts are code. Autosave, version history (restore any of the last 50 versions), word and token counts, and find & replace.

### One layout, four builds to compare
Reprise has one structure: library on the left, the page in the middle, blanks on the right. Three things vary, and every build can change all of them in **Settings → Appearance**:

- **Finish.** *Solid* uses opaque warm surfaces with hairline dividers. *Glass* floats each region as a Liquid Glass pane over your blurred desktop, with gradient fills, lit edges and capsule controls.
- **Accent.** *Coral* or *Wine* (a burgundy).
- **Library.** *Two columns* means a sidebar of spaces and projects, then a list of prompts, as in Notes. *One column* is a single outline where projects unfold to show their prompts, which leaves more room for the page.

| | `Reprise.app` | `Reprise Wine.app` | `Reprise Glass.app` | `Reprise Glass Wine.app` |
|---|---|---|---|---|
| | <img src="docs/assets/icon.png" width="80" /> | <img src="docs/assets/icon-wine.png" width="80" /> | <img src="docs/assets/icon-glass.png" width="80" /> | <img src="docs/assets/icon-glasswine.png" width="80" /> |
| Finish | Solid | Solid | Glass | Glass |
| Accent | Coral | Wine | Coral | Wine |
| Library | Two columns | One column | Two columns | One column |

**Solid · Coral · two columns**
<img src="docs/assets/coral.png" alt="Solid, Coral" width="100%" />

**Solid · Wine · one column**
<img src="docs/assets/wine.png" alt="Solid, Wine, outline library" width="100%" />

**Glass · Coral**
<img src="docs/assets/glass.png" alt="Glass, Coral" width="100%" />

**Glass · Wine · one column**
<img src="docs/assets/glasswine.png" alt="Glass, Wine" width="100%" />

### Dark by default, light when you want it
Every build starts dark. **Settings → Appearance → Theme** switches between Dark, Light and Match System, and ⇧⌘L cycles through them.

| Solid · Coral · Light | Solid · Wine · Light | Glass · Wine · Light |
|---|---|---|
| <img src="docs/assets/coral-light.png" /> | <img src="docs/assets/wine-light.png" /> | <img src="docs/assets/glasswine-light.png" /> |

| Quick Panel, Solid | Quick Panel, Glass |
|---|---|
| <img src="docs/assets/quick-panel.png" /> | <img src="docs/assets/quick-panel-glass.png" /> |

<img src="docs/assets/settings.png" alt="Settings: theme, finish, accent, library layout" width="50%" />

## Fast, on purpose

`swift run -c release reprise-bench` on an M4, with **50,000 prompts plus one 4 MB prompt** in the library:

| Operation | Time |
|---|---|
| Exact full-text search | **0.1 ms** |
| Prefix search, 200 hits ranked (bm25) | 46 ms |
| Load a 4 MB prompt | 0.5 ms |
| Save a 4 MB prompt (FTS re-indexed) | 53 ms |
| Render a 4 MB template (56k placeholders) | 138 ms |
| List 5,000 rows | 104 ms |
| Bulk-insert 50,000 prompts | 2.6 s |

How: lists never load prompt bodies, only a 280-char snippet. SQLite runs with WAL, mmap, cached prepared statements and an **FTS5** index kept in sync by triggers. The editor is TextKit 2. Saves are debounced and run off the main thread. Thumbnails are downsampled with ImageIO. The whole app is **5.0 MB** (a 1.3 MB download) with zero dependencies.

### Why not Rust? Why not Electron?
Notes doesn't lag because Swift is slow. It lags because of *how it lays out and stores text*. The fix is architectural: viewport-based text layout, an indexed store, and never touching full bodies in lists. Rust would add an FFI boundary and buy nothing over SQLite's C core. Electron would cost 150 MB of RAM. And real macOS 26 glass, menus and text input only exist natively. Reprise is Swift 6, SwiftUI, AppKit and SQLite, nothing else.

## Install

**Download:** grab a zip from [Releases](https://github.com/thekeenest/reprise/releases): `Reprise.zip`, `Reprise-Wine.zip`, `Reprise-Glass.zip` or `Reprise-Glass-Wine.zip`. Unzip and move it to Applications. Each build is its own app with its own settings, and they all share one library. If you run two at once, give one a different Quick Panel shortcut in Settings. The builds are ad-hoc signed, not notarized yet, so on first launch run:
```bash
xattr -dr com.apple.quarantine /Applications/Reprise*.app
```

**From source** (macOS 26, Xcode 26 or Command Line Tools):
```bash
git clone https://github.com/thekeenest/reprise && cd reprise
scripts/build-app.sh --install     # builds, installs to /Applications, links the CLI to ~/.local/bin/reprise
scripts/build-app.sh --all                   # builds all four variants into dist/ to compare them
scripts/build-app.sh --variant "Glass Wine"  # just one: Coral, Wine, Glass or "Glass Wine"
```

**Wire up your agents:**
```bash
claude mcp add reprise -- reprise mcp
codex mcp add reprise -- reprise mcp
```

## Keyboard

| | |
|---|---|
| ⌥⌘P | Quick Panel from anywhere (configurable) |
| ⌘N / ⇧⌘N / ⌥⌘N | New prompt / project / space |
| ⌘↩ | Copy the prompt with its blanks filled |
| ⌘K | Search |
| ⌃⌘S | Show or hide the sidebar |
| ⌥⌘0 | Show or hide the inspector |
| ⇧⌘C | Copy the template source, blanks unfilled |
| ⇧⌘P | Pin |
| ⇧⌘T | Toggle agent command |
| ⇧⌘K | Shuffle color |
| ⇧⌘H | Harvest from agent history |
| ⇧⌘L | Next theme (dark, light, system) |
| ⌘F | Find & replace in prompt |

## Your data

Everything lives in `~/Library/Application Support/Reprise/` as one SQLite file plus an `Attachments` folder. Nothing is sent anywhere: no account, no telemetry, no network calls. Export the whole library to Markdown (with YAML front matter) any time, or import a folder of `.md` files. Set `REPRISE_HOME` to keep the library somewhere else, such as a synced folder.

## Project layout

```
Sources/RepriseCore     the engine: SQLite store, FTS5, template language, Harvest, agent sync, Markdown I/O
Sources/RepriseApp      SwiftUI + AppKit app: TextKit 2 editor, Quick Panel, Solid and Glass finishes
Sources/reprise         CLI + MCP server (stdio JSON-RPC)
Sources/reprise-bench   correctness checks + performance benchmark
Tests/                  XCTest suite (run in Xcode / CI)
docs/assets             screenshots and the icon
```

## License

MIT © [thekeenest](https://github.com/thekeenest)
