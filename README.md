# MacTimeLog

A simple time tracking tool for macOS, written in Swift/SwiftUI. It is a rewrite of the original
Python/PyObjC MacTimeLog. It runs natively on Apple Silicon (no Rosetta, no
Python 2, no py2app, no Growl) and keeps using the **same log file** as the original app, so your
history carries over.

## Build & run

Requires macOS 14+ and the Xcode Command Line Tools (full Xcode isn't needed).

```sh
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
  custom range, shown by Tasks, Projects or Slacking. **Export…** saves a plain-text report (named e.g. `2026-10.txt` for a month; see
  [docs/sample-report.txt](docs/sample-report.txt)), and
  **Copy as Text** puts one on the clipboard.
- Settings (⌘,): working day length, day boundary, entry-time display, menu-bar timer,
  reminders and projects.
- Reminders use native macOS notifications ("What are you working on?").
- Optional menu-bar timer that shows today's work time.
- Open the log in your default text editor (⌘L). Changes you make there are picked up
  automatically.
- **Sync to Jira** (⌘J, or "Sync to Jira…" in Reports) runs
  [gtimelog2jira](https://github.com/ProgrammersOfVilnius/gtimelog2jira) for a chosen period (see below).

## Emailing a report

**Reports › Email…** opens a draft in Apple Mail with the report as the body. Settings › Email
holds the recipients (e.g. `reports@example.com`), the sending account (e.g. `you@example.com`;
leave it empty to use Mail's default account) and the subject template (default
`Monthly report ({year}/{month})`). Year and month come from the report period. `{from}` and `{to}` are also available. Review the draft and click Send.

- The email must be **plain text** or the columns collapse. MacTimeLog creates an empty
  draft, chooses Format › Make Plain Text in Mail, and **pastes** the report into the body,
  then restores your clipboard. This needs MacTimeLog enabled in System Settings › Privacy &
  Security › **Accessibility**, because Mail's scripting can't switch formats directly.
- The report is pasted rather than set through Mail's `content` property, because Mail
  treats scripted content as "shared content". It then shows the text indented, adds a
  leading blank line, loses tabs, and can send it quoted with `> ` on every line.
- Without the permission (or if pasting fails) the empty draft is still created and the
  report is left on the clipboard. Press ⇧⌘T, click into the body and press ⌘V.
- On first use macOS asks to let MacTimeLog control Mail and System Events (Privacy &
  Security › Automation).

## Code signing and permissions

macOS keeps Accessibility and Automation permissions only for the same signing identity.
`scripts/build-app.sh` therefore signs with the local self-signed certificate
**MacTimeLog Local Signing** from your login keychain, so permissions survive rebuilds.

- If that certificate is missing, the script falls back to ad-hoc signing. You then have to
  grant permissions again after every rebuild: remove MacTimeLog under Accessibility and add
  it again.
- Override the identity with `SIGN_IDENTITY="Name" scripts/build-app.sh`, or use
  `SIGN_IDENTITY=-` for ad-hoc signing.
- To recreate the certificate on another Mac, make a self-signed certificate with the code
  signing extended key usage (for example with `openssl req -x509 …`, exported as .p12) and
  import it with `security import id.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign`.
- To remove it, delete "MacTimeLog Local Signing" (certificate and key) in Keychain Access.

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
docs/sample-report.txt    example of an exported report
scripts/build-app.sh      bundles, signs (local certificate or ad-hoc) and optionally installs the .app
```

## History and license

MacTimeLog was originally written in Python/PyObjC by Artem Yunusov (2008–2009). This Swift
version is a port of it and is distributed under the same license, the GNU GPL v2 (see
[LICENSE.txt](LICENSE.txt)). The last Python version is tagged `python-final` in git:
`git checkout python-final` to look at it.
