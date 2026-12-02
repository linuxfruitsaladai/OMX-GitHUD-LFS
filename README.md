<p align="center">
  <img src="assets/githud-banner.png" alt="OMX-GitHUD-LFS pixel-art banner" width="100%" />
</p>

<h1 align="center">🥗⚡ OMX-GitHUD-LFS</h1>

<p align="center">
  <b>Your entire Git &amp; GitHub universe in one living, auto-expanding Bayer-dithered Omarchy HUD.</b><br />
  <sub>An animated bar widget &amp; service plugin (<code>linuxfruitsaladai.omx-githud-lfs</code>) for <a href="https://omarchy.org/">Omarchy</a> combining 5 Git/GitHub workflows, freshly tossed by <b>LinuxFruitSalad-HAZK</b>.</sub>
</p>

---

### 🧪 What's Inside (`cat ~/.config/omx-githud.toml`)

```toml
[recipe]
vibe      = "OMX-LockScreen-LFS 8x8 Bayer PixelField + etched OMX·GITHUD wordmark"
layout    = "Smooth vertical & horizontal auto-expansion (680px -> 1160px full matrix)"
diet      = "1px-per-cell Canvas backdrop + 0% CPU when panel closed or fullscreen"
engines   = ["GitHub Queues & Inbox", "Actions CI", "14d Traffic Board", "Local Git + LFS"]
themes    = "All 22+ Omarchy stock palettes + live Commons.Color & colors.toml sync"
```

---

## Showcase

### 1. Living Bayer Backdrop, Etched `OMX·GITHUD` & 53-Week Heatmap
Diagonal wave reveal across the 53-week contribution heatmap with breathing shimmer, interactive pointer glow, shockwave ripples, and the etched `OMX·GITHUD` wordmark.

![Overview HUD, Bayer PixelField, and animated 53-week heatmap](assets/demo-overview-heatmap.gif)

<table>
  <tr>
    <td align="center" width="50%">
      <img src="assets/demo-expand-tabs.gif" alt="Auto-expanding tabs across Overview, Actions CI, 14-day Traffic matrix, and Local Git + LFS inspector" width="100%" />
      <br />
      <sub><b>2. Auto-Expanding Tabs: Actions CI, Traffic &amp; Local Git</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/demo-themes.gif" alt="Live Omarchy theme palette synchronization across 22+ themes" width="100%" />
      <br />
      <sub><b>3. Live Sync Across 22+ Omarchy Themes</b></sub>
    </td>
  </tr>
</table>

<p align="center">
  <img src="preview.png" alt="OMX-GitHUD-LFS full panel preview" width="780" />
</p>

---

## How It Works

### 1. LinuxFruitSalad-HAZK PixelField & Living Heatmaps
- **Animated Bayer Backdrop (`HudPixelField.qml` & `PixelFieldModel.js`)**:
  - Renders a `1px`-per-cell `Canvas` (`gridCols × gridRows`) quantized against an `8×8` Bayer dithering matrix with wraparound `128×128` smoothed value noise, drifting ambient orb, interactive pointer glow, and `15×15` pixel-ring shockwave ripples on clicks and refreshes.
  - Dedicated `3×`-cell etched `OMX·GITHUD` pixel wordmark supporting `laseretch`, `beams`, `decrypt`, `middleout`, and `sweep` modes (click the wordmark to cycle modes).
- **Living Heatmaps (`AnimatedHeatmap.qml` & `TrafficTab.qml`)**:
  - **53-Week Contribution Heatmap**: Diagonal wave entrance reveal, subtle breathing shimmer wave across active squares, hover row/column crosshairs, neighbor halo glow, and live day badge.
  - **14-Day Traffic Heatmap Matrix**: Dual Views/Clones animated bar chart synchronized with per-repo 14-day heat strips — hovering any day highlights the exact column across the chart and every repository row simultaneously.
  - **Local Git Status Heat Strips**: Each local repo displays a live 6-cell heat signature (`staged`, `modified`, `untracked`, `ahead`, `behind`, `conflicts/error`).

