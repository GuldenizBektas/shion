<p align="center">
  <img src="docs/images/hero.png" alt="Shion waving from the edge of the screen next to a bubble saying two sessions finished" width="100%">
</p>

<p align="center">
  <b>A tiny pixel-art desktop mascot that keeps an eye on your Claude sessions.</b><br>
  She hides at the edge of your screen, pops out to wave when a task is done,<br>
  and raises her hand when Claude needs you.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-7B3FE4?style=flat-square" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-native-F2643B?style=flat-square" alt="Swift">
  <img src="https://img.shields.io/badge/Claude_Code-hooks-D946EF?style=flat-square" alt="Claude Code hooks">
  <img src="https://img.shields.io/badge/license-MIT-3FCF9A?style=flat-square" alt="MIT license">
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#what-she-does">What she does</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#faq">FAQ</a>
</p>

---

## Meet Shion

| <img src="design/peek.svg" width="110"> | <img src="design/working.svg" width="110"> | <img src="design/done.svg" width="110"> | <img src="design/needs-input.svg" width="110"> | <img src="design/error.svg" width="110"> |
|:---:|:---:|:---:|:---:|:---:|
| **Peeking**<br><sub>nothing going on</sub> | **Working**<br><sub>Claude is busy</sub> | **Done!**<br><sub>a session finished</sub> | **Needs you**<br><sub>a question or permission</sub> | **Oops**<br><sub>something failed</sub> |

She follows both worlds at once:

- **Claude Code**: sessions in your terminal and in the Code tab of the Claude app
- **Claude app**: chats, Cowork and Design sessions

## What she does

<table>
<tr>
<td width="50%"><img src="docs/images/done.png" alt="Done bubble"></td>
<td width="50%"><img src="docs/images/input.png" alt="Input card"></td>
</tr>
<tr>
<td><b>Tells you what finished.</b><br>When a session is done she waves and names it in a speech bubble.</td>
<td><b>Waits with you.</b><br>Questions and permission requests stay on screen until you answer or dismiss them. <i>Go to session</i> jumps straight to the right terminal or chat.</td>
</tr>
<tr>
<td><img src="docs/images/thought.png" alt="Thought bubble"></td>
<td><img src="docs/images/list.png" alt="Session list"></td>
</tr>
<tr>
<td><b>Thinks out loud.</b><br>Hover over her to see which sessions are still running.</td>
<td><b>Keeps the list.</b><br>Click her for every session, grouped by what needs your attention.</td>
</tr>
</table>

**Also:** drag her to the left or right edge to dock, or drop her anywhere to keep her there · multi-monitor · sound effects · three sizes · hide her with the ✕ and she comes back when Claude has news.

> [!NOTE]
> The interface text is in Turkish for now.

## Install

You need macOS 14 or later and Apple's free command line tools (`xcode-select --install`).

```bash
git clone https://github.com/GuldenizBektas/shion.git
cd shion
./install.sh
```

That builds the app into `~/Applications/Shion.app`, connects Claude Code and starts Shion.

**One permission:** to follow the Claude app too, open **System Settings → Privacy & Security → Accessibility** and turn on **Shion**. Claude Code sessions work without it.

<details>
<summary><b>Keep the permission across updates (optional)</b></summary>

By default every build is signed ad-hoc, so macOS treats each update as a new app and asks for Accessibility again. Create a local signing certificate once to avoid that:

```bash
./scripts/setup-signing.sh
./install.sh
```

On the first build macOS asks whether `codesign` may use the new key. Enter your login password and choose **Always Allow**. The certificate only exists on your Mac.
</details>

**Update:** `git pull && ./install.sh`  
**Uninstall:** `./install.sh --uninstall` (removes the app, its hooks and `~/.shion`)

### Tips for the Claude app

- **Keep the sidebar open.** That's where Shion reads every chat's status, including *Awaiting input*. With the sidebar closed she only sees the chat that is open.
- **Turn on Claude's notifications** (System Settings → Notifications → Claude). In the background, Claude's window updates late, but its notifications arrive on time and Shion reads them too.

## How it works

Everything stays on your Mac. Shion never sends anything anywhere.

```
Claude Code ──hooks──▶ ~/.shion/shion-hook.sh ──unix socket──┐
Claude app  ──Accessibility (sidebar labels, Stop button)────┼──▶ Shion
Claude      ──notification banners───────────────────────────┘
```

- **Claude Code** reports through official [hooks](https://docs.claude.com/en/docs/claude-code/hooks). `install.sh` adds them to `~/.claude/settings.json` next to any hooks you already have, after saving a backup.
- **The Claude app** has no API, so Shion reads button labels through the macOS Accessibility API: session names and states in the sidebar, and the *Stop response* button. It does not read your messages.
- **Notification banners** from the Claude app are read the same way, and only those.

## FAQ

<details>
<summary><b>Is this made by Anthropic?</b></summary>

No. Shion is an independent project and isn't affiliated with or endorsed by Anthropic.
</details>

<details>
<summary><b>Why does the Claude app tracking sometimes miss things?</b></summary>

It depends on the Claude app's English interface labels (*Running*, *Stop response*, *Awaiting input*). If Claude changes them or runs in another language, that part may stop working until Shion is updated. Claude Code tracking uses official hooks and isn't affected.

Also:
- If the Claude window is closed, chats can't be followed.
- A session that scrolls out of the sidebar, or sits in a collapsed project, counts as idle after 15 seconds.
</details>

<details>
<summary><b>Can she sit on the top or bottom edge?</b></summary>

She docks on the left or right edge, since she's drawn to lean out from the side. You can drop her anywhere else, including the bottom of the screen, and she stays there.
</details>

<details>
<summary><b>Something looks wrong. How do I debug it?</b></summary>

Diagnostics are off by default. Turn them on, restart Shion and check `~/.shion/debug.log`:

```bash
defaults write com.shion.mascot debugLog -bool true    # on
defaults delete com.shion.mascot debugLog              # off
```

The log contains session titles, so look through it before sharing.
</details>

<details>
<summary><b>What's in this repo?</b></summary>

```
Sources/Shion/       Swift app (AppKit + WebKit)
Resources/           Info.plist, character player, UI renderer, Claude Code hook
design/              Shion's animated states (SVG)
ui-design/shion-ui/  Bubbles, cards and list (HTML/CSS) + font
docs/                README images and the page they're rendered from
scripts/             Signing setup, README image rendering
build.sh             Build
install.sh           Install, update, uninstall
```
</details>

## License

The code is [MIT](LICENSE). **The Shion character and her artwork** (`design/`, `ui-design/shion-ui/shion/`, `docs/images/`) are not covered by the MIT license; all rights reserved.

The UI font is a subset of [GNU Unifont](https://unifoundry.com/unifont/), under the SIL Open Font License.
