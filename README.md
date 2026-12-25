<div align="center">

# Claude Profiles

**Every Claude account you use, side by side on one Mac.**

Work, personal, one per client: each with its own sign-in, chats, settings and Dock icon, all open at once.

[![Download](https://img.shields.io/github/v/release/Rohijulislam/claude-profiles?label=Download&color=d97757)](https://github.com/Rohijulislam/claude-profiles/releases/latest)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

<a href="https://cdn.jsdelivr.net/gh/Rohijulislam/claude-profiles@a4036a7e04327cc7ece67a48cbf226af3dd325bd/docs/claude-profiles.mp4"><img src="docs/screenshots/video.png" alt="Play the video: Claude Profiles in 50 seconds" width="880"></a>

<sub>▶ <a href="https://cdn.jsdelivr.net/gh/Rohijulislam/claude-profiles@a4036a7e04327cc7ece67a48cbf226af3dd325bd/docs/claude-profiles.mp4"><b>Watch the video</b></a> (50 seconds, with sound), or see the app itself below.</sub>

<img src="docs/screenshots/demo.gif" alt="A tour of Claude Profiles: the Inbox, profiles with plan limits, Quick Switch, Ask Anywhere, scheduled prompts and Activity" width="880">

</div>

> [!NOTE]
> **Under active development.** New features land often, and things may change between releases. Bug reports, ideas and pull requests are welcome: open an [issue](https://github.com/Rohijulislam/claude-profiles/issues) or see [CONTRIBUTING.md](CONTRIBUTING.md).

## Why it's nice

| | |
|---|---|
| 👥 **Accounts side by side** | Each profile is its own Claude, with a tinted Dock icon, so you always know which account you're in. |
| 📥 **One inbox for every session** | See which Claude Code sessions in any account are working, waiting on your answer (with the question) or done. Reply jumps straight in. |
| 📊 **Limits at a glance** | Each account's 5-hour and weekly use, with reset times, and a nudge toward the account with room. |
| ✨ **Ask from anywhere** | ⌃⌥A over any app: type, pick the account, open a chat, a Code session in a project, or a Cowork task. |
| 🔖 **Saved prompts** | Keep the prompts you repeat. ⌃⌥P over any app: find one, fill in its blanks, send it to any account. |
| 🪪 **Right Git identity** | Flags projects that would commit with the wrong email, fixes them in one click, and can stop the commit. |
| 🔑 **Secrets stay out of Git** | Stops a commit that would add an API key, a password, a private key or an `.env` file, in any terminal or app. |
| ⏰ **Scheduled prompts** | Run a prompt on a project at a set time, as any account, even with the app closed. |
| 🔗 **Sign-in links that land right** | Email, Google and SSO sign-in links ask which profile they're for. |
| ⌨️ **Keyboard first** | Quick Switch ⌥⌘K, ⌃⌥1–9 per profile, and every shortcut can be changed. |

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/inbox.png" alt="The Inbox: every Claude Code session from every account"><br><sub><b>Inbox:</b> every Claude Code session from every account, and what each needs from you.</sub></td>
    <td width="50%"><img src="docs/screenshots/profiles.png" alt="All profiles with their 5-hour and weekly limits"><br><sub><b>All Profiles:</b> who's running, signed in as whom, and how much of each plan is left.</sub></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/activity.png" alt="Activity: time, prompts and tokens per account" width="60%"><br><sub><b>Activity:</b> time, prompts and tokens per account, from Claude Code's own history.</sub></td>
  </tr>
  <tr>
    <td width="50%" valign="top"><img src="docs/screenshots/git-identity.png" alt="Git Identity: two projects flagged with the wrong email, each with a Fix button"><br><sub><b>Git Identity:</b> projects that would commit with the wrong email, and one click to fix them.</sub></td>
    <td width="50%" valign="top"><img src="docs/screenshots/commit-stopped.png" alt="Terminal: a commit with the wrong email is stopped, fixed with the printed command, then goes through"><br><sub><b>Stop wrong commits:</b> the commit is blocked in any terminal, with the command that fixes it.</sub><br><br><img src="docs/screenshots/secret-stopped.png" alt="Terminal: a commit with a Stripe key in it is stopped, with the file and line it is on and what to do"><br><sub><b>Stop secrets:</b> says where the key is, without repeating it.</sub></td>
  </tr>
</table>

## Everything it does

<details open>
<summary><b>👥 Profiles</b></summary>

- **Isolated accounts:** each profile has its own sign-in, chats, settings, MCP servers, extensions and Claude Code data, all running at once.
- **Its own Dock icon:** every profile runs from its own copy of Claude with a tinted icon in one of 20 colors (or any custom color).
- **Types:** group profiles as Work, Personal, Client or your own types, each with a color, symbol and default note.
- **Start from another profile:** a new profile can copy another's settings, MCP servers, skills and agents. Sign-ins and chats are never copied.
- **Grid or list:** live status, account email, memory use and plan limits on every card. Drag cards to set your own order.
- **Adopt existing folders:** a `Claude-<name>` folder you made by hand becomes a profile, keeping its sign-in and chats.
- **Shared or separate Claude Code data:** choose per profile, so sessions show up however you open it.

</details>

<details open>
<summary><b>📥 Claude Code, across accounts</b></summary>

- **Inbox (⌃⌥I):** every session from every account, grouped as *Needs you* (with Claude's question), *Ready for review*, *Working now* (with a live timer) and *Done today* (with its summary).
- **Alerts:** an optional notification when a session needs you or finishes. Click it to land in that session, in the right account.
- **Jump back in:** recent sessions open with one click in the profile they ran in.
- **Menu bar count:** the menu bar icon shows how many sessions are waiting on you.
- **Git Identity (⇧⌘G):** say which name and email belong to which folders. Projects set to commit as someone else are flagged, with one click to fix them, and *Stop wrong commits* blocks the commit itself.
- **Stop secrets** (in Git Identity): a commit that would add an API key, a password, a private key or an `.env` file is stopped, and you're told where it is. The check runs on your Mac and looks only at the lines being added. For a false alarm, put `secret-ok` in a comment on the line, or allow the file.

</details>

<details open>
<summary><b>✨ Ask and automate</b></summary>

- **Ask Anywhere (⌃⌥A):** a prompt bar over any app. Pick the account with Tab, then press ↩ for a chat, ⌘↩ for a Code session in a recent project, or ⌥↩ for a Cowork task. It skips accounts at their limit.
- **Saved prompts (⌃⌥P):** a library of prompts with tags, pins and search. Write `{{topic}}` for a part that changes and you're asked for it each time; `{{clipboard}}` adds what you copied last. Type `/` in Ask Anywhere to use one, or ⌘D to save what you just typed.
- **Scheduled prompts:** once, daily, weekdays or weekly, in a chosen folder, as a chosen account, with Read only, Edit files or Auto permissions. They run on time with the app closed and catch up after sleep. Every run's answer and log are kept.
- **Services menu:** select text in any app › Services › *Ask Claude…* or *Save as Claude Prompt…*, or right-click a folder in Finder › *New Claude Code Session Here*.

</details>

<details open>
<summary><b>📊 Limits and activity</b></summary>

- **Plan limits:** each account's 5-hour and weekly use with reset times, model limits (Opus, Sonnet), and a pointer to the account with room when one is full.
- **Activity:** active time, prompts, tokens and sessions per account, for today, 7 or 30 days, with charts, top projects, your busiest hours and CSV export.
- **Memory and CPU:** per profile, on cards, in details and in the menu bar.
- **Free up disk space:** every profile downloads its own ~12 GB Claude VM. Identical files can share disk space, saving up to ~12 GB per extra profile.

</details>

<details open>
<summary><b>⌨️ Speed and control</b></summary>

- **Quick Switch (⌥⌘K):** a Spotlight-style switcher with each account's limits. ⌘↩ opens a new chat, ⌥↩ a new Code session.
- **Global shortcuts:** ⌃⌥1–9 by position, or a key of your own per profile. Every shortcut is re-recordable, and clashes with other apps are flagged.
- **Menu bar panel:** every profile's state, recent sessions, and one-click chat or Code session.
- **Sign-in routing:** email, Google and SSO sign-in links ask which profile they're for.
- **Update watchdog:** if Claude's updater reopens a profile on the wrong account, it's put back.
- **Open at login:** for the app, and for chosen profiles.
- **Spotlight launchers:** "Claude Work", "Claude Personal", and so on.
- **Command line:** `claude-profiles list`, `limits`, `agents`, `activity`, `schedule`, and more.

</details>

## Roadmap

Planned or being explored (no dates):

- [ ] Limit alerts at 80% and 95%, and "your limit reset" notifications
- [ ] Pace estimate: when an account will run out at the current rate
- [ ] Plan usage in the menu bar icon
- [ ] Limit history charts per account
- [ ] Search across every account's sessions
- [ ] Workspaces: open or quit a set of profiles together
- [ ] Notarized builds that open without the security prompt

Have an idea? [Open an issue](https://github.com/Rohijulislam/claude-profiles/issues).

Claude Profiles is a native macOS app (SwiftUI, no dependencies). It also comes with a menu bar panel, a command-line tool, and `cdp`, a small shell script that does the basics without the app.

> Not made by or affiliated with Anthropic. It works with Claude Desktop as it is today, and a Claude update can change the internals it relies on.

---

## Contents

1. [Everything it does](#everything-it-does)
2. [Roadmap](#roadmap)
3. [Requirements](#requirements)
4. [Install](#install)
5. [First run](#first-run)
6. [Everyday use](#everyday-use)
7. [Command line](#command-line)
8. [The `cdp` script](#the-cdp-script)
9. [Update and uninstall](#update-and-uninstall)
10. [Troubleshooting](#troubleshooting)
11. [Develop and change it](#develop-and-change-it)
12. [Where things are stored](#where-things-are-stored)

The full feature list is in [app/README.md](app/README.md). How to make changes is in [CONTRIBUTING.md](CONTRIBUTING.md). Released under the [MIT License](LICENSE).

---

## Requirements

- **To run it:**
  - macOS 13 Ventura or later, on Apple Silicon or Intel.
  - [Claude Desktop](https://claude.ai/download) installed in `/Applications`.
- **To build it from source, also:**
  - Xcode 15 or later (free from the App Store), or the Command Line Tools: `xcode-select --install`.
  - A universal build (Apple Silicon + Intel in one app) needs full Xcode. With only the Command Line Tools, use `--native` (see below).

Check your toolchain:

```bash
swift --version
```

You need Swift 5.9 or later.

## Install

### Option A: build from source (recommended)

An app you build on your own Mac opens without any security warning. To skip building, see [Option B](#option-b-download-the-app).

1. Get the source.

   ```bash
   git clone https://github.com/Rohijulislam/claude-profiles.git
   cd claude-profiles/app
   ```

   Or download the folder and `cd` into its `app` folder.

2. Build and install it.

   ```bash
   scripts/build.sh --install
   ```

   This compiles a release build and copies **Claude Profiles.app** to `/Applications`. Then it opens the app.

   If you only have the Command Line Tools, build for this Mac only:

   ```bash
   scripts/build.sh --native --install
   ```

3. Find the app in your menu bar (two overlapping people) and in `/Applications`.

The build also leaves a `.zip` and a `.dmg` in `app/build/` that you can give to someone else.

### Option B: download the app

1. Download `Claude-Profiles-<version>.dmg` from the [latest release](https://github.com/Rohijulislam/claude-profiles/releases/latest), open it, and drag **Claude Profiles** to **Applications**.
2. Open it. The build isn't notarized by Apple, so macOS stops it the first time. Open **System Settings › Privacy & Security**, scroll down, and click **Open Anyway** next to "Claude Profiles".

To ship builds that open without this step, sign them with an Apple Developer ID; see [Signing builds for others](CONTRIBUTING.md#signing-builds-for-others).

## First run

1. **Create a profile.** Click **New Profile** (⌘N), give it a name such as "Work", pick a color, and click **Create & Open**.
   - The profile gets its own copy of Claude with a tinted Dock icon.
   - Its Claude Code setup can start from another profile's settings. Sign-ins and chats are never copied.
2. **Sign in** in the new Claude window with that account.
   - If you sign in by email link, Google or SSO, a popup asks which profile the link is for. Pick the one you just made; it's usually preselected, so Return is enough.
3. **Keep the app running.** It lives in the menu bar after you close its window. Turn on **Settings › General › Open at login** so link routing, shortcuts and update protection keep working.

Your existing Claude install becomes the **Default** profile. It's never changed.

**macOS may ask a few things the first time:**

| Prompt | Why | When |
|---|---|---|
| "Claude Profiles wants to control Claude" | To hand a sign-in link to the right running profile | First sign-in link |
| "Claude Profiles wants to use Claude Safe Storage" (keychain) | To read each account's plan limits from claude.ai | Only if you turn on plan limits. Click **Always Allow**. It asks again after each new build. |
| Notifications | Alerts from the Inbox and scheduled prompts | Only if you turn alerts on |

## Everyday use

| To | Do this |
|---|---|
| Switch to a profile from anywhere | ⌥⌘K (Quick Switch), type a few letters, press ↩ |
| Open profile 1–9 | ⌃⌥1 … ⌃⌥9 (in your drag-to-arrange order) |
| Ask Claude in any account | ⌃⌥A, type, Tab to pick the account, then ↩ for a chat, ⌘↩ for a Code session or ⌥↩ for a Cowork task |
| Use a saved prompt | ⌃⌥P (or `/` in Ask Claude), type a few letters, press ↩ |
| Save a prompt | ⌘D in Ask Claude, or Prompts (⇧⌘P) › New Prompt (⌥⌘N) |
| See what every Claude Code session needs | ⌃⌥I (Inbox): working, needs you, ready for review, done |
| Run a prompt at a set time | Schedules (⇧⌘S) › New Schedule |
| Commit with the right email | Git Identity (⇧⌘G) › Check My Projects, then add an identity and its folders |
| Keep keys and passwords out of Git | Git Identity (⇧⌘G) › turn on **Stop secrets** |
| See 5-hour and weekly limits | Click **Show Limits** once; the meters appear on every card |
| Open the menu bar panel | ⌃⌥M |
| See every shortcut | ⌘/ in the app; change them in Settings › Keyboard |

**Opening a profile from Terminal or Spotlight:** each profile gets a launcher in `~/Applications`, named "Claude Work" for a profile called Work:

```bash
open -a "Claude Work"
```

Avoid `open -n /Applications/Claude.app --args --user-data-dir=…`. That runs the profile *inside* the main Claude app, and then the Dock's Claude icon brings it up instead of Default. If you do it anyway, the app offers **Reopen in Own App**.

**Scheduled prompts** run Claude Code on their own, so each account signs in to Claude Code once. In Schedules, click **Set Up…** next to the account; Terminal opens with its email filled in.

## Command line

The app's own binary is also a command-line tool. To link it once:

```bash
sudo ln -sf "/Applications/Claude Profiles.app/Contents/MacOS/ClaudeProfiles" /usr/local/bin/claude-profiles
```

Then:

```bash
claude-profiles list                                    # profiles, accounts, running or not
claude-profiles add "Client Acme" --type Client --color teal
claude-profiles launch Client-Acme
claude-profiles open Work 'claude://claude.ai/new'      # send a link to one profile
claude-profiles limits                                  # 5-hour and weekly use per account
claude-profiles agents                                  # Claude Code sessions by state
claude-profiles activity 7                              # time, prompts and projects
claude-profiles storage                                 # disk use per profile
claude-profiles schedule list
claude-profiles identity                                # who this project commits as, and who it should
claude-profiles secrets                                 # keys and passwords in what's staged (--all: in every file)
claude-profiles remove Client-Acme --delete-data        # data goes to the Trash
claude-profiles help
```

## The `cdp` script

`cdp` in this folder is a dependency-free bash version of the basics. It uses the same folders, so profiles made with either tool show up in both.

```bash
./cdp add work              # create a profile
./cdp launch work           # launch it, or bring it forward
./cdp list
./cdp open work 'claude://...'
./cdp router install        # ask which profile gets claude:// links (if you don't use the app)
./cdp remove work [--data]
```

## Update and uninstall

**Update** from source:

```bash
cd claude-profiles/app
git pull
scripts/build.sh --install
```

Your profiles, settings and schedules are kept.

When Claude Desktop updates itself, each profile's copy refreshes the next time you open that profile. A copy is never downgraded.

**Uninstall:**

1. If you use **Stop wrong commits** or **Stop secrets** (Git Identity), turn them off so their hooks are removed from your projects. Then quit Claude Profiles: menu bar › power icon › Quit.
2. Turn off its login item and scheduled-prompt agent, then delete the app:

   ```bash
   "/Applications/Claude Profiles.app/Contents/MacOS/ClaudeProfiles" login-item off
   launchctl bootout gui/$(id -u)/local.claude-profiles.schedules 2>/dev/null
   rm -f ~/Library/LaunchAgents/local.claude-profiles.schedules.plist
   rm -rf "/Applications/Claude Profiles.app"
   ```

3. Optionally, remove the app's own files: the Claude copies, Spotlight launchers and preferences.

   ```bash
   rm -rf ~/Library/Application\ Support/claude-profiles
   rm -rf ~/Applications/Claude\ *.app
   defaults delete local.claude-profiles
   ```

   Check what's in `~/Applications` before running the second line: it removes every app there whose name starts with "Claude ".

4. Your profiles' data (sign-ins, chats) stays in `~/Library/Application Support/Claude-<name>/`. Delete those folders only if you're sure. Your main Claude install is never touched.

## Troubleshooting

| Problem | Fix |
|---|---|
| "Claude Profiles can't be opened" on another Mac | System Settings › Privacy & Security › **Open Anyway**, or build it on that Mac |
| A sign-in link opened the wrong profile | Settings › Integrations › turn on **Ask which profile opens claude:// links**. Claude takes the link handler back when it starts; the app reclaims it within seconds. |
| The Dock's Claude opens a profile, not Default | That profile was opened with `open -n Claude.app --args …`. Click **Reopen in Own App** in the banner. |
| A profile doesn't show its Code sessions | Edit the profile › **Claude Code**. "Shared with your main Claude" uses `~/.claude`; "Separate" uses the profile's own folder. Pick the one where its sessions are. |
| Plan limits say keychain access was declined | Click **Try Again** in the banner and choose **Always Allow** |
| A scheduled prompt failed with "not signed in" | Schedules › **Set Up…** next to that account, then **Run Now** |
| "Commit stopped by Claude Profiles: wrong Git identity" | Run the command it prints, or press **Fix** in Git Identity. If you meant it: `git commit --no-verify` |
| "Commit stopped by Claude Profiles: this looks like a secret" | Move the value to a file Git ignores. Not a secret: put `secret-ok` in a comment on that line, or run the `git config` command it prints to allow the file |
| Stop secrets doesn't cover a project with its own hooks (Husky) | Add `"/Applications/Claude Profiles.app/Contents/MacOS/ClaudeProfiles" secrets` to its pre-commit hook |
| A shortcut is marked "used by another app" | Settings › Keyboard: record a different one |
| macOS blocked handing a link to Claude | System Settings › Privacy & Security › Automation › allow Claude Profiles to control Claude |

## Develop and change it

```bash
cd claude-profiles/app
swift build                        # debug build, a few seconds
swift test                         # the test suite
.build/debug/ClaudeProfiles list   # run the CLI from the debug build
scripts/build.sh --native --install   # build the real app and try it
```

No Xcode project is needed. `Package.swift` defines one executable target, and `scripts/build.sh` wraps it in a `.app` (Info.plist, icon, signature). To use Xcode anyway, run `open Package.swift`.

**Code layout:**

```
claude-profiles/
├── README.md            this file
├── CONTRIBUTING.md      how to make and test changes
├── cdp                  the bash version
└── app/
    ├── Package.swift
    ├── VERSION          the version number shown in the app
    ├── scripts/
    │   ├── build.sh     builds, signs, packages and installs
    │   └── make-icon.swift
    ├── Sources/ClaudeProfiles/
    │   ├── Entry.swift  app or CLI, depending on the arguments
    │   ├── CLI.swift    the command-line tool
    │   ├── Core/        no UI: profiles, launching, accounts, limits, schedules…
    │   └── UI/          SwiftUI: window, menu bar, Quick Switch, Inbox, settings…
    └── Tests/ClaudeProfilesTests/
```

Where to start for common changes, the rules that keep profiles safe, and how to send changes are in **[CONTRIBUTING.md](CONTRIBUTING.md)**.

## Where things are stored

| What | Where |
|---|---|
| A profile's Claude data (sign-in, chats, settings) | `~/Library/Application Support/Claude-<name>/` |
| Its marker and settings (name, color, type) | `…/Claude-<name>/.cdp-profile` (JSON) |
| Its Claude Code data, when set to "Separate" | `…/Claude-<name>/claude-config/` |
| Claude Code data, when "Shared" (and for Default) | `~/.claude/` |
| Its copy of Claude.app (tinted icon) | `~/Library/Application Support/claude-profiles/apps/Claude-<name>.app` |
| Spotlight launcher | `~/Applications/Claude <Name>.app` |
| Types, activity, limits, schedules and run logs | `~/Library/Application Support/claude-profiles/` |
| Saved prompts | `~/Library/Application Support/claude-profiles/prompts.json` |
| Git identities | `~/Library/Application Support/claude-profiles/git-identities.json` |
| Scheduled-prompt timer | `~/Library/LaunchAgents/local.claude-profiles.schedules.plist` |
| Preferences (shortcuts, order, toggles) | `defaults read local.claude-profiles` |

A `Claude-*` folder is treated as a profile only if it contains `.cdp-profile`. Other folders are never touched; ones that look like Claude data are offered for adoption.

## License

[MIT](LICENSE) © 2026 MD Rohejul Islam
