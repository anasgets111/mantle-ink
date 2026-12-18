# Ink

A desktop for niri drawn as one ink on paper, built on Mantle. `SCOPE.md` lists the features the
owner picked; build nothing else without asking.

## Engine

- The installed `mantle` (0.17 or later) is the engine. Its source and docs are in the Mantle
  repo, `../../mantle` from here: read them, never edit, build or commit there, never replace the
  installed binary. When the docs and the binary disagree, the binary wins; write the difference in
  `NOTES.md`.
- An engine bug gets a line to the owner. Don't file issues.
- niri only for now, but no compositor hardcoding: read and act through Mantle's capabilities
  (`workspaces`, `windows`, ...). Anything niri-only goes behind one module.

## Map

| Path | Holds |
| --- | --- |
| `shell.lua` and `*.lua` | The desktop: one Mantle config, run with `mantle -c .` |
| `lib/`, `cards/` | The modules it requires; one card per file under `cards/` |
| `shaders/`, `prep.py` | GLSL, and the wallpaper pre-pass `paper.lua` runs |
| `user`, `bed` | Links to the owner's `~/.config/ink` and a test settings dir. Gitignored |
| `build/` | Generated: dry-mode state. Never committed |

## Rules

- Never stop, restart or `mantle stop` the owner's running shell. Live tests only with the owner.
- Session features reach the real machine from any running Mantle:
  - Every running Mantle holds logind's "lock before sleep" delay inhibitor from its start. With a
    `lock` declared, any suspend locks first. The shell gates its lock behind `lock_screen` (off by
    default, never in a dry shell).
  - The first read of `mantle.polkit` registers Mantle as the authentication agent for the owner's
    session. Read it only in a session with the owner.
  - A shell that reads `mantle.bluetooth` registers BlueZ's pairing agent on the real machine.
  - An idle chain's lock and suspend act on the real machine. Build the chain with those actions
    stubbed; the real ones go live only with the owner.
- Never call `mantle.lock:lock()`, except live with the owner.
- Colours come from `lib/palette.lua`, as signals by role (paper, fill, body, pen, verm), so night
  paper is one switch. No colour literal anywhere else.
- Every call that changes this machine goes through `lib/act.lua` (`Act.run`). With `INK_DRY=1`
  those calls only log (`mantle -c <cfg> call dry`). `INK_USER_DIR` makes the shell read `bed`,
  never `user` (`userdir.lua`).
- A new feature lives in its own file (`cards/NAME.lua`, `NAME.lua`); `shell.lua`, `popups.lua` and
  `letters.lua` get only the hooks it needs, so builders in parallel rarely meet.
- A new shader runs first in a small panel with bounded loops, then full size. `mantle check`
  compiles no GLSL; read `mantle log` for compile errors.
- Heavy jobs on at most half the cores (10), ffmpeg included.
- Commit no image, video or audio files. Fonts are installed system fonts: P052 and JetBrainsMono
  Nerd Font Mono so far; name any new one in the notes.
- One commit per coherent change, its message saying what and why. Agents working in parallel
  don't commit; the lead reviews and commits.

## The live copy

If the owner runs Ink from this checkout, with `user` linked to `~/.config/ink`, the running shell
reloads on every `.lua` or `.frag` save under the checkout, so `main` is live. Either way, commit to
`main` only what passed `just` (`mantle check -c .`, then LuaLS: add no new problems).

`mantle check` is not enough on its own: one bad list key freezes a whole surface while every
command still exits 0. On a live copy, also check `mantle call world` shows no `error` or `rescue`
and `mantle log` shows nothing new.
