# MacTimeLog 2 (native)

A rewrite of MacTimeLog in Swift/SwiftUI. It runs natively on Apple Silicon (no Rosetta, no
Python 2, no py2app, no Growl) and keeps using the **same log file** as the original app, so your
history carries over.

## Build & run

Requires macOS 14+ and the Xcode Command Line Tools (full Xcode isn't needed).

```sh
cd MacTimeLogSwift
scripts/build-app.sh             # tests + release build → build/MacTimeLog.app
scripts/build-app.sh --install   # …and copy it to ~/Applications
scripts/build-app.sh --universal # arm64 + x86_64 binary
open build/MacTimeLog.app
```

During development: `swift build`, `swift test`, `swift run MacTimeLog`.

## How it works (same as before)

1. Press **Start** when you begin your working day.
2. Whenever you finish an activity, type what you did and press Return. The time since the
   previous entry is assigned to it.
3. End an entry with `**` to log it as slacking, or `***` to log it without counting it.
4. Work entries belong to the project selected in the popup next to the input.

A new working day begins at the "New working day starts at" time (06:00 by default).

## Features

- Main window: Spent, Slacking, Left, Current and Work till counters, today's entries, project
  picker, and an activity field with autocomplete and inline completion.
- Reports (⌘R): Today, Yesterday, This/Last Week, This/Last Month, Last 10/20/30 days or a
  custom range, shown by Tasks, Projects or Slacking. **Export…** saves a plain-text report in the `monthly report` format (named e.g. `2026-10.txt` for a month), and
  **Copy as Text** puts one on the clipboard.
- Settings (⌘,): working day length, day boundary, entry-time display, menu-bar timer,
  reminders and projects.
- Reminders use native macOS notifications ("What are you working on?").
- Optional menu-bar timer that shows today's work time.
- Open the log in your default text editor (⌘L). Changes you make there are picked up
  automatically.
- **Sync to Jira** (⌘J, or "Sync to Jira…" in Reports) runs
  [gtimelog2jira](../../gtimelog2jira) for a chosen period (see below).

## Emailing a report

**Reports › Email…** opens a draft in Apple Mail with the report as the body. Settings › Email
holds the recipient (`reports@example.com`), the sending account (`you@example.com`) and the subject
template `Monthly report ({year}/{month})`. Year and month come from the report
period. `{from}` and `{to}` are also available. Review the draft and click Send.

- The email must be **plain text** or the columns collapse. MacTimeLog creates the draft
  with the report and then chooses Format › Make Plain Text in Mail. (Inserting the text after
  the draft opens would make Mail send it quoted, with `> ` on every line.) Mail's scripting
  can't switch formats directly, so the app clicks the menu item, which needs MacTimeLog
  enabled in System Settings › Privacy & Security › **Accessibility**.
- Without that permission (or if the click fails) the draft is still created, with the text
  in it. The app then asks you to press ⇧⌘T in the draft yourself.
- On first use macOS asks to let MacTimeLog control Mail and System Events (Privacy &
  Security › Automation). Because the app is ad-hoc signed, macOS may forget these
  permissions after a rebuild. For Accessibility, remove MacTimeLog from the list and add it
  again.

## Jira sync (gtimelog2jira)

MacTimeLog runs the gtimelog2jira script; it doesn't talk to Jira itself. For "Last Month" it runs
the same command you'd type by hand:

```sh
~/gtimelog2jira/env/bin/python gtimelog2jira.py -c gtimelogrc --since 2026-10-01 --until 2026-11-01
```

- Set the Python, script and config paths in **Settings › Jira**. The defaults point to
  `~/gtimelog2jira`.
- In `gtimelogrc`, `timelog` must point to `~/Library/Application Support/MacTimeLog/log.txt`
  and `username` must be filled in.
- **Preview (Dry Run)** adds `--dry-run`, so nothing is sent. **Sync to Jira…** asks for
  confirmation first. The "To" date is inclusive; the app passes the next day as `--until`.
- If the password isn't in your Keychain yet, MacTimeLog asks for it and passes it to the
  script, which saves it in the Keychain. macOS may then ask whether Python can use the
  Keychain item: choose *Always Allow*.
- The script's output appears in the window. `ADD:` lines are green and `ERR:`/`Error:`
  lines are red.

## Data

Everything is in `~/Library/Application Support/MacTimeLog/`:

| File | Used by | Notes |
|---|---|---|
| `log.txt` | old + new | Shared, same format (`MM-dd-yyyy HH:mm   Project :: task`). |
| `user_prefs.ini` | old | Imported once on the new app's first launch. |
| `projects.json` | new | Project list. Created from the project names in the log. |
| `projects`, `slacking` | old | Durus databases. The new app ignores them and builds autocomplete from the log. |

Don't run the old and new apps at the same time, because both would append to the same log.

Set `MACTIMELOG_DATA_DIR=/some/folder` to run against a different data folder, for example to
test without touching your real log.

## Layout

```
Sources/MacTimeLogCore/   pure logic (log format, day session, statistics, reports, prefs) — unit tested
Sources/MacTimeLog/       SwiftUI/AppKit UI
Tests/                    Swift Testing tests (`swift test`)
Resources/                Info.plist, app icon
scripts/build-app.sh      bundles, ad-hoc signs and optionally installs the .app
```
