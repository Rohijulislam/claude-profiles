# Claude Profiles: feature reference

Install, first run and troubleshooting are in the [main README](../README.md);
making changes is in [CONTRIBUTING.md](../CONTRIBUTING.md). This page lists
everything the app does.

Run several Claude Desktop accounts side by side: work, personal, one per
client. Each profile has its own login, chats, settings, MCP connectors, Claude
Code config, Dock tile and color.

Native SwiftUI, one binary, no dependencies. macOS 13 or later, Apple Silicon
and Intel.

## What it does

- **Profiles window**: a sidebar (All, Running, each type), search, grid or
  list view, sort by recent/name/created. Cards show live status, type and
  last use; double-click to launch or focus.
- **Quick Switch**: ⌥⌘K from any app (⌘K in the app) opens a Spotlight-style
  panel. Type a few letters, press Return. ⌘1–9 jump straight to a profile.
- **Profile types**: Work, Personal and Client to start, plus any you add
  (name, color, symbol, default note). All editable; ⇧⌘T or Settings → Types.
- **Custom colors**: 20 palette colors or any color from the color well.
- **Agent Inbox** (⌃⌥I, ⇧⌘I in the app): every Claude Code session from every
  account in one live list: what's working (with a running timer), what's
  waiting on your answer (with Claude's actual question), what's ready for
  review and what finished today (with its wrap-up). Reply or Open jumps into
  that session in the right account. The menu bar icon counts sessions that
  need you, and the menu bar panel lists them. Optional alerts quote the
  question and open the session when clicked. Read from Claude's own session
  records; nothing is written to them. `ClaudeProfiles agents` prints it.
- **Ask Anywhere** (⌃⌥A, ⌘L in the app, ✨ in the menu bar): a prompt bar over
  any app. Type, pick the account (Tab, or click; each shows its 5-hour use),
  and ↩ opens a new chat, ⌘↩ a Claude Code session in one of your recent
  project folders, ⌥↩ a Cowork task, with your text as the draft. If the
  account you're in is at its limit, it picks the one with room. ↑ recalls
  earlier asks.
- **Saved prompts** (Prompts in the sidebar, ⇧⌘P; ⌃⌥P from any app): a
  library of the prompts you repeat, with tags, pins, search and sorting.
  Click one to open it in Ask Anywhere. `{{topic}}` marks a part that changes:
  you're asked for each one, with the finished prompt shown as you type.
  `{{clipboard}}` is filled with what you copied last. A prompt can always open
  as a chat, Code session or Cowork task, or be copied, duplicated or
  scheduled. In Ask Anywhere, `/` in an empty box (or ⌘P any time, which puts
  the prompt above your text) lists them, ⌘C copies the highlighted one and ⌘D
  saves what you typed. If nothing matches what follows `/`, it stays as text,
  so Claude's own commands still work. Kept only on this Mac.
- **Git Identity** (in the sidebar, ⇧⌘G): which name and email each project
  should commit with. An identity covers folders, and the closest folder wins,
  so one project can differ from those around it. Every repository you've used
  with Claude Code, or that sits in one of those folders, is checked: a wrong
  email shows in the sidebar and menu bar, and as a notification. A project no
  identity covers is pointed out when its email isn't the one your commits
  there use. Fix sets `user.name` and `user.email` in that repository only;
  `~/.gitconfig` is never changed. *Stop wrong commits* (off to start with)
  adds a pre-commit hook to covered repositories, so `git commit` stops in any
  terminal or editor. Repositories with their own pre-commit hook or
  `core.hooksPath` (Husky) are left alone. The hook needs nothing from the app,
  and turning the setting off removes it. Nothing is read until you click
  Check My Projects. `ClaudeProfiles identity [check|fix] [folder]` does the
  same from Terminal.
- **Stop secrets** (in Git Identity, off to start with): the same hook, in every
  checked repository, stops a commit that would add a secret. Keys with a known
  shape (Anthropic, OpenAI, AWS, GitHub, GitLab, Slack, Stripe, Google, npm and
  others), private keys, passwords in URLs, and new `.env`, keystore and SSH key
  files are always caught; other values only when they look random and are
  assigned to something named like a password, token or key, outside tests and
  lock files. It says the file and line, never the value, and reads only what
  the commit adds. A plain-word password can still get through, and so can one
  committed with `--no-verify`. False alarms: `secret-ok` on the line, or the
  file under `claude-profiles.allow` in that repository's own Git config (the
  message prints the command; the project's ⋯ menu undoes it). Merges aren't
  checked. `ClaudeProfiles secrets [--all] [folder]` checks what's staged, or
  every file already in Git, and fails when it finds something, so a project
  with hooks of its own can call it.
- **Scheduled prompts** (Schedules in the sidebar, ⇧⌘S; ⌘S in Ask Anywhere turns
  a prompt into one): a prompt, an account, a project folder and a time:
  once, daily, weekdays or weekly. At that minute Claude Code runs it in that
  folder as that account (`claude -p`), with the permissions you chose
  (Read only, Edit files, or Auto), and the answer is kept with the run. A
  launchd agent does the timing, so it runs with this app closed; a run
  missed while the Mac slept happens when it wakes (within 12 hours). Each
  account signs in to Claude Code once for this (Set Up… opens Terminal with
  its email filled in). Run Now, Stop, pause, per-run results and logs, a
  notification when done, and Continue in Claude or Terminal.
  `ClaudeProfiles schedule list` shows them.
- **Services menu**: select text in any app › Services › "Ask Claude…" or
  "Save as Claude Prompt…", or
  right-click a folder in Finder › Services › "New Claude Code Session Here".
- **Claude Code data per profile** (Edit › Claude Code): *Shared with your
  main Claude* uses ~/.claude, the same as opening a profile from Terminal with
  `open -n /Applications/Claude.app --args --user-data-dir=…`, so its Code
  sessions and prompt history are there however you open it. *Separate* keeps
  them in the profile's own claude-config folder (opened from this app,
  Spotlight or `cdp`). Existing profiles keep whichever folder holds their
  sessions. `cdp` follows the same setting.
