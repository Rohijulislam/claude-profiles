# What other projects do that Claude Profiles doesn't (yet)

Research date: 13 Dec 2026. I read the READMEs (and, where the README was vague, source files) of about 20 open-source projects in five groups, and compared each feature with what Claude Profiles already ships.

## Projects studied

| Group | Project | What it is |
|---|---|---|
| Multi-profile Desktop | [claude-multiprofile](https://github.com/jmdarre-v/claude-multiprofile) | npm CLI: Desktop + Code profiles, tinted APFS clones, `doctor --fix --undo` |
| | [claude-fix](https://github.com/sarhej/claude-fix) | Bash launchers for Work/Personal, optional `claude://` sign-in router |
| | [claude-switch (csw)](https://github.com/mtxr/claude-switch) | Zig CLI: profiles, per-directory binding, per-profile env vars |
| Account switchers | [claude-swap](https://github.com/realiti4/claude-swap) | Python CLI + menu bar: quota-aware auto-switch with strategies |
| | [CCSwitcher](https://github.com/hiscc/CCSwitcher) | SwiftUI menu bar: Keychain swap, auto-switch at 90% |
| Limit trackers | [claude-usage-bar](https://github.com/Blimp-Labs/claude-usage-bar) | Menu bar mini-bars, 30-day history chart, per-limit alerts |
| | [Claude-Usage-Monitor](https://github.com/theDanButuc/Claude-Usage-Monitor) | Menu bar "~45 min left", alerts at 75/80/90/95/100% and on reset |
| | [Claude-Code-Usage-Monitor](https://github.com/Maciek-roboblog/Claude-Code-Usage-Monitor) | Terminal UI: burn rate, pace, provenance labels, long history |
| | [claude-usage-tray](https://github.com/mattdotbuild/claude-usage-tray) | Windows tray, "heartbeat" that starts the 5-hour window early |
| | [claude-code-usage](https://github.com/pedroprates/claude-code-usage) | Reads official `rate_limits` from Claude Code's statusline |
| Session managers | [opcode](https://github.com/winfunc/opcode) | Session browser, checkpoints, usage dashboard, MCP registry |
| | [ccmanager](https://github.com/kbwo/ccmanager) | Busy/waiting/idle states, status hooks, restore sessions |
| | [CC Switch](https://github.com/farion1231/cc-switch) | Providers, MCP, skills and prompts manager, session reader |
| | [OpsDeck](https://github.com/getopsdeck/opsdeck) | Session monitor: busy/waiting/idle/dead, notifications, briefs |
| Adjacent apps | [Finicky](https://github.com/johnste/finicky), [Browser Clutch](https://github.com/nikuscs/browser-clutch), [Triage](https://jmanuelrosa.github.io/triage/) | Link routers: rules by URL, source app, terminal folder |
| | [Ferdium/Ferdi](https://git.marussy.com/ferdium-app/about/) | Multi-account messenger: workspaces, hibernation, quiet hours, lock |
| | [claude-mcp-manager](https://github.com/BLTGV/claude-mcp-manager) | Named MCP server sets with backup and rollback |

## Where Claude Profiles already leads

No single project combines what this app has:
- Side-by-side isolated accounts in one native app.
- A sign-in picker.
- Quick Switch and global shortcuts.
- Activity from Claude Code history plus window time.
- Jump Back In.
- VM disk sharing.
- Per-account plan limits.

The closest, claude-multiprofile and claude-fix, are CLIs without a UI for any of this. The usage trackers each follow one account; this app follows every account at once. So the best ideas below make that per-account view *act* for you.

## Recommendations, ranked

Effort: **S** small, **M** medium, **L** large.

### Tier 1: build next (high value, uses data we already have)

**1. Limit alerts and "you're back" notifications (S)**
- Notify at 80% and 95%, when a limit is reached, and when it resets: "Work's 5-hour limit reset. Ready again."
- When one account hits its limit, the notice names the account with the most room and opens it from a button.
- Inspiration: Claude-Usage-Monitor (75/80/90/95/100% + reset), claude-usage-bar (one threshold per limit). Nobody else can say "switch to Default" because nobody else sees every account.

**2. Pace and "time left" estimate (S)**
- We know when each window started (reset time minus 5 h or 7 d) and how much is used.
- Pace = used % ÷ elapsed %. Show "On pace", "Ahead of pace, runs out around 2:10 PM", or for weekly, "At this rate, 30% will be left at reset".
- Label it an estimate.
- Inspiration: Claude-Usage-Monitor's "~45 min left", Claude-Code-Usage-Monitor's reset-aware pace.

**3. Usage in the menu bar icon (S)**
- Optional: two mini bars or "37% · 62%" for the profile in front (or the busiest one).
- Turns gray with ⚠ when data is over 10 minutes old.
- Inspiration: claude-usage-bar (dual bars), Claude-Usage-Monitor (color states, stale marker).

**4. Limit history chart per account (M)**
- Save each reading; show a 24 h / 7 d / 30 d chart in Details and Activity.
- Head start no other project has: Claude Desktop already writes `plan-usage-history.json` in each profile's data folder (5-hour and weekly samples going back weeks). We can import it on day one.
- Inspiration: claude-usage-bar's 30-day hover chart.

**5. "Best account now" (S)**
- One shortcut (for example ⌃⌥B) and a Quick Switch sort that opens the account with the most room.
- Smarter than "lowest %": prefer an account whose weekly limit resets soon, because unused allowance is lost at reset.
- Inspiration: claude-swap's `best` / `weekly-first` / `consume-first` strategies and CCSwitcher's auto-switch. They swap credentials; we just bring the right window forward.

**6. Session states and "waiting for you" alerts (M)**
- Show busy / waiting / idle per profile from transcript timestamps and process liveness.
- Show a badge on the card and menu row.
- Notify when a Code session in any account finishes or needs input.
- Inspiration: OpsDeck (busy < 30 s, waiting 30 s–5 min, idle > 5 min, dead), ccmanager (status hooks).

### Tier 2: strong additions

**7. Search every account's sessions (M)**
- Full-text search over Claude Code prompts in all profiles from Quick Switch, and ↩ resumes in the right account.
- CodeHistory already reads every transcript.
- Inspiration: CC Switch's session reader, opcode's session browser.

**8. Auto-quit idle profiles (S)**
- Quit a profile that's been idle for N hours, with a "keep running" exception per profile. Claude restores its state on relaunch.
- Your profiles use 3–6 GB each right now.
- Inspiration: Ferdium/Rambox hibernation with a per-service exception.

**9. Workspaces (S)**
- Named sets such as "Work day" = Work + Default; open or quit together from the menu or a shortcut.
- Generalises "Open at login".
- Inspiration: Ferdium workspaces, ccmanager's restore sessions.

**10. Health check and repair (M)**
- One panel that flags:
  - Two profiles signed in to the same account (we already know each email).
  - A clone missing its profile.
  - A broken Spotlight launcher.
  - `claude://` owned by another app.
  - Keychain access declined.
  - An outdated clone.
- Each issue gets a Fix button, and every fix can be undone.
- Inspiration: claude-multiprofile's `doctor --fix --undo`, claude-fix's "Fix wrong account".

**11. Smarter link routing (M)**
- "Remember my choice" in the picker.
- Rules by source app (links from Slack → Work), by URL, or by the terminal folder they came from.
- A rule tester.
- Inspiration: Finicky, Browser Clutch, Triage, claude-fix's OAuth router.

**12. MCP servers and extensions per profile (M)**
- See each profile's MCP servers.
- Copy one to another profile.
- Save named sets.
- Back up before every change, with one-click rollback.
- Inspiration: claude-mcp-manager, CC Switch, opcode.

### Tier 3: worth considering

**13. Cross-profile privacy (S)**
- Optional `permissions.deny` read rules in each profile's Claude Code settings, so Work's Claude Code can't read Personal's folders.
- Inspiration: claude-multiprofile.

**14. Folder → profile binding for the terminal (M)**
- `claude` in `~/work/*` uses Work's config automatically.
- Includes per-profile environment variables, such as `GH_CONFIG_DIR` for a per-account GitHub identity.
- Inspiration: csw `bind` + `var`, claude-swap `map`.

**15. Touch ID lock for a profile (S)**
- Ask for Touch ID before opening Personal from this app.
- It only guards this app's launch paths.
- Inspiration: Ferdium's password and Touch ID lock.

**16. Export and import profile setup (S)**
- Names, colors, types, order and shortcuts (never sign-ins) as one file for a new Mac.
- Inspiration: Ferdium sync, CC Switch backup.

**17. Statusline feed as a second limits source (M)**
- Claude Code passes official `rate_limits` to statusline commands. Reading it updates limits within seconds and needs no keychain access.
- It needs changes to each profile's `settings.json`, so it's opt-in only.
- Inspiration: claude-code-usage, Claude-Code-Usage-Monitor.

### Don't build

- **"Heartbeat" that starts the 5-hour window early** (claude-usage-tray).
  - It sends real chat messages through undocumented endpoints, on a timer, without you.
  - That's automated use of a consumer account, and its own code can misfire every 5 minutes.
- **Credential swapping inside one profile** (claude-swap, CCSwitcher).
  - Running accounts side by side already removes the need, and swapping Keychain tokens is fragile.
- **Checkpoints, custom agents, worktree management** (opcode, ccmanager).
  - Claude Code and Claude Desktop already do these. They'd duplicate the tools you run.
- **API-cost dashboards** (ccusage-style).
  - Subscription accounts don't pay per token, so dollar figures mislead.
  - Limits and pace (items 1–4) answer the real question.

## Suggested next batch

Items **1, 2, 3 and 5** build on the limits feature that just shipped and are each small: alerts, pace, menu bar icon, best account. Then **4** (history, seeded from Claude's own file) and **6** (session states). Together they turn the app from "shows limits" into "tells you which account to use and when".
