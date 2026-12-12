# MDLight

MDLight is a small native macOS Markdown, JSON, and JSON Lines reader and editor.

It is intentionally built with AppKit and `NSTextView`, without Electron, npm packages, or external runtime dependencies. Standard Markdown stays native; Mermaid uses a bundled engine in an isolated WebKit renderer and returns images to the text view. The app is compiled directly with `swiftc`.

## Build

```sh
make build
```

The build creates `build/MDLight.app`. Run `make test` to check the Markdown, JSON, and JSON Lines renderers.

## Install

```sh
make install
```

This copies the app to `~/Applications/MDLight.app` and installs the `mdlight` command-line tool to `/usr/local/bin` (falling back to `~/.local/bin` if needed).

## Make MDLight the default app for Markdown files

```sh
make default
```

You can also do it from Finder:

1. Select any `.md` file.
2. Press `Cmd-I`.
3. Set `Open with` to `MDLight`.
4. Click `Change All...`.

## Features

### Reading

- **Three view modes** — Reader, Editor, and Split (`Cmd-1/2/3` or the toolbar icons). The editor is plain monospaced Markdown; the reader is fully rendered.
- **Native titlebar toolbar** — outline toggle, view mode, highlighter, find, and an **Aa** popover with the reading settings: font (Sans / Serif / Mono), size, line width (Narrow to Full), and theme (System / Light / Sepia / Dark). All settings persist.
- **Document outline** — press `Cmd-0` to see the current section and filter headings. Click a heading to jump to it, or press Return in the filter to jump to the first match. In Split mode, both panes jump together.
- **Reading position** — switching views keeps the corresponding block in view. Use `Cmd-Equals` and `Cmd-Minus` to change text size without leaving the keyboard.
- **Find** — `Cmd-F` opens the native find bar in the reader or editor; `Cmd-Option-F` adds find-and-replace in the editor; `Cmd-G`/`Shift-Cmd-G` step through matches. The title bar shows your position among matches, and marks along the right edge show where they occur.
- **Open Recent that actually persists** — the recents menu survives app relaunches (MDLight keeps its own list in addition to the system one).

### Markdown rendering

Fast native rendering for:

- ATX and Setext headings, paragraphs with explicit line breaks, horizontal rules, and blockquotes.
- Emphasis: `*italic*`, `**bold**`, `***bold italic***`, `~~strikethrough~~`, `==highlight==`, and `` `inline code` `` — including nesting.
- Lists (bulleted, numbered, nested) and task lists (`- [ ]` / `- [x]` render as checkboxes).
- **Real tables** with borders, a styled header row, and column alignment from the `:---:` separator row. Outer pipes are optional. Escape a literal pipe as `\|`.
- **Fenced code blocks with syntax highlighting** — a built-in, dependency-free tokenizer colors comments, strings, numbers, and keywords for Swift, JavaScript/TypeScript, Python, Go, Rust, C/C++, Java/Kotlin, JSON, shell, and YAML. Unknown languages render plain. Use the copy button in the upper-right corner of a code block to copy its contents without the fences.
- **Mermaid diagrams** — fenced `mermaid` blocks render locally as theme-aware diagrams. Flowcharts, sequence diagrams, state/class/ER diagrams, Gantt charts, mind maps, timelines, pie charts, and the other diagram types supported by the bundled Mermaid engine work offline; invalid diagrams fall back to a readable error and their source.
- **Local images** — `![alt](path)` loads files relative to the document (absolute and `~` paths too), scaled to the line width and cached. Missing or remote images show an `[alt]` placeholder.
- **Smart links** — jump within the document with links like `[Build](#build)`. Relative links to other Markdown files open in MDLight (so a folder of docs becomes navigable); other local files open in their default app; web links open in the browser.
- `<mark>` HTML tags, including `style="background:#RRGGBB"` colors.

### JSON and JSON Lines

- **JSON (`.json`)** — reader mode pretty-prints the document with syntax highlighting; editor mode preserves the original plain-text source.
- **JSON Lines (`.jsonl` / `.ndjson`)** — each non-empty line renders as a separate pretty-printed, highlighted record with a separator. Malformed records remain visible with a warning marker.
- Live reload, change flashes, follow mode, find, themes, printing, and PDF export work for these formats too. The statistics subtitle reports the JSON Lines record count.

### Highlighter

A real marker pen for reading:

- **Five pen colors** (Yellow, Green, Pink, Blue, Orange) — picker next to the marker button in the toolbar. Your pen choice persists.
- `Cmd-Shift-H` toggles a highlight on the current selection; selecting an already-highlighted passage removes it.
- **Highlighter mode** (`Cmd-Option-H` or the marker button): the cursor becomes a marker pen tinted with your color, and anything you select in the reader is highlighted instantly.
- Highlights are saved **in the file**: yellow as `==text==`, other colors as `<mark style="background:#…">text</mark>` — both render in Obsidian and most Markdown tools, so your annotations travel with the document.
- Selections spanning bold text, links, wrapped lines, or multiple paragraphs are handled correctly (one highlight per paragraph). On the dark theme, light highlights automatically get dark text for contrast.

### Agent-friendly

Designed to sit open while an AI agent (or any other program) works on your Markdown, JSON, and JSON Lines files:

- **Live reload** — when the file changes on disk, the view refreshes in place within a fraction of a second, preserving your scroll position and selection. Unsaved local edits are never overwritten. Works with atomic saves (write-temp-then-rename), which is how most editors and agents write files.
- **Change flashes** — blocks that changed in a reload flash briefly, so you see at a glance what was just added or edited.
- **Follow mode** — if you're scrolled to the bottom when the file grows, the view stays pinned to the bottom, like `tail -f`. Ideal for logs and streaming notes.
- **Clickable checkboxes** — click a task checkbox in the reader to toggle it. The change is written back to the file as `[ ]`/`[x]` and autosaved, so plans double as live trackers that the agent can read.
- **Statistics subtitle** — the window subtitle shows task progress (`7/23 tasks`), word count, and an approximate token count (View > Toggle Statistics).
- **CLI and deep links** — see below.

### CLI

`make install` puts an `mdlight` command on your PATH:

```sh
mdlight notes.md                          # open a file
mdlight results.json events.jsonl         # JSON and JSON Lines work too
mdlight a.md b.md c.md                    # open several
mdlight --heading "Task 3" plan.md        # open and jump to a heading
```

The heading jump uses the `mdlight://` URL scheme, which any program can call directly:

```text
mdlight://open?file=/path/to/plan.md&heading=Task%203
```

This lets an agent end its work with a link that opens the exact section it wants you to review.

### Export and print

- **Print** (`Cmd-P`) paginates the rendered document natively, always on a white background regardless of your on-screen theme.
- **Export as PDF** (File menu) does the same straight to a PDF file.

## Keyboard shortcuts

| Shortcut | Action |
|----------|--------|
| `Cmd-1` / `Cmd-2` / `Cmd-3` | Reader / Editor / Split mode |
| `Cmd-0` | Toggle outline sidebar |
| `Cmd-Equals` / `Cmd-Minus` | Increase / decrease text size |
| `Cmd-F` | Find |
| `Cmd-Option-F` | Find and replace (editor) |
| `Cmd-Shift-H` | Highlight selection |
| `Cmd-Option-H` | Highlighter mode |
| `Cmd-P` | Print |
| `Cmd-S` | Save |
