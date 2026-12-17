# Ink

A desktop shell for [niri](https://github.com/YaLTeR/niri), drawn as one ink stroke on paper, built
on the [Mantle](https://github.com/anasgets111/mantle) Lua engine. Workspaces are beads on the
stroke; the launcher, notifications, media, Wi-Fi, Bluetooth and power open as ink cards.
`SCOPE.md` lists every feature, `DESIGN.md` the look.

## Run it

Needs Mantle 0.17 or later and niri. Fonts: P052 and JetBrainsMono Nerd Font Mono.

```sh
mantle -c shell
```

Settings live in `~/.config/ink/settings.lua`, optional. To use them, link the folder into the
config once: `ln -s ~/.config/ink shell/user`. The shell reloads on every save.

## Layout

| Path | Holds |
| --- | --- |
| `shell/` | The desktop: one Mantle config |
| `rigs/` | Small configs that each answer one question; most have a `NOTES.md` with the answer |
| `tools/` | `nest.sh` runs a nested niri as a test bed; `luals.sh` type-checks `shell/` |

`just` runs the gate: `mantle -c shell check` and lua-language-server. `ENGINE.md` lists the engine
behaviour Ink works around.

## License

[MIT](LICENSE).
