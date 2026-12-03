---
name: inkling-instabox-verify
description: Run inkling's verify-inkling UI verification on an instabox Linux box instead of this Windows machine, so the build and Electron app use the box's CPU and memory and never take the user's screen. Use whenever the verify-inkling skill applies (driving the app to prove or break a UI change) and `instabox whoami` succeeds. Personal setup; not part of the inkling repo.
---

# inkling-instabox-verify

The repo's `verify-inkling` skill (in the worktree's `.claude/skills/verify-inkling/`) stays the guide for what to drive and what counts as proof. This skill changes where it runs: every `instance.ts` command runs on an instabox box and its evidence is copied back to this worktree. Read `verify-inkling/SKILL.md` and its `features/` first, then use `$R run` wherever it says `$I`.

Run locally instead for `launch --installer`, for behavior that only exists on Windows (paths, window chrome, the Windows shell), for a pixel-exact Windows rendering claim, or when `instabox whoami` fails.

## Commands

Run from inside the inkling worktree:

```sh
R="bun ~/.claude/skills/inkling-instabox-verify/scripts/remote.ts"
$R up                      # once per session: creates the box if needed, pins Bun and agent-desktop, starts its desktop, syncs
$R run launch              # syncs the worktree first (uncommitted edits included), then builds and launches on the box
$R run doctor
$R run ref button "Save to library"
$R run ad click '@<snapshot>:e<N>'
$R run shot 01-before      # PNG copied back to <worktree>/.artifacts/verify-inkling/<run>/
$R run db "SELECT ..."
$R run cleanup             # stops the app on the box and pulls the run's evidence and logs
$R down --rm               # when the work is finished: cleanup, then delete this worktree's copy on the box
```

- The box is `inkling-verify` (`INKLING_VERIFY_BOX` names another). Each worktree gets its own `/data/workspace/<worktree-name>` on it, so several worktrees can verify at once.
- The box pauses itself after 30 idle minutes and wakes on the next command. The worktree's settle action does not touch the box, so finish with `$R down --rm`.
- Paths under `.artifacts/` in command output are local. `.dev` paths are on the box.
- The UI-change rule in the repo's AGENTS.md is satisfied by a run here: name the box run in the report and attach the pulled screenshots.

## How it works

- `sync` sends `git ls-files -co --exclude-standard` as a tarball, deletes files the previous sync wrote that are now gone, and runs `bun install` only when `bun.lock` changed.
- After syncing, it applies `scripts/instance.linux.patch` to the box's copy of `instance.ts`. The patch is skipped when the repo already has the Linux support (it checks for `--force-renderer-accessibility`). If it stops applying because `instance.ts` changed on main, `sync` fails: regenerate the patch against the new file.
- On Windows, `instabox` is a `.cmd` shim that refuses arguments containing cmd.exe metacharacters, so every box-side script goes over stdin to `bash -l -s`.
- The box desktop is started with `printf 'start\n1600x1000\n\n' | instabox-desktop`. That helper reads its action from stdin, and arguments are ignored.

## What the Linux patch changes, and why

- `--force-renderer-accessibility` on launch: Linux Chromium builds no AT-SPI tree unless a screen reader is announced.
- The agent-desktop state dir is created `0700`: agent-desktop refuses one that group or others can read.
- `list-windows --app electron`: unfiltered, it fails outright on Xfce's window manager (`native_window_unproven`).
- `ad press` and `ad set-value` go through `xdotool` keystrokes to our raised window. agent-desktop 1.1.0's own Linux key input segfaults Electron's main process every time, and Chromium's rich-text fields have no SetValue. `set-value` clicks the field, selects all and types, so the proof should say "typed".
- `shot` raises our window first, because an X11 capture shows whatever covers it.
- The receiver port for `capture` comes from `ss` instead of PowerShell.
- `tree` and the ready check snapshot to depth 25: Linux nests cards around depth 17, past the default 10.
- `ref group` and `ref menubutton` fall back to `article` and `button` when nothing matches, because Linux AT-SPI gives cards and some popup buttons those roles. Recipes keep their Windows role names.
- `ad click`, `ad expand` and `ad right-click` fall back to a real `xdotool` click at the element's centre when agent-desktop refuses without delivering anything (`POLICY_DENIED` / `ACTION_NOT_SUPPORTED`). That happens for menu items and the `Add` menubutton. A refusal that may have delivered is reported as it is and never repeated.
- `tree --surface menu` reads the main window: Linux lists an open menu in the window tree, not as a menu surface.
- `dialog` is a Linux-only command (see below).

## Driving differences from Windows

Recipes in `verify-inkling/features/` run as written, except:

- **Confirm dialogs** (deleting a populated Space, delete forever, discard, update install) are in-app since Nov 2026: an `alertdialog` in the main tree, driven with `ref button '<label>'` like any control. The `dialog` helper is still there for native GTK dialogs (the screenshot screen picker).
- `ad click` on the `Add` menubutton reports `ACTION_FAILED` "popup was not observed", but the menu did open. Read `tree` before acting again.
- Radio state reads `checked`, not `selected`.
- Reachable here but not on Windows: card right-click (`ad right-click` on the card's ref opens `Item actions`), the `/` shortcut (`ad press slash`), and paste (`ad clipboard-set "<text>"`, then `ad press ctrl+v --window-id '{window}'`, which saves a note with `captureSource` `clipboard`). Say they were driven on Linux.
- Link capture enriches in about 0.5 s on the box, so the "title is the domain first" state of capture-link is usually gone by the first `db` read.
- Fonts, text rendering and scrollbars are Linux's.

## Coverage

Driven on agent-browser (Debian 13, Xfce, X11), Nov 2026: every feature file except the Windows-only `installer`. That includes capture-note, edit-note, capture-quote, capture-link, capture-deep-link, capture-extension, search, spaces (including the delete confirm), archive-restore and tags, plus card right-click, `/` and paste. No Electron crash after the press fix.

Open questions:
- In one run, after `Move up` or `Rename` was chosen with Return from a Space's menu, the view moved into that Space. It has not been compared with Windows, so it is not yet known whether this is the app's behavior or a Linux key artifact.
- Twin cards with the same name (a restored seed copy next to its original) are refused as `AMBIGUOUS_TARGET`, on Windows too. The tags recipe then edits whichever copy opened, so check `db` on both ids.
