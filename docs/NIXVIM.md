# Neovim (nixvim)

`modules/home/nixvim/default.nix` is the source of truth; options live in
`modules/home/nixvim/options.nix`. Nix options plus small Lua snippets in
`extraConfigLua`; there is no separate `init.lua`.

## Contract

- Enable with `mine.home.nixvim.enable`.
- Shared editor behavior lives in the nixvim module; host-specific model
  endpoints, secrets, and OpenCode options live in host configs under
  `mine.home.nixvim.*`.
- Preserve standalone Home Manager compatibility: the module receives
  `isNixOS`; SOPS-backed secrets are NixOS-only.
- Prefer nixvim plugin options; use `extraPlugins` only for plugins nixvim does
  not expose or that need custom local handling.

## Main options

Under `mine.home.nixvim`:

- `enableSopsSecrets`: provisions editor/AI secrets on NixOS and loads them into
  fish session env.
- `enableHaMcp`: adds the Home Assistant server to Home Manager's shared MCP
  registry and OpenCode config.
- `opencode-llamacpp.enable` / `.baseURL` / `.models`: OpenAI-compatible
  OpenCode provider for llama-server, its `/v1` endpoint, and model aliases,
  picker names, optional limits, and per-model variants.

Model keys must match the server-reported alias or model id. Variant attrs go
into the OpenCode request body for per-request llama-server options such as Qwen
thinking mode.

## OpenCode 2

Home Manager writes declarative layers to
`~/.config/opencode/home-manager.json` and `home-manager-cli.json`, loaded via
`OPENCODE_CONFIG` and `OPENCODE_CLI_CONFIG_CONTENT`; OpenCode can still write
its own `opencode.json` and `cli.json`. The declarative theme takes precedence
over the UI selection. After activation, open a fresh login shell and restart
OpenCode.

- OpenCode Go is limited to zero-data-retention models (`goZdrGuardrail`);
  non-ZDR Go models are hidden from the picker.
- The internal tab strip is off — zellij tabs own session management.
  Completion and permission notifications are enabled for background tabs.

## MCP

`r6t-home-core` enables `mine.home.mcp-nixos` wherever it enables OpenCode: the
rolling upstream package registers under `programs.mcp.servers.nixos`, and
`programs.opencode.enableMcpIntegration` renders the client entry. It is a local
stdio process tied to the OpenCode session, not a service. When OpenCode runs
from the parent `~/git/nixos` workspace, pass an explicit `source` to the
`flake-inputs` action: `./nixos-r6t` or `./nixos-r6t-private`.

## Editing rules

- Add plugins in the existing grouped blocks; prefer explicit `.enable = false;`
  for intentionally disabled plugins.
- Do not allowlist unlicensed plugins with `allowUnfreePredicate`; if nixpkgs
  misses a real upstream license, fix nixpkgs' generated plugin metadata.
- Run `./format.fish` after changes; agents do not run builds or activations.
- Unlicensed plugins stay out: `git-conflict.nvim` (current replacements
  `gitsigns.nvim`/`vim-fugitive`; licensed candidates `diffview-nvim`,
  `conflict-marker-vim`, `mini.diff`) and the archived `zellij-nvim` (prefer
  `smart-splits.nvim`).

Related: [THEMING.md](THEMING.md) for the shared palette.
