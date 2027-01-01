# PowaBar

<img src="Resources/AppIcon-1024.png" width="128" alt="PowaBar icon">

An open-source, Arc-style sidebar for **any** macOS browser: spaces, folders and saved links,
your open tabs, a Spotlight-like command panel, Claude built in, and an MCP server so AI agents
can organize it for you.

Native Swift/SwiftUI, macOS 14+, MIT licensed. No account, no telemetry.

## Features

- **Attached to your browser, like Arc** – while a browser is in front, the sidebar sits beside its window, joined to its edge around the round corners, follows it as it moves or resizes with no gap opening up, stays beside it when another app comes forward (can be turned off), and nudges the window over so the page is never covered. It wears the browser's own toolbar colour (Safari's per-page tint, Chrome's theme), so the two read as one window. ⌘⇧Space puts it away and gives the space back. Starts with your Mac and stays invisible until a browser comes forward.
- **Or on the screen edge** – the classic mode (Settings › General): appears when the pointer touches the edge or with ⌘⇧Space.
- **Pinned pages** – tiles at the top of the sidebar, four per row and the same in every space, like Arc's favourites. Click switches to the page's tab when it is open (or opens it); drag tiles to reorder, drop links or tabs to pin, ⌘⌃P pins the page in front.
- **Live pinned tiles** – each pinned service is checked every minute: a green or red dot shows whether services on your local network (Home Assistant, Proxmox, NAS, router…) are up, and public sites get a red dot when they stop answering. Unread counts from the tab title ("Inbox (3)", "(5) Home") show as a badge.
- **Peek at a pinned page** – rest the pointer on a tile and the live page appears beside the sidebar (a Home Assistant dashboard, the weather, a printer…) without switching browser; move the pointer into it to scroll or sign in, or click Open. Can be turned off in Settings › Spaces & Tabs.
- **Web search box** – under the pinned pages: type and press ↩ to search the web (search engine in Settings) or open an address, in the browser the sidebar is attached to. While you type it suggests your pinned pages, open tabs and saved links, then the search engine's suggestions (Google, Bing, DuckDuckGo or Brave; can be turned off); ↑↓ pick one.
- **Spaces** – each with its own color, icon and (optionally) its own browser. Drag the space buttons at the bottom to reorder them (or right-click › Move Left / Move Right).
- **Spaces that switch by themselves** – right-click a space › Switch Automatically… and pick the network you're on, a display being connected, days and hours: Home on your home Wi-Fi, Work on weekdays 9–18 or when the office monitor is plugged in. When several fit, the one with more conditions wins; picking a space by hand sticks until the situation changes. Networks are recognised by their router, so it works on Wi-Fi and Ethernet with no extra permission.
- **Folders and links** – drag to reorder (a line shows where the item will land), into folders or onto another space; drop links or tabs from the browser to save them; page titles are fetched automatically.
- **Clips** – a shelf for pieces of text, one per space: drop selected text on it or press ⌘⌃C to keep what you copied; click a clip to copy it, drag it into a page or form. Name them, keep some at the top, edit them, find them from ⌘⌃K; code shows in a fixed-width font. Kept in `clips.json` on your Mac (and in your backups, unless you turn that off). A list of what you copied lately is available too: off by default, in memory only, and without what password managers mark as secret.
- **Several at once** – ⌘-click and ⇧-click pick items to move, open, group in a folder or delete together.
- **Undo** – ⌘Z in the sidebar (or the Undo button that shows after deleting) takes back deletions, moves, renames and imports, until PowaBar quits.
- **Windows as folders** – the window button next to "Open tabs" saves the whole window as a folder; its arrow reopens it as a window. Any folder can be opened in a new window from its menu (Safari and Chromium browsers).
- **Import bookmarks** – + › Import Bookmarks reads Chrome and other Chromium browsers directly, and Safari, Firefox or any other browser from an exported bookmarks file, folders included.
- **Clean up links** – + › Clean Up Links… lists pages saved more than once and checks which saved pages no longer exist.
- **Your looks** – an icon and a colour for each folder, and compact rows in Settings › General.
- **Open tabs** – live list of tabs in Safari and Chromium browsers (Chrome, Arc, Brave, Edge, Vivaldi, Opera…): click to switch, hover to close, drag to save. **Move tabs between browsers**: drag a tab onto another browser's name, or right-click › Move to (a whole browser: right-click its name › Move All Tabs to). When the sidebar is attached, the stack button next to "Open tabs" shows every browser's tabs.
- **Tab Parking** – turn it on in Settings › Spaces & Tabs: tabs you haven't looked at for a while (12 hours to 2 weeks), in every browser, close by themselves and wait in the sidebar's **Parked** list, where a click reopens them in the browser they came from; save or pin them from the right-click menu, or find them from the search box. They're forgotten after a week, a month or three. Pinned pages, the tab in front of each window and sites you list are never parked; right-click a tab › Park Tab to park one now.
- **Obsidian** – ⌘⌃N (or the Obsidian icon at the top of the sidebar) makes a note in your vault about the page in front, with the text you selected quoted and the address in the frontmatter (`source:`, like Obsidian Web Clipper); on a page that already has a note, the quote is added to it. Pages with a note show it under the search box and their tabs get a note mark, and notes turn up in the search box and the command panel. PowaBar finds the vault open in Obsidian by itself (or pick one in Settings › Obsidian) and just reads and writes its Markdown files: no plugin needed.
- **Notion** – ⌘⌃M (or the Notion icon at the top of the sidebar) saves the page in front to a Notion database or page you choose, with its address and the text you selected; clips can be sent too, and Notion pages turn up in the search box and the command panel. Connect it in Settings › Notion with an integration key of your own (stored in the Keychain); PowaBar sees only the pages you connect to it.
- **Command panel (⌘⌃K)** – fuzzy search across saved links, open tabs, spaces and commands; ⇧↩ searches the web; ⌃↩ asks Claude.
- **Ask Claude** – streaming answers from the Anthropic API with your own key (stored in the Keychain).
- **MCP server** – `PowaBar --mcp` lets Claude Code / Claude Desktop search, add, move, open links and read or save your open tabs.
- **iCloud backup** – bookmarks, pinned pages and settings are backed up to iCloud Drive › PowaBar › Backups a couple of minutes after a change and at least daily (each Mac keeps its newest 30). Restore from Settings › Backup; on a new Mac, PowaBar offers the latest backup at first launch. The Claude and Notion keys are never included.
- **Your data is a file** – `~/Library/Application Support/PowaBar/library.json`, readable and watched live: sync it with Git, Syncthing or any cloud folder.

