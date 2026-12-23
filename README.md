# ElbowRoom

A tiny macOS menu bar app that shows how much disk space you have, how much more you could free, and frees it in one click. It only removes things that rebuild themselves or that hold no unsaved work.

<p align="center">
  <img src="docs/screenshots/hero.png" width="420" alt="ElbowRoom panel under its menu bar item, showing 88 GB free and 14 GB that can be freed">
</p>

- The number is your free space. It turns **red** when you drop below your warning level (30 GB by default).
- The badge is how much more ElbowRoom can free right now.
- Click it for a native glass panel with the details and a **Free Up** button.

## What the panel shows

<p align="center">
  <img src="docs/screenshots/overview.png" alt="Three panel states: checking what can be freed, cleaning with a progress bar, and the options view">
  <br><sub>Checking what can be freed · Cleaning, step by step · Options</sub>
</p>

- **Storage**: free space, a bar split into *used*, *can be freed* and *empty*, and a forecast such as "Filling about 12 GB a day, full in about 4 days", or "Losing 40 GB an hour, full around 3:10 AM" when it is going fast. Below it: what grew most in the last day.
- **Running hot**: shown only when something is off. Lists a system helper such as `fseventsd` or Spotlight's `mds_stores` using more than 1 GB, any other process using more than 4 GB, or anything above 90% CPU for 3 minutes. **Restart** restarts a stuck system helper (it asks for your password; macOS starts it again). **Quit…** asks one of your own processes to quit, after a confirmation. The menu bar shows "1 hot" while there is something.
- **Can be freed**: one row per kind of clutter, with its size and a one-line explanation. Click a row to include or skip it; ElbowRoom remembers your choice. Rows with nothing to clean are hidden. A row says when it grew a lot, or when it fills up again within a day of cleaning. Something in use, like Xcode builds during a build, is shown but left alone.
- **All project copies**: every git worktree, grouped by why it is kept: commits only on this Mac, private files, unsaved work, in use, or ready to remove. Click one to show it in Finder.
- **Worth a look**: folders over 1 GB that ElbowRoom only measures and never cleans, such as Xcode archives, tool caches still in use, and anything else that big in the temporary folder.
- **Free Up**: cleans the rows you have on, with a progress bar, a check mark per row, and a "Freed X GB" summary at the end.
- **Options**: warning level, open at login, notifications, automatic cleaning, the cleaning history, your coding projects folder, and an optional [Mole](https://github.com/tw93/Mole) deep clean.

## Alerts and automatic cleaning

| Stage | When | What happens |
|---|---|---|
| Filling fast | full within 12 hours at the current speed | a notification |
| Low | below your warning level | a notification, and the number turns red |
| Nearly full | below a third of your warning level, or full within 2 hours and under twice that level | a notification, and the safest rows are cleaned: Xcode builds, temporary builds, download caches and website builds, at most once an hour |

**Clean automatically** in Options has three settings. *Safest* (the default) does the above. *All rows* also cleans every row you have on when space is low, at most every 6 hours. *Off* never cleans by itself. A row you turned off is never cleaned automatically.

## What it cleans

| Row | What is removed | Why it is safe | Skipped when |
|---|---|---|---|
| App caches | Files in `~/Library/Caches` not changed in 7 days (Apple's own caches are left alone) | Apps rebuild caches | — |
| Old logs | Files in `~/Library/Logs` older than 7 days | Diagnostic records only | — |
| Download caches | npm, npx, Homebrew and pnpm caches | Downloaded again when needed | something is running from the npx cache |
| Xcode builds | `~/Library/Developer/Xcode/DerivedData` | Rebuilt on the next build. Archives are never touched | Xcode or a build is running |
| Temporary builds | Xcode and Swift build folders in `/private/tmp`, often left there by coding agents | Rebuilt on the next build | something inside is open, or it changed in the last 4 hours |
| iPhone simulators | Apps and data inside all simulators, plus simulators for OS versions you no longer have | The simulators stay and start fresh | a simulator is running |
| Website builds | `.next` build folders next to a `package.json`, in your projects and in GitHub Actions runner folders | Rebuilt on the next build | a process is running in that project (a dev server) |
| Packages in idle projects | `node_modules` in project copies (git worktrees) untouched for 7 days | `npm install` brings them back | something is running inside |
| Old project copies | Git worktrees with nothing left to keep (below) | All work is committed, and pushed or merged | see below |
| Unused tool caches | Folders in `~/.cache` that nothing read or wrote for 14 days | Tools download them again | it holds a sign-in token or key, or something is running inside |
| Finished Claude jobs (off by default) | Scratch folders of Claude Code background jobs that finished 3 or more days ago | No unpushed work or private files inside. Other scratch files are lost for good | the job is not done, or a git copy inside has work that is not pushed |
| Mole deep clean (optional) | Whatever `mo clean` removes | Mole's own safety rules | off unless you turn it on |

### Old project copies (git worktrees)

Coding agents such as Claude Code can create a git worktree per task, and each one can hold gigabytes of builds and packages. ElbowRoom removes a worktree only when **all** of these are true:

- every change is committed, and the work is on a remote branch or already in the default branch, squash merges included (it runs `git fetch` first)
- it holds no private file that git ignores, such as `.env.local` or a signing key, unless the main checkout has an identical copy
- no process is running inside it
- it has not changed in the last 4 hours
- no [Claude Code](https://claude.com/claude-code) conversation used it in the last 4 hours (read from `~/.claude/projects`, if you have it)
- it is not locked by a process that is still running

Only the extra working folder is removed. Branches and commits stay, and Claude Code keeps your conversation history.

## Permissions

ElbowRoom asks once whether it may send notifications, and for nothing else by default. It does not read folders macOS protects. Its only network access is `git fetch` in your projects, right before it removes old project copies, to confirm your commits are pushed. It collects no data.

- **Your projects folder**: picked by you in a standard Open dialog. If it is in Desktop or Documents, macOS may ask once.
- **Mole deep clean** (off by default): Mole reads other apps' data folders, so macOS may ask for access. With it on, *Worth a look* also measures Docker's data.

## Install

Needs macOS 26 (Tahoe) or later and the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/datasadeqist/ElbowRoom.git
cd ElbowRoom
make install      # builds ElbowRoom.app (Apple silicon and Intel) into ~/Applications and opens it
```

To start it when you log in, turn on **Open at login** in Options. It then appears under System Settings → General → Login Items.

`make` signs the app ad-hoc, which is all an app you build yourself needs. If you have a valid Apple Development certificate, `make install SIGN="Apple Development: Your Name (TEAMID)"` makes macOS remember the permissions you grant across rebuilds. Do not use a revoked certificate: macOS blocks apps signed with one as malware.

To remove it: `make uninstall`.

## How it works

- `Sources/ElbowRoom.swift`: the app (AppKit + SwiftUI).
- `Sources/Smart.swift`: the forecast, the stages and what grew.
- `Sources/cleanup.sh`: every cleanup step. `DRY=1` only measures and prints `@est <row> <KB>` lines, which the app shows as sizes.
- `Sources/sweep-worktrees.sh`: finds worktrees that are safe to remove. You can run it on its own:

  ```sh
  ROOT=~/Projects NO_FETCH=1 bash Sources/sweep-worktrees.sh          # preview
  ROOT=~/Projects bash Sources/sweep-worktrees.sh --apply             # remove
  ```

Every clean is added to `~/Library/Logs/ElbowRoom.log`, with the folders it removed. The last check is in `ElbowRoom-preview.log` next to it. Sizes over time are kept for two weeks in `~/Library/Application Support/ElbowRoom`, on your Mac only.

`make test` checks the forecast, and runs the cleanup scripts against throwaway projects in a temporary folder.

## Contributing

Issues and pull requests are welcome. ElbowRoom's rule is that it never deletes anything that cannot be rebuilt or downloaded again, or that holds work not yet committed and pushed. Please keep new cleanup steps to that rule, and make them skip anything that is in use.

## Acknowledgements

- [Mole](https://github.com/tw93/Mole) by [tw93](https://github.com/tw93): a disk cleaner for macOS whose cleanup categories inspired several of ElbowRoom's. When you turn on *Mole deep clean* in Options and have Mole installed, ElbowRoom runs its `mo clean` command. ElbowRoom does not include or change any Mole code and works fully without it. Mole is a separate project under the GPL-3.0 license, and ElbowRoom is not affiliated with it.

## License

MIT