- **Default always opens Default**: a profile opened from Terminal with
  `open -n /Applications/Claude.app --args --user-data-dir=…` runs inside the
  main Claude.app, so the Dock's Claude would bring it forward instead.
  Launching Default from here starts its own instance, and the app offers
  "Reopen in Own App" to move that profile into its own copy. From Terminal,
  `open -a "Claude Work"` (the Spotlight launcher) or `cdp launch Work` avoid it.
- **Plan limits**: each account's 5-hour and weekly use, with reset times, on
  every card, list row, menu bar row and Quick Switch. Details shows the exact
  reset time plus model limits (Opus, Sonnet). When a running profile hits its
  limit, the menu bar says when it's back and offers the account with the most
  room. Off until you turn it on: macOS asks once for Claude's sign-in key
  ("Claude Safe Storage"), which stays in memory and is only used with
  claude.ai. Refreshes every 5 minutes. `ClaudeProfiles limits` prints them.
- **Keyboard shortcuts** (⌘/ lists them all; Settings › Keyboard changes them):
  - Anywhere on your Mac, all re-recordable: Quick Switch ⌥⌘K, next running
    profile ⌃⌥`, new chat ⌃⌥N and new Code session ⌃⌥⇧N in the profile
    you're using, continue latest session ⌃⌥J, menu bar panel ⌃⌥M, Activity
    (unset). Profiles get ⌃⌥1–9 by their place in your order, or their own
    key (also from the details panel). A shortcut another app holds is
    flagged; taking a combo from another action turns that one off.
  - In the window: arrows select a card, ↩ opens it, Space shows details,
    ⌘I details, ⌘E edit, ⌘↩ / ⌥⌘↩ new chat / Code session in the selected
    profile, ⌥⌘Q quit it, ⌘F search, ⌘0 / ⇧⌘R / ⇧⌘A all, running, Activity,
    ⌃⌘1 / ⌃⌘2 grid or list, ⌘1–9 open by position.
- **New Profile card**: the last tile in the grid (and the last row in list
  view) adds a profile; in a type's view it makes one of that type. The sheet
  can **start from another profile's settings** (MCP servers, preferences,
  extensions, and Claude Code's settings, CLAUDE.md, agents, commands, skills
  and plugins, copied as APFS clones; never the sign-in, chats or history)
  and **Create & Open** launches it straight to sign-in.
- **Drag to arrange**: drag a card to reorder. Your order drives the window,
  the menu bar, ⌘1–9 and ⌃⌥1–9 (Sort › My Order; Reset Arrangement undoes).
- **Jump back in**: recent Claude Code sessions in Activity and the menu bar
  open with one click in the profile they ran in (Terminal sessions are
  brought into the desktop app).
- **Activity**: real numbers from day one. It reads each profile's Claude
  Code history (timestamps, prompts, output tokens, session titles and
  folders; never message text) and merges it with the time each profile's
  window is in front, so nothing counts twice. Today (by hour), 7 days and 30
  days, with active time, prompts, tokens and sessions compared with the
  previous period, a per-day chart, a by-profile table, top projects, when in
  the day you work, and recent sessions. Export CSV (date, profile, account,
  active minutes, prompts, output tokens, sessions). The first read takes up
  to a minute for large histories; after that only new lines are read.
  `ClaudeProfiles activity [days]` prints the same numbers.
- **Memory and CPU** per profile (every window, helper and Claude Code
  session it runs) on cards, in details and in the menu bar header. Right-click
  › Quit Others frees the rest.
- **Quick Switch actions**: ⌘↩ starts a new chat and ⌥↩ a new Code session in
  the highlighted profile.
- **Accounts at a glance**: every card, list row, the menu bar, Quick Switch
  and the sign-in picker show which email (and organization) each profile is
  signed in as, read from its Claude Code sign-in.
- **Profile details** (right-click › Details…): account, a storage breakdown
  (Claude VM, Claude Code, caches, other), Clear Caches, folders, dates,
  "Open when I log in" and the profile's shortcut.
- **Free up disk space**: every profile downloads its own ~12 GB copy of
  Claude's VM. Profiles › Free Up Disk Space… makes identical files share
  disk blocks (APFS clones, checked byte for byte). Each profile still has its
  own copy; open profiles quit politely first and reopen after. Nothing is
  forced: a profile that won't quit means nothing changes.
- **Open at login**: pick profiles that open by themselves when you log in
  (Settings › General, the details panel, or the menu bar).
- **Global shortcuts**: ⌃⌥1–9 bring a profile forward (or launch it) from any
  app, in the window's order.
- **Menu bar panel**: every profile with live state (running, signed in,
  update pending). Click a row to launch or bring it forward. Hover for New
  Chat and New Code Session; the ⋯ menu (or right-click) adds Quit, Continue
  Last Code Session, Sessions Waiting for You, color, type, edit, and more.
  Banners flag a profile waiting for sign-in, a Claude update, or a missing
  Claude. The power menu has Quit All Profiles. Open it from anywhere with
  `open claudeprofiles://menu` (handy in Shortcuts or Raycast);
  `open claudeprofiles://details/<name>` opens a profile's details.
