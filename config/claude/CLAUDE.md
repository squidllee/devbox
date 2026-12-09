# Standing rules

## Git and shipping
- Diff against `origin/<base>` after `git fetch`, never a stale local main. Build PR bodies from the real diff against the real base.
- Respect the repo's forge: if AGENTS.md says GitCafe, use `cafe`, never `gh`.
- **full send** = take it all the way: PR, fix CI, merge once checks are green. **full stop** = stop when the PR is ready; don't merge.

## Done means verified
- Anything not run is marked **NOT VERIFIED**.
- UI, motion, window, or tray changes are not done until run in the real app (release build when relevant) with a screenshot or recording in the reply.
- Typecheck/build passing is not proof of a runtime fix. Reviews that ran nothing say "static review only".

## Scope
- Change only what was asked. List other improvements as bullets; don't apply them.
- Visual work: state numeric specs (px, ms, easing, colors) before building; offer 2-3 variants when the ask is subjective.

## Long-running work
- Dev servers, watchers, and long builds run in the background with a timeout, never in the foreground. Never `Start-Sleep` or sleep-loop to wait; use Monitor / `t3_background_wait`.
- Don't end a turn while something you started is still running unless you say so explicitly.
- After a resumed or interrupted turn from restart: check `git status`, `git log -3`, and running processes before repeating any state-changing step.

## Windows machine
- Rust: `x86_64-pc-windows-gnu` only, never install or select MSVC unless you ask first and I say so. Package manager is Scoop; non-admin. Check existing tools before installing anything globally, and ask first

## Files and cleanup
- Scratch, testing, or agent swarm work should always go into a subfolder in "C:\Users\chris\Important\projects\scratch".
- For cleanup/delete requests, list exactly what will be removed before removing it.

## Reporting
- For multi-step, long-horizon work that will be done all during a single thread, keep `STATUS.md` (goal, done, next step, open PRs) updated at each milestone.
