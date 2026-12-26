# Theming

This flake uses [oxocarbon](https://github.com/nyoom-engineering/oxocarbon.nvim)
throughout the terminal environment. `modules/lib/palette.nix` is the single
source of truth for every adapter except the static KDE `Oxocarbon.colors`
file; the Neovim plugin remains the canonical upstream palette.

## Palette

| Name       | Hex       | Role                          |
| ---------- | --------- | ----------------------------- |
| base00     | `#161616` | Terminal / editor background  |
| base01     | `#262626` | Subtle backgrounds, panels    |
| base02     | `#393939` | Selection, hover, borders     |
| base03     | `#525252` | Comments, muted text          |
| base04     | `#dde1e6` | Secondary foreground          |
| base05     | `#f2f4f8` | Primary foreground            |
| teal       | `#08bdba` | Primary accent, active states |
| cyan       | `#3ddbd9` | Secondary accent              |
| blue       | `#78a9ff` | Keywords, links, primary slot |
| pink       | `#ee5396` | Errors                        |
| lightpink  | `#ff7eb6` | Warnings, emphases            |
| green      | `#42be65` | Success, added diffs          |
| violet     | `#be95ff` | Types, info, non-normal modes |
| lightblue  | `#82cfff` | Numbers, subtle accents       |
| darkviolet | `#1c1a26` | UI bar background tint        |

`palette.nix` additionally defines adapter extras: `yellow`/`lightblue33`
(Alacritty), `coolGray`/`darkblue` (OpenCode).

## Adapters

- **Neovim** — `modules/home/nixvim/default.nix`:
  `colorschemes.oxocarbon.enable` via the `oxocarbon-nvim` vimPlugin; updates
  itself with the plugin.
- **Zellij** — `modules/home/zellij/config.nix`: `oxocarbonTheme` KDL built
  from the palette's `zellijRgb` triplets, injected via
  `programs.zellij.extraConfig` (semantic UI component theme, not the legacy
  terminal-color format). Mode indicator slots (from
  `text_unselected.emphasis_*` in `line.rs`): `emphasis_2` NORMAL → green,
  `emphasis_3` LOCKED → pink, `emphasis_0` all other modes → violet.
- **Alacritty** — `modules/home/alacritty/config.nix`: palette hex values.
- **OpenCode** — `modules/home/nixvim/default.nix`: `opencodeTheme` inherits
  the palette hex; `programs.opencode.themes` writes
  `~/.config/opencode/themes/oxocarbon.json`; `programs.opencode.cli.theme`
  selects oxocarbon and follows the terminal's light/dark mode. OpenCode 2
  converts the legacy theme format on load; see
  [NIXVIM.md](NIXVIM.md#opencode-2) for the mutable settings layers. Agent
  color cycle `[secondary, accent, success, warning, primary, error, info]`:
  build = green, plan = teal.
- **KDE Plasma** — `modules/home/kde-apps/config.nix` reads `palette.rgb`
  (`AccentColor` = lightblue — teal reads too vivid at Plasma accent scale),
  plus the static `modules/home/kde-apps/Oxocarbon.colors`, deployed to
  `~/.local/share/color-schemes/` and referenced as
  `colorScheme = "Oxocarbon"`.
- **Grafana** —
  `modules/nixos/monitoring-services/grafana/network-dashboards.nix` uses
  palette hex for dashboard colors.
- **Kate** — still `Breeze Dark`; no oxocarbon syntax-highlighting theme yet.

## Palette updates

1. `modules/lib/palette.nix` — Zellij, OpenCode, Alacritty, KDE accent, and
   Grafana all follow.
2. `modules/home/kde-apps/Oxocarbon.colors` (static RGB, manual).
3. This doc's table.
4. Neovim follows the plugin; realign `palette.nix` when the plugin palette
   changes.