- **Spotlight launchers**: "Claude Work", "Claude Personal" in `~/Applications`.
- **Colored Dock tiles**: each profile runs from its own APFS clone of
  Claude.app with a tinted icon. The clone keeps Anthropic's signature.
- **Sign-in picker** (on by default): when the sign-in link from Claude's
  email (or Google / SSO) comes back from the browser, a popup asks which
  profile it's for. The profile that's running and not signed in yet is
  preselected, so Return is usually enough. Cards and `list` show whether each
  profile is signed in.
- **Update watchdog**: when Claude's updater relaunches a profile without its
  settings (which would open the default account), the app quits it and
  reopens the right profile.
- **Adopt existing folders**: a `Claude-<name>` folder you made by hand with
  `--user-data-dir` becomes a profile with its login and chats intact.
- **Command line**: the app's binary is also a CLI.

## Build

```bash
cd claude-profiles/app
scripts/build.sh              # universal, ad-hoc signed
scripts/build.sh --native     # this Mac only, faster
scripts/build.sh --install    # also copy to /Applications and open
```

Output in `build/`: `Claude Profiles.app`, `Claude-Profiles-<version>.zip` and
`Claude-Profiles-<version>.dmg`. For development, `swift build` then
`.build/debug/ClaudeProfiles list`.

