# Changing Claude Profiles

This guide covers how to set up, find your way around the code, make a change, test it without risking your real accounts, and ship a build.

## Set up

1. Install Xcode 15+ (or the Command Line Tools: `xcode-select --install`) and check `swift --version` shows 5.9 or later.
2. Get the code and build it once:

   ```bash
   git clone https://github.com/Rohijulislam/claude-profiles.git
   cd claude-profiles/app
   swift build && swift test
   ```

Everything happens in `app/`. There is no Xcode project, but `open Package.swift` opens the package in Xcode if you like editing there.

## The development loop

| Step | Command | Notes |
|---|---|---|
| Compile | `swift build` | A few seconds; catches most mistakes |
| Test | `swift test` | Runs the whole suite; keep it green |
| Try the CLI | `.build/debug/ClaudeProfiles list` | Same code paths as the app |
| Try the app | `scripts/build.sh --native --install` | Replaces `/Applications/Claude Profiles.app` and reopens it |
| Release build | `scripts/build.sh` | Universal `.app`, `.zip` and `.dmg` in `build/` |

To see the UI you need a real `.app` bundle, so use `build.sh`. `swift run` won't do: notifications, Services and the menu bar need a bundle.

> Each ad-hoc build has a new code signature. If plan limits are on, macOS asks for "Claude Safe Storage" once after every install; click **Always Allow**.

## How the code is organised

```
app/Sources/ClaudeProfiles/
├── Entry.swift        decides: a known subcommand runs the CLI, anything else starts the app
├── CLI.swift          every `ClaudeProfiles <command>`
├── Core/              logic with no UI, safe to call from the CLI and from tests
└── UI/                SwiftUI views and ProfileStore, the app's single source of state
```

**`Core/`**

| File | What it owns |
|---|---|
| `Paths.swift` | Every folder the app reads or writes. Start here to see the on-disk layout. |
| `Models.swift` | `Profile`, `ProfileMeta` (the `.cdp-profile` JSON), colors, the Claude Code folder setting |
| `ProfileService.swift` | Create, adopt, edit, remove, launch, focus, quit, deliver links |
| `ProcessScanner.swift` | Which running Claude belongs to which profile (by `--user-data-dir`) |
| `CloneManager.swift` | The per-profile APFS copy of Claude.app and its tinted icon |
| `LinkRouter.swift` | Owning `claude://` so sign-in links ask which profile |
| `Account.swift`, `SignIn.swift` | Which email a profile is signed in as, and whether it is |
| `PlanLimits.swift` | 5-hour and weekly limits from claude.ai, keychain and cookie handling |
| `AgentInbox.swift`, `Notifier.swift` | Reading Claude's session records into the Inbox; notifications |
| `Schedules.swift`, `ScheduleRunner.swift` | Scheduled prompts: timing, the launchd agent, running `claude -p` |
| `GitIdentity.swift` | Git identities: folder rules, checking repositories, the pre-commit hook |
| `SecretGuard.swift` | Stop secrets: what counts as one, as a shell and awk script the hook carries. |
| `SavedPrompts.swift` | Saved prompts: the file, search, tags and `{{blanks}}` |
| `CodeHistory.swift`, `Insights.swift`, `Activity.swift` | Activity numbers from Claude Code transcripts and window time |
| `Shortcuts.swift`, `HotKey.swift` | Global shortcuts and their defaults |
| `Storage.swift` | Disk use and VM file sharing |
| `Launchers.swift`, `Startup.swift`, `LoginItem.swift` | Spotlight launchers, open-at-login |

**`UI/`**

| File | What it owns |
|---|---|
| `App.swift` | Scenes, menus and their shortcuts, the menu bar icon, the app delegate |
| `ProfileStore.swift` | All published state, timers and actions. Views call into it, never into `Core/` directly. |
| `MainView.swift` | The window, sidebar sections and banners |
| `ProfileCard.swift`, `ProfileTable.swift` | Grid cards and list rows |
| `MenuBarContent.swift` | The menu bar panel |
| `QuickSwitcher.swift`, `AskBar.swift` | The floating panels (⌥⌘K, ⌃⌥A) |
| `PromptPicker.swift` | Ask Anywhere's saved-prompt list and blank filling |
| `InboxView.swift`, `SchedulesView.swift`, `PromptsView.swift`, `IdentityView.swift`, `ActivityView.swift` | Those sections |
| `ProfileDetails.swift`, `ProfileEditor.swift`, `SettingsView.swift` | Sheets and Settings |

## Where to start for common changes

