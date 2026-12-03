# Design decisions

The look the owner chose from rendered options, newest last. A rig's NOTES.md says how a choice is
built; this file says what was chosen and why.

| Date | Element | Chosen | The owner's reasons |
| --- | --- | --- | --- |
| 2026-11-30 | Tray and app icons | The bottom row of `rigs/icons`' grid: the theme's `-symbolic` icon in paper colour when it exists, else the colour icon through `oneink.frag` in "cut" mode | Clean white line art; the symbolic arrows and folder keep the set consistent. Rejected: the thin glyph row (loses detail at that size) and the grey filled tones (muddy beside outlines) |
| 2026-11-30 | Wallpaper as paper | The `pen` preset, not `wash` | Edges stay readable (the neon corridor, the illustration); wash goes muddy on the night photo. To fix before showing it: a bright picture almost vanishes by day, and a busy one turns to noise in both modes |
| 2026-11-30 | Toggle | A, the ink well: a pen ring that floods with paper when on (`rigs/controls`) | Reads instantly; the same idea as the volume drop |
| 2026-11-30 | Slider | A, a pen track with the value as a solid tapered stroke and a blot at its end | Continuous suits brightness and volume better than 10 % steps |
| 2026-11-30 | Buttons | Italic text buttons for most actions; paper blots for the key action, vermilion when destructive | Italic everywhere hides the real actions; blots everywhere get heavy |
| 2026-11-30 | List rows | A, hairline pen rules with a margin drop marking the selection; drop the rules if they feel busy once running | The drop echoes the workspace drop |
| 2026-11-30 | Wallpaper as paper | Pen v2 (`rigs/paper`, levelled per wallpaper by prep.py) | Clearly better: it fixes the blank pale sky and the bright church. Still to fix: a dark, busy forest at night comes out very dark |
| 2026-11-30 | Password field | Off the menu: plain, quiet bullets while typing; the ink only for a wrong password, where the dots run and fade | The run is the nicest idea of both options, and plain bullets won't flicker while someone types |
| 2026-11-30 | Busy mark | A, the nib circling | Drops can read as a leak |
| 2026-11-30 | Battery glyph | A, the pen-drawn cell with its level | The drop vessel looks too much like the volume teardrop; a battery must be recognised at 1:1 |
| 2026-11-30 | Charging | A, the bolt that writes in once | A drip animating over and over in a bar glanced at all day would annoy |
| 2026-11-30 | On AC, not charging | A, plug prongs on the same cell | Nothing extra; pause bars widen the glyph to 42 px for a rare state |
| 2026-11-30 | Low and critical battery | A: low shows only the level; critical turns the glyph vermilion. Optional ink: the run-dry animation only at 5 % and under | A warning must be seen without watching for movement; a glyph trembling all day at 18 % would drive you mad |
| 2026-11-30 | Wi-Fi off | A, struck through | The dotted arcs vanish at 1:1. Still to fix: tier 1 and "on, not connected" look too alike |
| 2026-11-30 | Workspace drops | C (`rigs/drops`): beads inside the stroke at rest, reserving 80 px instead of 122; the drops drip out near the pointer or after a switch, then fold back. Requirement: an urgent workspace stays visible (vermilion) while folded | Keeps the drop character without covering windows at rest. A is calmer but loses what makes it Ink's; B covering the tops of windows annoys the first time you edit near the edge |
| 2026-12-01 | Wallpaper pre-pass | Python stays: `prep.py` with PIL, numpy and scipy is a runtime dependency of the desktop | A shader-only version would lose the per-picture levels and the stray-mark removal that fixed the bright and busy pictures |
| 2026-12-01 | Workspaces and apps on the stroke | B (mock: beads only): beads for workspaces with windows, the active and urgent ones; a faint ⊕ after them; pointing unfolds all workspaces with their names; a bead's drop holds its apps, which drag to another bead or the ⊕; the tray becomes one mark. Replaces the apps row and one bead per workspace | The bar was crowded and showed each app two or three times (bead, app icon, tray icon), since the owner's apps live one per workspace. B looked best; the ⊕, the unfold and the drag answer "how do I reach a new workspace with the mouse" |
| 2026-12-02 | Screen use | Bar 12 px off the edge, its ends on the windows' edges, 11 px window margins; same on the rail and dock | Windows had 87% of the screen; now about 93%, with the bar and windows lined up |
| 2026-12-03 | Drops after a switch | None: a keybind switch drips nothing; drops come out only under the pointer, as the open drop's app icons | The owner found the small drops, a paper dot each, noise after every switch: they show nothing the beads don't |
