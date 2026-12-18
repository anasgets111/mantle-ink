# Ink

A desktop shell for [niri](https://github.com/YaLTeR/niri), drawn as one ink stroke on paper, built
on the [Mantle](https://github.com/anasgets111/mantle) Lua engine. Workspaces are beads on the
stroke; the launcher, notifications, media, Wi-Fi, Bluetooth and power open as ink cards.
`SCOPE.md` lists every feature, `DESIGN.md` the look.

## Run it

Needs Mantle 0.17 or later and niri. Fonts: P052 and JetBrainsMono Nerd Font Mono.

```sh
mantle -c /path/to/mantle-ink
```

Settings live in `~/.config/ink/settings.lua`, optional. To use them, link the folder into the
config once: `ln -s ~/.config/ink user`. The shell reloads on every save.

`shell.lua` is the entry, `lib/` and `cards/` hold the modules it requires, `shaders/` its GLSL and
`prep.py` the wallpaper pre-pass. `just` runs the gate: `mantle check -c .` and lua-language-server.

## License

[MIT](LICENSE).