### 2. Smooth Vertical & Horizontal Auto-Expansion
- Built on Omarchy's `Ui.KeyboardPanel` + animated `animWidth` (`Style.duration(230)` with `Style.easeOut`) and `drawnHeight`:
  - **Compact HUD** (`~740px`) for Overview & Queues.
  - **Auto-Wide Matrix** (`~860px–980px`) when switching to `Traffic`, `Actions`, or selecting a repo in `Local Git` to reveal the split Action/Merge/LFS Inspector drawer.
  - **Full Expand (`⤢ Expand` / `Ctrl+E`)** expands both horizontally and vertically up to screen bounds (`availableCardWidth` × `availableCardHeight`) to show all repositories and metrics at once.

### 3. Five Combined Engines in One Plugin
| Tab | Capabilities |
|---|---|
| **Overview** | Weekly velocity cards (commits, PRs merged, reviews, closed), animated 53-week contribution heatmap, streaks, active GitHub repos |
| **Queues** | Attention items, Assigned/Filed issues, My PRs (with merge-readiness pills & `Ready` filter), Reviews, Projects v2, Inbox (`Mark Read` / `Done`), Global Search (`Ctrl+K`, `owner/repo#123`) |
| **Actions** | Live GitHub Actions CI via conditional `If-None-Match` ETag polling (`gh api`), pulsing phase dots, animated segmented job progress bars, expandable job/step details, `Mine / All` filter, Watch rules, and stdin D-Bus desktop notifications (`backend/notify.pl`) |
| **Traffic** | 14-day Views, Clones, `▲/▼ %` trend deltas, top referrers, offline HTML report export (`~/gh-traffic/exports/`), and unauthenticated Public User light mode |
| **Local Git** | Multi-root local repo discovery, debounced `inotify` watcher (`backend/fs_watch.py`), untrusted config isolation (`GIT_CONFIG_COUNT`), per-repo Git LFS detection & trust toggles, `Pull All` batch runner, inline Commit/Push/Pull/Fetch/Merge/Abort/Add Remote, multi-forge web links (GitHub, GitLab, Codeberg/Gitea/Forgejo, Bitbucket), and `lazygit` / terminal / file manager launchers |

### 4. Security & Performance Hygiene
- **Zero second Quickshell process**: Runs entirely inside `omarchy-shell` as a capability-scoped `bar-widget` + `service` plugin using `PluginBarApi` / `PluginShellApi`, `import qs.Commons as Commons`, and `root.bar.barForeground` / `Style.*` tokens (transparent-bar safe in Omarchy 4.6+).
- **Full-sleep idle behavior**: Bar status animations stop automatically when `underFullscreen`, `barHidden`, or `sessionLocked` is active; the panel `HudPixelField` and heatmap timers stop immediately when closed (`Style.reduceMotion` respected everywhere).
- **Untrusted data & repo isolation**: All QML `Text` elements use `Text.PlainText` with markup sanitization for shared tooltip/notification sinks; `local_git.py` disables `core.fsmonitor`, `core.hooksPath`, signature checks, and `filter.*` drivers via `GIT_CONFIG_COUNT` on untrusted repositories; `notify.pl` reads JSON over stdin and `gh` receives `GH_REPO` via environment variables so private repo names never appear on `/proc/<pid>/cmdline`.

---

## File Overview

