# Ink

A desktop for niri drawn as one ink on paper, built on Mantle. `SCOPE.md` lists the features the
owner picked; build nothing else without asking.

## Engine

- The installed `mantle` (0.17 or later) is the engine. Its source and docs are in the Mantle
  repo, `../../mantle` from here: read them, never edit, build or commit there, never replace the
  installed binary. When the docs and the binary disagree, the binary wins; write
  the difference in the rig's or the shell's notes.
- An engine bug gets a minimal repro under `rigs/` and a line to the owner. Don't file issues.
- niri only for now, but no compositor hardcoding: read and act through Mantle's capabilities
  (`workspaces`, `windows`, ...). Anything niri-only goes behind one module.

## Map

| Path | Holds |
| --- | --- |
| `shell/` | The desktop: one Mantle config. `shell/lib/` holds the modules it requires |
| `rigs/` | Small configs that answer one question each; a new rig gets a `NOTES.md` with the answer |
| `tools/` | `nest.sh` (test beds) and the bed's `nest-inner.kdl` (`nest-inner-gaps11.kdl`: the owner's gap) and `nest-bus.conf`; `userbed.sh` (a bed's test settings directory); `luals.sh` (lua-language-server over `shell/` with Mantle's stubs, per `.luarc.json`) |
| `build/` | Generated: screenshots, bed state. Never committed |

## Rules

- Test in a bed (`tools/nest.sh`), never on the real desktop unless the owner asks. If the owner's
  desktop runs Ink from this checkout (below), never stop, restart or `mantle stop` it; only the
  lead does.
- Stop every bed and unit you start; `tools/nest.sh list` is empty when you finish. Wrap `grim`,
  `niri msg` and `mantle` calls against a bed in `timeout`.
- Never call `mantle.lock:lock()`, except live with the owner.
- Session features reach the real machine even from a bed:
  - Every running Mantle, a bed's included, holds logind's "lock before sleep" delay inhibitor
    from its start. With a `lock` declared, any suspend (a lid close, a power menu) locks first. The
    shell gates its lock behind `lock_screen` (off by default, never in a dry shell); it goes on
    only in a session with the owner.
  - The main checkout may link `shell/user` to the owner's `~/.config/ink`, gates included. So
    every bed that runs `shell` gets a test directory, and a worktree never gets the link:
    `tools/userbed.sh build/NAME/user`, then
    `NEST_SETENV="INK_DRY=1 INK_USER_DIR=/abs/build/NAME/user XDG_CACHE_HOME=/abs/build/NAME/cache"`;
    the shell then reads `shell/bed` and never `shell/user` (`shell/userdir.lua`).
  - The first read of `mantle.polkit` registers Mantle as the authentication agent for the owner's
    real session, taking prompts from the desktop's agent. Read it only in a session with the owner.
  - A shell that reads `mantle.bluetooth` registers BlueZ's pairing agent on the real machine,
    even from a bed. Run beds that read it briefly, and only while the owner's shell is Ink.
  - An idle chain's lock and suspend act on the real machine, and a bed's seat sits idle. Build the
    chain with those actions stubbed; the real ones go live only with the owner.
- Colours come from `shell/lib/palette.lua`, as signals by role (paper, fill, body, pen, verm), so
  night paper is one switch. No colour literal anywhere else in `shell/`.
- In a bed the system bus is real. Reading is fine; actions that change this machine (Wi-Fi,
  Bluetooth, volume, brightness, radios, updates, idle inhibitors, power) need the owner.
- `tools/nest.sh do` points D-Bus at the bed's own session bus while its shell runs, else at a dead
  address: a `notify-send` under it never reaches the real desktop.
- Every call that changes this machine goes through `shell/lib/act.lua` (`Act.run`). Run a shell
  in a bed with `NEST_SETENV=INK_DRY=1`, so those calls only log (`mantle -c <cfg> call dry`).
- A new feature lives in its own file (`shell/cards/NAME.lua`, `shell/NAME.lua`); `shell.lua`,
  `popups.lua` and `letters.lua` get only the hooks it needs, so builders in parallel rarely meet.
- Never run `dbus-run-session` without `--config-file=tools/nest-bus.conf`: a private bus with
  service activation started a second document portal, which killed the real one.
- A new shader runs first in a small panel with bounded loops, then full size. `mantle -c <cfg>
  check` compiles no GLSL; read `mantle -c <cfg> log` for compile errors.
- Heavy jobs on at most half the cores (10), ffmpeg included.
- Commit no image, video or audio files. Fonts are installed system fonts: P052 and JetBrainsMono
  Nerd Font Mono so far; name any new one in the notes.
- One commit per coherent change, its message saying what and why. Agents working in parallel
  don't commit; the lead reviews and commits.

## The live copy

If the owner runs Ink from this checkout, with `shell/user` linked to `~/.config/ink` (ignored),
the running shell reloads on every save, so `main` is live. Either way, commit to `main` only what
passed the list below.

Passing needs more than `mantle check`: one bad list key freezes a whole surface while every
command still exits 0 (`ENGINE.md`). Before each commit to `main`:

1. `mantle -c shell check`.
2. The new shell in a bed: `mantle -c <cfg> call world` shows no `error` and no `rescue`.
3. Flip a state (`mantle -c <cfg> set ...`) and see a grab change.
4. `mantle -c <cfg> log` shows nothing new beyond the known warnings.

Agents working in parallel on `shell/` each get a worktree on branch `NAME`. They run the main
checkout's `tools/nest.sh` by its absolute path from their own worktree: the bed state lives in the
main checkout's `build/nest`, and configs resolve from the current directory. The rig scripts find
it with `git rev-parse --git-common-dir`.

## Checks

| Changed | Run |
| --- | --- |
| `shell/` | `mantle -c shell check` and `tools/luals.sh` (add no new problems), then a bed: `tools/nest.sh start NAME`, `run NAME shell`, `grab` |
| A shader | A small panel in a bed, then full size; `mantle -c <cfg> log` |
| `tools/nest.sh` | `host-load`, `start`, `run`, `grab`, `stop`; then `list` is empty and `/run/user/1000/doc` is still mounted |
