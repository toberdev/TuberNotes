# The numbers

Every fixed number the pens draw with, for [behavior.md](behavior.md). Strokes already on
a page are drawn with these, so changing one is a new brush version.

## All versions, but for the rows that say 2 to 4

| | Value | What it is |
|---|---|---|
| `F₀` | 0.24 | ordinary force |
| `F₁` | 0.6 | a firm press. 2 to 4 |
| `A`, `B` | 0.6, 0.8 | how width follows light and firm force. 2 to 4 |
| `S_pen`, fountain | 0.5 | swing of the width at full sensitivity. 2 to 4 |
| `S_pen`, brush | 0.7 | the same. 2 to 4 |
| `Q` | 0.1 | share of the swing left at sensitivity 0. 2 to 4 |
| `E` | 0.15 | the flattest nib's edge, as a share of the width |
| the nib's angle | 45°, down to the right | the thinnest direction |
| `A₀` | 3 | places averaged by versions 1 and 2, the fewest by version 3, and the widths averaged by versions 2 to 4 |
| `D₁` | 0.2 | point: how close is too close |
| `L₁`, `L₂` | 2.4, 6 | fountain's tapers, in widths |
| `Y` | 0.9 | how thin sharpness 1 makes the tip: a tenth is left |
| `L₃`, `L₄` | 1, 2.8 | brush's tapers, in widths |
| `ρ_b` | 0.08 | the brush's tip, as a share of the width |
| `L_tap` | 1 | point: a shorter line is a tap |
| `H` | 64 | samples an estimated force is waited for. 2 to 4 |
| corner | over 90° | a turn that stays sharp. 2 to 4 |
| `Δ` | 0.75, 0.75, 0.6, 1 | point: spacing of the fountain, ball, brush and highlighter |
| `X` | 48 | most steps in a piece |
| `U`, least, most | 6, 10, 32 | sides of a disc |
| `I₁`, `I₂`, dashed | 3, 7 | widths: how long a dash is between its end centres, and from one's start to the next's |
| `I₁`, `I₂`, dotted | 0, 2 | the same |
| `I₀` | 0.25 | point: the least width a pattern is measured in |
| predictions drawn | 1 | of those the Pencil gives with each sample |

## Versions 1 and 2

| | Value | What it is |
|---|---|---|
| `c₀` at 10%, 100% | 8, 1 Hz | cutoff for a still pen |
| `β` at 10%, 100% | 0.29, 0.018 | Hz more for each point a second |

## Versions 3 and 4 only

| | Value | What it is |
|---|---|---|
| `N₁₀₀` | 16 | samples averaged at 100% |
| `Tₐ` | 1/120 s | time allowed for each sample averaged |
| `T₁` | 1/240 s | the Pencil's time between samples |
| `D₂` | 0.1 | point: closest two guide points come. Version 4 |
| `Z` | 3 | samples fewer at each step to the nib. Version 4 |

## Versions 1, 2 and 4: speed

| | Value | What it is |
|---|---|---|
| `T_v` | 0.04 s | how fast the filter's speed follows the pen's |
| `V_max` | 5000 | points a second; faster is taken for a wrong time |
| least speed | 0.001 | points a second, so version 4 never divides by nothing |

## Version 1 only

| | Fountain | Brush | What it is |
|---|---|---|---|
| `M` | 0.3 | 0.1 | width at no force, as a share of the width at full force |
| `G` | 2.2 | 2 | force is multiplied by this first |
| `C` | 0.75 | 1.3 | exponent on that |
| `J` | 0.35 | 0.25 | how fast width follows. The ball pen and highlighter need none: their width never changes |
| `K` | 0.25 | 0.6 | thinning with speed |

`P_min` is 0.05, the least the force part can be. `R` is 0.3, how fast the speed that
thins the line follows the pen's. `ε` is 0.0001.

## The pens as they come

The defaults and width presets are in behavior.md. They are read by the app and change no
old stroke.
