# auto-rename-screenshots

Your Mac takes a screenshot → it gets renamed automatically from `Screenshot 2026-05-28 at 9.41.02 AM.png` to something like `coinbase_portfolio.png`, based on **what's actually in the image**.

Powered by Apple Intelligence — defaults to Apple's own models (on-device or Private Cloud Compute), so your screenshots are never sent to OpenAI unless you opt in. Optionally routes to ChatGPT for even sharper names.

```
Screenshot 2026-05-28 at 9.41.02 AM.png   →   coinbase_portfolio.png
Screenshot 2026-05-28 at 9.43.17 AM.png   →   github_pull_request_diff.png
Screenshot 2026-05-28 at 9.55.02 AM.png   →   amazon_checkout_cart.png
```

---

## Requirements

- **macOS 15.1 or later** with **Apple Intelligence enabled** (System Settings → Apple Intelligence & Siri). The AI naming step needs this.
- That's it. No Python, no Homebrew, no dependencies for end users.

## Install

```bash
git clone https://github.com/wiziswiz/auto-rename-screenshots.git
cd auto-rename-screenshots
./install.sh
```

The installer:
1. Finds where your screenshots are saved (it doesn't assume the Desktop).
2. Detects whether that folder is **iCloud-synced** and picks the trigger that actually works there (see below).
3. Imports the shortcut (signs it locally — no pre-built binary is shipped).
4. Walks you through the one or two manual steps macOS requires (those can't be scripted).

Force a specific trigger if you want:

```bash
./install.sh --watcher   # always-reliable launchd watcher (needs Full Disk Access)
./install.sh --folder    # native Folder automation (no Full Disk Access; not for iCloud folders)
./install.sh --uninstall # remove everything it installed
```

### Required one-time steps (the installer reminds you, but here they are up front)

1. **Allow Running Scripts** — Shortcuts.app → Settings (⌘,) → **Advanced** → turn it on. Without this the rename step silently does nothing.
2. **Watcher mode only — Full Disk Access** — add `~/Applications/ScreenshotRenamer.app` in System Settings → Privacy & Security → Full Disk Access and toggle it on.
3. **Folder-automation mode only** — finish creating the automation in Shortcuts → Automation (the installer prints the exact fields).

## Why two trigger modes?

macOS's built-in **Folder automation** is the simplest trigger, but it's **unreliable on iCloud-synced folders** (if you have "Desktop & Documents Folders" syncing to iCloud, file-added events frequently never fire). So:

| Your screenshot folder | Trigger used | Extra setup |
|---|---|---|
| **Not** iCloud-synced | Native Folder automation | none |
| iCloud-synced (e.g. iCloud Desktop) | `launchd` watcher in a tiny app bundle | grant Full Disk Access once |

The installer picks automatically; `--watcher` works in both cases if you'd rather have one reliable path.

## How it works

1. A new screenshot lands in your folder.
2. The trigger runs the **Rename Screenshots** shortcut on that file.
3. The shortcut: skips anything not named `Screenshot…`, skips folders, asks the AI model for a 2–4 word `snake_case` description of the image, sanitizes it, and renames the file **in place** (same folder). It never overwrites — on a name clash it appends ` 2`, ` 3`, etc.

The shortcut renames whatever path it's handed, so it carries **no hardcoded paths** and is safe to share.

## Privacy

- **Default: stays within Apple.** The model is Apple Intelligence — handled on-device, or on Apple's **Private Cloud Compute** for harder requests. PCC processes the image on Apple servers under Apple's privacy guarantees (not stored, not used for training); it is **never sent to OpenAI** unless you opt into ChatGPT below.
- **Optional: ChatGPT** for sharper names. Open the shortcut → **Use Model** action → choose **ChatGPT**. This requires the ChatGPT extension (System Settings → Apple Intelligence & Siri; **18+** and region-dependent) and **sends each screenshot to OpenAI**. Your call.

## Troubleshooting

- **Nothing happens after a screenshot.**
  - *Allow scripts:* Shortcuts.app → Settings → Advanced → turn on **Allow Running Scripts**.
  - *Watcher mode — Full Disk Access:* System Settings → Privacy & Security → Full Disk Access → add **ScreenshotRenamer.app** (`~/Applications/ScreenshotRenamer.app`) and toggle it on. System binaries like `/bin/zsh` won't appear here — that's why the watcher runs inside an app bundle.
  - *Folder-automation mode:* open Shortcuts → Automation → confirm the automation's **enable toggle is on**, it's set to **Run Immediately**, and the **Run Shortcut** action points at *Rename Screenshots*. If it still won't fire, run `./install.sh --watcher`.
- **ChatGPT is greyed out** in Settings: it's an account-level gate — the Apple Account must be **18+** and in a supported **region**. Not a bug in this tool.
- **Names are too generic:** switch the model to ChatGPT (see Privacy), or edit the prompt in the shortcut's **Use Model** action.
- **Check the logs (watcher mode):** `~/Library/Logs/ScreenshotRenamer/watcher.log`.

## Non-English macOS

macOS localizes the screenshot filename prefix (e.g. German `Bildschirmfoto`, French `Capture d'écran`). This tool filters on the English `Screenshot`. If your system isn't English, set `PREFIX` near the top of `install.sh` to your localized word **and** edit the shortcut's "If … begins with Screenshot" condition to match.

## Uninstall

```bash
./install.sh --uninstall
```

Then, if you like, delete the **Rename Screenshots** shortcut and any Folder automation in Shortcuts.app, and remove the Full Disk Access entry.

## A note on trust

This installs a shortcut that runs a small shell script, plus (in watcher mode) a `launchd` agent. **Read `install.sh`, `rename-screenshots.xml`, and `templates/` before running** — everything is plain text and commented. Nothing phones home; the only network call is the AI model you choose (Apple's, or ChatGPT if you opt in).

## License

MIT — see [LICENSE](LICENSE).