## Install

```bash
brew install --cask massan71/tap/powabar
```

Or download the zip from [Releases](https://github.com/massan71/PowaBar/releases), unzip it and move `PowaBar.app` to `/Applications`.
PowaBar is signed with its own certificate (no Apple Developer ID) and is not notarized: the Homebrew cask removes the quarantine flag so it opens right away; a downloaded copy has to be allowed once in System Settings › Privacy & Security › Open Anyway.
PowaBar asks GitHub once a day whether there is a newer version and tells you in the sidebar (can be turned off in Settings › General); it never installs anything by itself. Update with `brew upgrade --cask powabar`, remove with `brew uninstall --cask powabar` (`--zap` also removes your library and settings).

## Build

Requires Swift 6 (Xcode or just the Command Line Tools).

```bash
./scripts/build-app.sh
cp -R build/PowaBar.app /Applications/
open /Applications/PowaBar.app
```

Permissions:
- **Accessibility** – to move the browser window aside (System Settings › Privacy & Security › Accessibility). Without it the sidebar overlaps the window.
- **Automation** – asked once per browser, to read open tabs.
- **Screen Recording** – optional, to match the browser's toolbar colour. PowaBar only reads a thin strip at the top of the browser window. Without it the sidebar uses the system material.

Builds are signed with a local certificate named **PowaBar Dev** when your keychain has one, so macOS keeps these permissions across rebuilds; otherwise they are signed ad-hoc and the permissions reset every build. To create the certificate, make a self-signed code-signing certificate with that name in Keychain Access (Certificate Assistant › Create a Certificate › Code Signing).

Tests: `swift test` (needs Xcode). GitHub Actions runs them and builds the universal app on every push and pull request; releases are built and signed locally.

Releases: `scripts/release.sh <version> <notes.md>` builds a universal app, verifies it, tags and publishes the GitHub release, and updates the cask in [massan71/homebrew-tap](https://github.com/massan71/homebrew-tap) when that repository is checked out next to this one.

## Shortcuts

| Keys | Action |
| --- | --- |
| ⌘⇧Space | Show / hide the sidebar |
| ⌘⌃K | Command panel |
| ⌘⌃S | Save the current browser page |
| ⌘⌃P | Pin the current browser page |
| ⌘⌃N | Note in Obsidian on the current page |
| ⌘⌃C | Keep the text on the clipboard as a clip |
| ⌘⌃M | Save the current page to Notion |
| ⌘⌃L | Move the sidebar to the other side |
| ⌘⌃→ / ⌘⌃← | Next / previous space |
| ⌘Z | Undo (in the sidebar) |

## Use with Claude Code

```bash
claude mcp add -s user powabar -- /Applications/PowaBar.app/Contents/MacOS/PowaBar --mcp
```

Tools: `list_spaces`, `list_items`, `search`, `add_link`, `create_folder`, `create_space`, `move_space`,
`move_item`, `rename_item`, `delete_item`, `list_pinned`, `pin_url`, `unpin`, `open_url`, `get_open_tabs`,
`move_tabs`, `save_open_tabs`, `list_parked`, `park_tabs`, `reopen_parked`,
`list_clips`, `get_clip`, `add_clip`, `delete_clip`.

## Development

- `POWABAR_DATA_DIR=/tmp/x` uses a separate library file (handy for tests).
- `--show-sidebar` / `--show-command` open a panel at launch; `--search <text>` fills in the sidebar's search box; `--backup-now` / `--restore-latest` (no confirmation) exercise backups, best with `POWABAR_DATA_DIR` and `POWABAR_BACKUP_DIR` pointing at test folders; `--peek` previews the first pinned page; `--note-page` runs ⌘⌃N two seconds after launch; `--park-dry-run` logs the tabs Tab Parking would close instead of closing them.
- Icons are drawn in code: edit `scripts/make-icons.swift`, then run `swift scripts/make-icons.swift` to regenerate `Resources/AppIcon.icns` and the menu bar icon.
- Attach diagnostics: `log stream --info --predicate 'subsystem == "io.github.massan71.powabar"'`.

## Roadmap

Custom shortcuts · Firefox/Zen tabs · smart folders and tags ·
import from Arc · localization.
