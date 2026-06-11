# MDLight

MDLight is a small native macOS Markdown reader and editor.

It is intentionally built with AppKit and `NSTextView`, without Electron, WebKit, npm packages, or runtime dependencies.

## Build

```sh
make build
```

The app bundle is created at:

```text
build/MDLight.app
```

## Install

```sh
make install
```

This copies the app to:

```text
~/Applications/MDLight.app
```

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

- Open `.md`, `.markdown`, `.mdown`, and `.mkd` files from Finder or File > Open.
- Save edits with `Cmd-S`.
- Reader, editor, and split modes.
- Reading settings for font family, font size, line width, and theme.
- Fast native rendering for common Markdown: headings, paragraphs, emphasis, inline code, fenced code blocks, lists, blockquotes, links, rules, and simple tables.
