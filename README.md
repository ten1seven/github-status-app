# GitHub Status

**[Download the latest release](https://github.com/ten1seven/github-status-app/releases/latest/download/GitHubStatus.zip)** · [Website](https://ten1seven.github.io/github-status-app/)

An unofficial macOS menu bar app for keeping an eye on GitHub, built the same way as Claude Usage, Vercel Status and Meili Status.

- **Menu bar mark and gauge**: GitHub's mark, plus a gauge you choose in Settings: this month's **Actions included compute** (gross compute against $12 on Free or $18 on Pro, or your own amount) or **Copilot premium requests** against your allowance (300 on Pro, 1,500 on Pro+). It can also show nothing. Next to it, optionally, the percentage and the number of pull requests waiting on your review. The mark gets a warning-triangle badge whenever GitHub has an open incident (including one it's still monitoring after a fix) or the gauge passes 100%, and it takes on a status colour: amber while GitHub monitors a fix, orange during an incident, red for a major outage or a gauge past 100%, blue during planned maintenance (no badge). When all is well it's a normal monochrome menu bar icon. Each colour has a light shade for dark menu bars and a deep shade for light ones (at least 3.9:1 contrast on its bar); the label follows the menu bar's own appearance, which can differ from the system's when the wallpaper is dark.

The dropdown, top to bottom:

- **Header**: your name and GitHub's overall status (click it for githubstatus.com). The status combines the page's overall indicator with its open incidents, since GitHub often reports "All Systems Operational" while an incident is still open: green when clear, yellow while it monitors a fix, orange during an incident, red for a major outage.
- **Incident banner**, only while something's wrong: each open incident with its stage and latest update, maintenance under way or starting within a day, and chips for degraded services.
- **Needs you**: chips for reviews waiting on you, failing checks on your PRs, PRs that need changes, merge conflicts, and watched repos whose default branch is red. Each chip jumps to the tab that lists it; with nothing waiting it says "All caught up".
- **Tabs** with counts (red when something in them is failing):
  - **Reviews**: PRs waiting on your review.
  - **My PRs**: your open PRs, with failing checks, conflicts and requested changes first.
  - **Actions**: your watched repositories, one row each with the default branch's health ("Lighthouse failing", "3 workflows passing"). Click a row for each workflow's latest run on the default branch and recent runs on any branch. Watch repos from "Watch a repository" or Settings (up to 12); polling drops to every 15 seconds while a run is queued or in progress.
- **PR rows** show the author's avatar, title, `repo #number`, the author (Reviews) or `head → base` (My PRs), age, one dot per check (failing first; hover for the list, click to open the first failure), a Draft / Conflicts / Changes / Approved pill, approvals, comments, and `+additions −deletions`. Click a row to open the PR.
- **Gauge row**: the menu bar gauge's metric with a tick for how far through the month we are; hover for the projection, click for GitHub's billing page.
- **Footer**: settings, GitHub, your notifications inbox, GraphQL rate limit left this hour, and when it last refreshed.

The layout borrows from PR and CI menu bar apps: tabs with counts (PullBar), a needs-attention summary and rate limit in the footer (PR Dashboard), per-check dots (PullBar), and a repo watchlist (Octocheck).

Also: macOS notifications, each optional: a run on a watched repo fails (or any run finishes), a new review request, a new GitHub incident. Clicking one opens it on GitHub. Launch at login.

- **Updates**: Sparkle checks the appcast on the website once a day and installs updates signed with the project's key. A banner in the menu says when one is waiting; Settings has Check for Updates… and the daily-check toggle.

SwiftUI `MenuBarExtra`, macOS 14+, universal (Apple silicon and Intel). The only dependency is [Sparkle](https://sparkle-project.org) for updates.

Not made by, endorsed by or affiliated with GitHub. Needs a GitHub personal access token.

## Install

Download `GitHubStatus.zip` from the [latest release](https://github.com/ten1seven/github-status-app/releases/latest), unzip it, drag GitHub Status to Applications and open it. It's signed with a Developer ID and notarized by Apple.

## Build and run

```bash
xcodegen generate
xcodebuild -project GitHubStatus.xcodeproj -scheme GitHubStatus -configuration Release -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Release/GitHubStatus.app
```

`scripts/package.sh` builds a Release copy into `dist/` and zips it, signed with the Apple Development certificate, for local installs. Signing uses the same certificate and team as the other status apps, so the Keychain keeps trusting the app across rebuilds. "Launch at login" points at the app on disk, so enable it from the copy in `/Applications`. Debug builds and copies run from DerivedData never update themselves.

## Releasing

`scripts/release.sh 1.0.1` bumps the version in `project.yml` (and commits it), builds a universal Release, signs it with Developer ID and hardened runtime (Sparkle's helpers inside out, then the app), notarizes and staples it, checks it with Gatekeeper, and signs the zip for Sparkle. It needs the Developer ID certificate, the `notarytool-profile` notary credential and the Sparkle key (keychain account `github-status`) on this Mac. `--dry-run` builds and signs the current version without notarizing or committing.

Then add an `<item>` to `docs/appcast.xml` with the printed `edSignature` and `length`, tag the version, upload `build/release/GitHubStatus.zip` to a GitHub release with that tag, and push `main`, in that order so the appcast never points at a missing zip. The website (`docs/`, on GitHub Pages) reads the newest version from the appcast and GitHub's live status from githubstatus.com. Its screenshots are `--snapshot` renders (below) saved as JPEGs in `docs/img/`; `swift scripts/render-og.swift` re-renders its social preview image.

The Sparkle private key lives only in this Mac's login keychain. Back it up (`generate_keys --account github-status -x key.txt`, from `build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin`) and keep it somewhere safe: without it, installed copies can't be updated.

## Setup

1. Open **Settings…** and click **Create Token…**. It opens GitHub's classic token page with `repo`, `read:org` and `user` pre-selected. `user` is only needed for the gauge; skip it if you set the gauge to Nothing.
2. Paste the token and **Save Token**. It's stored in the Keychain and used only for reads (REST GETs and one GraphQL query).
3. The most recently pushed repository is watched to start with. Add more from **Watch a repository** in the Actions tab, or type any `owner/repo` (or paste its URL) in Settings.

Fine-grained tokens also work: give them Actions, Pull requests and Metadata (read), plus the **Plan** account permission for the gauge. They only see one owner's repositories, so pull requests across several orgs need a classic token.

## Where the data comes from

| Data | Endpoint |
| --- | --- |
| Account | `GET /user` |
| Repositories | `GET /user/repos?sort=pushed&per_page=50` (every 10 minutes) |
| Repository, default branch | `GET /repos/{owner}/{repo}` (once per watched repo) |
| Runs | `GET /repos/{owner}/{repo}/actions/runs?branch={default}&per_page=30` per watched repo, plus `?per_page=8` for the expanded one |
| Pull requests | `POST /graphql`: `search` for `review-requested:@me` and `author:@me` (25 each) with branches, diff size, comments, latest reviews, per-check status, and `rateLimit` |
| Actions usage | `GET /users/{login}/settings/billing/usage/summary?year=&month=&product=actions` (every 15 minutes) |
| Copilot usage | `GET /users/{login}/settings/billing/premium_request/usage?year=&month=` (every 15 minutes) |
| Platform status | `GET https://www.githubstatus.com/api/v2/summary.json` |

### Limitations worth knowing

- **The gauge needs the enhanced billing platform.** The usage endpoints only answer for accounts on GitHub's enhanced billing, and the summary endpoint is in public preview, so fields may change. Every billing field is decoded as optional, so a schema change shows as zero rather than an error. Actions usage is the gross amount of items whose unit is minutes (storage is left out). Only personal billing is tracked; org billing needs org-admin access and isn't wired up.
- **Included amounts are configured, not fetched.** GitHub doesn't return your plan's included compute or premium request allowance, so the defaults come from GitHub's docs and are editable. The plan name is read from `/user` when the token has the `user` scope.
- **Billing is by UTC calendar month**, so "resets in" counts to midnight UTC on the 1st.
- **Review requests include team requests.** `review-requested:@me` matches reviews requested of any team you're on.

## Debug modes

```bash
# Render each tab, the menu bar labels and Settings with sample data, then exit
build/DerivedData/Build/Products/Debug/GitHubStatus.app/Contents/MacOS/GitHubStatus --snapshot /tmp/github-status-snapshots

# Render each tab from live data. Uses $GITHUB_STATUS_TOKEN if set (never stored), else the Keychain token
GITHUB_STATUS_TOKEN=$(gh auth token) build/DerivedData/Build/Products/Debug/GitHubStatus.app/Contents/MacOS/GitHubStatus --live-snapshot /tmp/github-status-live [owner/repo,owner/repo]
```

`--snapshot` also writes `menubar-tones.png`, every tone on a dark and a light menu bar. To preview a tone in the real menu bar, run the app with `GITHUB_STATUS_FORCE_TONE=maintenance|monitoring|degraded|major`; `GITHUB_STATUS_LOG_APPEARANCE=1` prints the appearance the menu bar label sees to stderr.

Snapshot modes use a scratch `UserDefaults` suite, so they never touch the app's real settings.

## Icons

The menu bar mark is `mark-github` from [Primer Octicons](https://github.com/primer/octicons) (MIT, © GitHub Inc.), stored as a vector template image in `GitHubStatus/Assets.xcassets/GitHubMark.imageset`.


The app icon is generated: `scripts/render-icon.swift` draws the 1024px artwork (dark tile, purple glow, white GitHub mark read from the asset catalog SVG, purple usage bar):

```bash
swiftc -O -o /tmp/render-icon scripts/render-icon.swift && /tmp/render-icon /tmp/icon-1024.png
```

then resize into `GitHubStatus/Assets.xcassets/AppIcon.appiconset/` at 16, 32, 64, 128, 256, 512 and 1024 pixels with `sips -z`.

## Project layout

```
project.yml                   xcodegen spec (generates GitHubStatus.xcodeproj)
scripts/package.sh            Builds and zips a Release app into dist/
scripts/release.sh            Developer ID build, notarization and Sparkle signature
scripts/render-og.swift       Draws the website's social preview image
docs/                         Website (GitHub Pages) and Sparkle appcast
scripts/render-icon.swift     Draws the app icon artwork
GitHubStatus/
  GitHubStatusApp.swift       App entry: MenuBarExtra + Settings scene, menu bar label
  Models/GitHubModels.swift   User, repo, workflow run, pull request, billing, gauge and message types
  Models/StatusPage.swift     githubstatus.com summary
  Services/GitHubAPI.swift    REST + GraphQL client, status page client
  Services/Keychain.swift     Token storage
  Services/Notifier.swift     Notification Center alerts
  Services/Updater.swift      Sparkle updates and the menu's update banner
  State/AppModel.swift        Observable state, polling, notifications, messages, launch at login
  State/Formatting.swift      Date, duration, currency and count formatting
  State/DebugModes.swift      --snapshot and --live-snapshot
  Views/CardTheme.swift       Shared dark card styling (same as the other status apps)
  Views/Gauges.swift          Menu bar image (mark, badge, gauge), status dots
  Views/MenuView.swift        Header, layout, footer
  Views/TopStrip.swift        Incident banner, needs-you chips, tab bar, gauge row
  Views/PullRequestList.swift Reviews and My PRs tabs: rows, check dots, avatars
  Views/WatchlistView.swift   Actions tab: repo rows, workflows, recent runs
  Views/SettingsView.swift    Token, watched repos, gauge, behavior
```