| You want to… | Change |
|---|---|
| Add a CLI command | `CLI.swift`: add it to `commands`, the `switch`, and `help()` |
| Add a global shortcut | `ShortcutAction` in `Core/Shortcuts.swift` (key, title, detail, default), then handle it in `ProfileStore.run(_:)` |
| Add a menu item or in-app shortcut | `UI/App.swift` `.commands`, and list it in `UI/ShortcutsSheet.swift` |
| Add a setting | A key in `SettingKey` (`Core/LoginItem.swift`), a control in `UI/SettingsView.swift`, read it where it's used |
| Add a sidebar section | `SidebarItem` and the sidebar list in `UI/MainView.swift`, plus a view |
| Store something per profile | A field on `ProfileMeta` (it's optional, so old markers still read), read it in `ProfileService.loadProfiles()` |
| Change how a profile launches | `ProfileService.launch`, and keep `cdp`'s `cmd_launch` in step |
| Change the app's name or ID | `PRODUCT` and `BUNDLE_ID` in `scripts/build.sh` (or set them in the environment) |
| Bump the version | `app/VERSION` |

## Rules that keep accounts safe

These are what make profiles trustworthy. Please don't break them.

1. **Never start a profile's Claude copy without its `--user-data-dir`.** A bare start opens the *default* account under that profile's name. `ProfileService.launch` is the only place that starts one.
2. **Every way of opening a profile must agree on `CLAUDE_CONFIG_DIR`.** That means this app, the Spotlight launchers and `cdp`. Use `Profile.claudeConfigDir`, which is set only for profiles marked "Separate"; otherwise sessions made one way are missing the other way.
3. **Only folders with `.cdp-profile` are profiles.** Never modify other `Claude-*` folders, or Claude's own `-3p` folders.
4. **Read Claude's files, don't write them.** That covers session records, cookies (`immutable=1`) and `.claude.json`. The one exception is copying settings into a *new* profile, which never overwrites.
5. **Quit politely and never force.** Ask Claude to quit, wait, and give up if it says no. Nothing is deleted for good: data goes to the Trash.
6. **Secrets stay in memory.** The claude.ai session key and keychain key are never written to disk or logged; only percentages and times are saved.
7. **Never select a running Claude by bundle ID.** All profiles share Claude's bundle ID, so target a process by its PID (Apple events, `NSRunningApplication(processIdentifier:)`).
8. **Disk and process work runs off the main thread.** `ProfileStore` does it on its queues and publishes results only when they changed, so menus don't rebuild under the pointer.

## Test without touching your real accounts

- **Unit tests** cover parsing, schedules, routing, limits and the Inbox with temporary folders and fake data. Some hooks help:
  - `Schedules.root`, `PromptLibrary.root` and `GitIdentityConfig.root` point their storage at a scratch folder.
  - `ProcessScanner.snapshot(of:for:mainApp:)` takes fake processes.
  - `UserDefaults` key `claudeCLIPath` swaps in a stand-in `claude`; see `ScheduleTests.testRunEndToEndWithStandInClaude`.
- **For anything that launches Claude,** use a throwaway profile and remove it afterwards:

  ```bash
  .build/debug/ClaudeProfiles add Trial --color green
  .build/debug/ClaudeProfiles launch Trial
  # … try your change …
  .build/debug/ClaudeProfiles remove Trial --delete-data    # moves its data to the Trash
  ```

- **Don't** quit, relaunch or edit the Default profile, or a profile you use for real work, while testing.
- Check what's running and how each instance was started:

  ```bash
  ps -axww -o pid=,command= | grep 'Contents/MacOS/Claude' | grep -v Helper
  ```

## Before you send a change

- [ ] `swift build` has no new warnings and `swift test` passes.
- [ ] You tried it in the real app (`scripts/build.sh --native --install`), not only in tests.
- [ ] New behaviour has a test where it can (parsing, timing and decisions especially).
- [ ] If it changes launching or folders, `cdp` still agrees with the app (`bash -n cdp`, then `./cdp list`).
- [ ] The user-facing feature list in [app/README.md](app/README.md) is updated.
- [ ] Throwaway profiles from testing are removed.

Keep commits focused, one change each, with a message that says what changed and why.

## Signing builds for others

`scripts/build.sh` signs ad-hoc by default. That build opens on the Mac that built it, and other Macs need **Open Anyway** once. To ship a build that opens normally, sign and notarize it with an Apple Developer ID:

```bash
xcrun notarytool store-credentials my-notary-profile     # once
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE=my-notary-profile \
scripts/build.sh
```

Hand out `build/Claude-Profiles-<version>.dmg`.