| File | Purpose |
|---|---|
| `manifest.json` | Omarchy plugin manifest (`linuxfruitsaladai.omx-githud-lfs`, `bar-widget` + `service`) |
| `BarWidget.qml` | Bar button (`Ui.BarIconButton`), live pulsing badge dot, IPC (`open`/`close`/`toggle`/`refresh`), and auto-expanding `Ui.KeyboardPanel` |
| `Service.qml` | Single shared background coordinator across monitors (`Hub.js`) |
| `HudPanel.qml` | Main HUD shell, sliding tab bar, animated transitions, and auto-expand sizing |
| `HudPixelField.qml`, `PixelFieldModel.js` | Bayer-dithered PixelField backdrop, shockwaves, 22+ theme palettes, etched wordmark |
| `AnimatedHeatmap.qml` | Living 53-week GitHub contribution heatmap renderer |
| `OverviewTab.qml`, `QueuesTab.qml`, `ActionsTab.qml`, `TrafficTab.qml`, `LocalGitTab.qml`, `SettingsDrawer.qml` | Modular animated HUD views and account/HUD settings drawer |
| `Model.js`, `Hub.js` | Pure JS domain models, validation/sanitization helpers, and multi-bar service registry |
| `backend/` | `github_core.py`, `traffic_board.py`, `local_git.py`, `fs_watch.py`, `identity.sh`, `account.sh`, `notify.pl` |
| `i18n/en.json` | `Commons.Translations` English catalog |
| `tests/` | Node (`test_model.mjs`) and Python (`test_backends.py`) unit tests |

---

## Installation & Usage

### Install via Omarchy CLI
```bash
omarchy plugin add https://github.com/linuxfruitsaladai/OMX-GitHUD-LFS.git --enable
```

### Local Development Install
```bash
omarchy plugin add . --enable
omarchy bar put linuxfruitsaladai.omx-githud-lfs --section right
```

### Keyboard Shortcuts & Bar Actions
| Input | Action |
|---|---|
| Left-click bar icon | Open / close HUD (`omarchy-shell linuxfruitsaladai.omx-githud-lfs toggle`) |
| Middle-click bar icon | Refresh GitHub, Actions, and Local Git |
| Right-click bar icon | Open `github.com/notifications` |
| `Alt+1..5` | Switch between Overview, Queues, Actions, Traffic, Local Git |
| `Ctrl+E` | Toggle full horizontal & vertical expansion (`⤢ Expand`) |
| `Ctrl+R` | Refresh active tab |
| `Ctrl+K` | Jump to global GitHub Search |
| `Esc` | Close Settings drawer or HUD |

---

## Safe Removal

```bash
omarchy plugin remove linuxfruitsaladai.omx-githud-lfs
```

Your local Git repositories, global `~/.gitconfig`, `gh` CLI authentication, `~/.local/state/omarchy/gh-actions/`, and `~/gh-traffic/` exports are preserved unless removed manually.

---

## Dependencies & License

- **Required**: Omarchy Quattro shell (`omarchy-shell` 4.5 / 4.6+), `python3`, `git`, `perl` (all standard on Omarchy).
- **Optional**:
  - [GitHub CLI](https://cli.github.com/) (`gh`, signed in via `gh auth login`) — enables Overview, Queues, Inbox, Actions CI, and Traffic fallback.
  - Fine-grained GitHub PAT (`Administration: Read`) in `~/.config/gh-traffic/token` — optional dedicated token for 14-day Traffic stats.
  - `lazygit` — used by the Local Git `Lazygit` launcher button.
- **License**: [MIT](LICENSE)

---

## Credits

Combines and unifies ideas and workflows from five Omarchy community plugins:
- [`joshuagemvicente/omarchy-plugin-github`](https://github.com/joshuagemvicente/omarchy-plugin-github)
- [`foamrider/foamy-github`](https://github.com/foamrider/foamy-github)
- [`bselleslagh/omarchy-gh-actions`](https://github.com/bselleslagh/omarchy-gh-actions)
- [`HANCORE-linux/GitHub-Traffic-Board`](https://github.com/HANCORE-linux/GitHub-Traffic-Board)
- [`GrendelRTG/omarchy-git-tracker`](https://github.com/GrendelRTG/omarchy-git-tracker)

<p align="center">
  <sub>Freshly tossed by <strong>LinuxFruitSalad-HAZK</strong> · Built on Omarchy 🐧🥗</sub>
</p>
