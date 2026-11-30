# Ink

A desktop for niri drawn as one ink on paper, built on Mantle. It grows from the shell in the film
repo (`<demo repo>`, branch `ink`), which is read-only from here. `SCOPE.md`
lists the features the owner picked; build nothing else without asking.

## Engine

- The installed `mantle` (0.16.2) is the engine. Its source and docs are at
  `../../mantle` (docs at 0.16.3): read them, never edit, build or commit there,
  never replace the installed binary. When the docs and the binary disagree, the binary wins; write
  the difference in the rig's or the shell's notes.
- An engine bug gets a minimal repro under `rigs/` and a line to the owner. Don't file issues.
- niri only for now, but no compositor hardcoding: read and act through Mantle's capabilities
  (`workspaces`, `windows`, ...). Anything niri-only goes behind one module.

## Map

| Path | Holds |
| --- | --- |
| `shell/` | The desktop: one Mantle config. `shell/lib/` holds the modules it requires |
| `rigs/` | Small configs that answer one question each, with a `NOTES.md` giving the answer |
| `tools/` | `nest.sh` (test beds) and the bed's `nest-inner.kdl` and `nest-bus.conf` |
| `build/` | Generated: screenshots, bed state. Never committed |

## Rules

- Test in a bed (`tools/nest.sh`), never on the real desktop unless the owner asks. The owner's own
  shell runs there: never stop, restart or `mantle stop` it.
- Stop every bed and unit you start; `tools/nest.sh list` is empty when you finish. Wrap `grim`,
  `niri msg` and `mantle` calls against a bed in `timeout`.
- Never call `mantle.lock:lock()`, except live with the owner.
- In a bed the system bus is real. Reading is fine; actions that change this machine (Wi-Fi,
  Bluetooth, volume, brightness, radios, updates, idle inhibitors, power) need the owner.
- Never run `dbus-run-session` without `--config-file=tools/nest-bus.conf`: a private bus with
  service activation started a second document portal, which killed the real one.
- A new shader runs first in a small panel with bounded loops, then full size. `mantle -c <cfg>
  check` compiles no GLSL; read `mantle -c <cfg> log` for compile errors.
- Heavy jobs on at most half the cores (10), ffmpeg included.
- Commit no image, video or audio files. Fonts are installed system fonts: P052 and JetBrainsMono
  Nerd Font Mono so far; name any new one in the notes.
- No git remote; never create or push to a GitHub repo.
- One commit per coherent change, its message saying what and why. Agents working in parallel
  don't commit; the lead reviews and commits.

## Checks

| Changed | Run |
| --- | --- |
| `shell/` | `mantle -c shell check`, then a bed: `tools/nest.sh start NAME`, `run NAME shell`, `grab` |
| A shader | A small panel in a bed, then full size; `mantle -c <cfg> log` |
| `tools/nest.sh` | `host-load`, `start`, `run`, `grab`, `stop`; then `list` is empty and `/run/user/1000/doc` is still mounted |