The ad-hoc signed build runs on the Mac that built it. Another Mac blocks it
on first open (System Settings → Privacy & Security → Open Anyway), unless you
sign it with an Apple Developer ID: see the comment at the top of
`scripts/build.sh`.

## Command line

```bash
sudo ln -sf "/Applications/Claude Profiles.app/Contents/MacOS/ClaudeProfiles" /usr/local/bin/claude-profiles
claude-profiles list
claude-profiles add "Client Acme" --type Client --note "acme@client.com"
claude-profiles adopt Work --type Work      # make an existing Claude-Work folder a profile
claude-profiles launch Client-Acme
claude-profiles open Client-Acme 'claude://…'
claude-profiles remove Client-Acme [--delete-data]
claude-profiles types
claude-profiles login-item on
```

Colors: `claude-profiles colors` lists the palette names; `#RRGGBB` works too.

## How it works

| Thing | Where |
| --- | --- |
| Profile data (Electron `--user-data-dir`) | `~/Library/Application Support/Claude-<slug>/` |
| Marker and metadata (name, color, note, type, last used) | `…/Claude-<slug>/.cdp-profile` (JSON) |
| Claude Code data, profile set to "Separate" (`CLAUDE_CONFIG_DIR`) | `…/Claude-<slug>/claude-config/` |
| Claude Code data, "Shared" (and Default) | `~/.claude/` |
| Schedules, run logs, limits, activity | `~/Library/Application Support/claude-profiles/` |
| Profile types | `~/Library/Application Support/claude-profiles/types.json` |
| Saved prompts | `~/Library/Application Support/claude-profiles/prompts.json` |
| Git identities | `~/Library/Application Support/claude-profiles/git-identities.json` |
| App clone | `~/Library/Application Support/claude-profiles/apps/Claude-<slug>.app` |
| Spotlight launcher | `~/Applications/Claude <Name>.app` |

These are the same folders and marker the `cdp` script in `../` uses, so
profiles made by either tool show up in both.

- A folder is a profile only if it holds the marker. Other `Claude-*` folders
  are never touched; ones that look like Claude data are offered for adoption.
  Claude's own `-3p` folders are ignored.
- Running instances are matched by their `--user-data-dir`, so a profile is
  never launched twice and is never started without its data folder.
- A clone is refreshed when the installed Claude is newer. It is never
  downgraded: a profile may have updated itself ahead of `/Applications`.
- "Remove and Delete Data" moves the data folder to the Trash; nothing is
  deleted for good.

## Known limits

- First sign-in: Claude's login hands its token over a claude:// link. The
  sign-in picker catches it; if you turned routing off (Settings →
  Integrations), quit other Claude windows before signing in to a new profile.
  If you type the code from the email into Claude instead, no link is
  involved and no popup appears.
- Handing a link to a running profile sends it an open-URL event. The first
  time, macOS may ask to let Claude Profiles control Claude; allow it.
- Claude re-claims claude:// each time it starts. With routing on, the app
  takes it back a few seconds after each launch and on a regular check, so a
  link opened in that window can still go to Claude directly.
- The watchdog runs only while the app is open. Keep "Open at login" on.
- A Claude Desktop update can change the internals this relies on.
