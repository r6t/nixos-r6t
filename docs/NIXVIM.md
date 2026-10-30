# Neovim (nixvim)

`modules/home/nixvim/default.nix` is the source of truth. Options live in
`modules/home/nixvim/options.nix`. The config uses nixvim Nix options plus small
Lua snippets in `extraConfigLua`; there is no separate `init.lua`.

## Contract

- Enable with `mine.home.nixvim.enable`.
- Keep shared editor behavior in `modules/home/nixvim/default.nix`.
- Keep host-specific model endpoints, secrets, and OpenCode options in host
  configs under `mine.home.nixvim.*`.
- Preserve standalone Home Manager compatibility. The module receives
  `isNixOS`; SOPS-backed secrets are NixOS-only.
- Use nixvim plugin options when available. Use `extraPlugins` only when nixvim
  does not expose a plugin yet or a local plugin needs custom handling.

## Main Options

- `mine.home.nixvim.enableSopsSecrets`: provisions editor/AI secrets on NixOS and
  loads them into fish session env.
- `mine.home.nixvim.enableHaMcp`: adds the Home Assistant server to Home
  Manager's shared MCP registry and OpenCode config.
- `mine.home.nixvim.opencode-llamacpp.enable`: writes an OpenAI-compatible
  OpenCode provider for llama-server.
- `mine.home.nixvim.opencode-llamacpp.baseURL`: llama-server `/v1` endpoint.
- `mine.home.nixvim.opencode-llamacpp.models`: model aliases, picker names,
  optional limits, and per-model variants.

Model keys must match the server-reported alias or model id. Variant attrs are
sent in the OpenCode request body; use them for per-request llama-server options
such as Qwen thinking mode.

## Current Shape

- Theme: oxocarbon for Neovim and OpenCode 2 terminal settings.
- Packages: formatters, linters, media preview tools, `opencode`, and
  `tree-sitter`. Home Manager's `programs.opencode` module installs OpenCode.
- Extra plugins: `direnv-vim`, `oxocarbon-nvim`, `snacks-nvim`, and
  `nvim-lspconfig`.
- Keymaps include zellij-aware `<C-h/j/k/l>` navigation, diagnostics, LSP,
  telescope/snacks, and editing helpers.
- Treesitter grammar packages are taken from the configured treesitter package to
  avoid mixed-package warnings.

## OpenCode 2

Home Manager writes declarative layers to
`~/.config/opencode/home-manager.json` and `home-manager-cli.json`. They load
through `OPENCODE_CONFIG` and `OPENCODE_CLI_CONFIG_CONTENT`; OpenCode can write
its own `opencode.json` and `cli.json`. The declarative theme takes precedence
over the UI selection. After activation, open a fresh login shell and restart
OpenCode to load the environment.

OpenCode Go is limited to zero-data-retention models (`goZdrGuardrail` in the
nixvim module); non-ZDR Go models are hidden from the picker.

The internal tab strip is off — zellij tabs own session management.
Completion and permission notifications are enabled for background tabs.

## MCP

`r6t-home-core` enables `mine.home.mcp-nixos` wherever it enables OpenCode. The
module installs the rolling upstream package and registers it under
`programs.mcp.servers.nixos`; `programs.opencode.enableMcpIntegration` renders
the client-specific entry in the declarative OpenCode settings layer.

This is a local stdio process, not an always-on service. OpenCode starts it for
an active client session and stops it with that session. The server uses network
APIs for current package and option data, while flake-input and store inspection
use the local Nix installation.

When OpenCode is started from the parent `~/git/nixos` workspace, pass an
explicit `source` to the `flake-inputs` action: `./nixos-r6t` for the public
flake or `./nixos-r6t-private` for the private flake. Other Home Manager MCP
client integrations can consume the same `programs.mcp.servers` registry later.

## Editing Rules

- Add plugins in the existing grouped blocks in `default.nix`.
- Prefer explicit `.enable = false;` for intentionally disabled plugins.
- Do not allowlist unlicensed plugins with `allowUnfreePredicate`.
- If a plugin has a real upstream license but nixpkgs misses it, fix nixpkgs'
  generated plugin metadata instead.
- Run `./format.fish` after changes. Do not run builds or activations as an
  agent.

## Disabled Plugins

- `git-conflict.nvim`: disabled because upstream has no `LICENSE`; nixpkgs marks
  it unfree. Current replacements are `gitsigns.nvim`, `vim-fugitive`, and manual
  conflict-marker edits. Properly licensed candidates: `diffview-nvim`,
  `conflict-marker-vim`, or `mini.diff`.
- `zellij-nvim`: removed because upstream has no `LICENSE` and is archived. If a
  unified pane-navigation plugin is wanted later, prefer `smart-splits.nvim`.

## Related Docs

- Private LLM hosting notes: OpenCode and llama-server model context.
- `docs/THEMING.md`: shared palette and oxocarbon styling.
