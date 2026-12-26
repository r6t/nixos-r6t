# Private Wrapper Flake

`nixos-r6t` is the public reusable layer; the private wrapper owns real hosts,
hardware inventory, LAN/storage topology, Incus runtime state, and runbooks.

- Public: reusable NixOS/Home Manager modules, `modules/profiles/`, generic
  packages, devshells, checks, and upstream flake dependencies.
- Private: `hosts/`, containers, runtime profiles, seed files, runbooks; MACs,
  PCI/USB IDs, static leases, hostnames, storage UUIDs, local paths; SOPS and
  secret paths; local agent instructions.

The wrapper consumes this repo through
`nixos-r6t.url = "git+file:///home/replace-me/git/nixos/nixos-r6t"`; the private
lock pins the public commit. The wrapper must not add direct upstream inputs:
`nixos-r6t` owns and re-exports them. Refresh upstream in the public flake
first, then the wrapper's `nixos-r6t` input.

Deployment vs. local iteration:

```fish
nrs                      # committed private HEAD and its locked public revision
nrs -w                   # tracked working files in both checkouts (--working-tree)
nrs -w --print           # preview only; no build or activation
```

Neither mode updates lockfiles. Working-tree mode uses temporary input overrides
configured via `mine.home.fish.workingTreeInputs`; dirty-tree warnings are
expected, and untracked files are invisible to Nix until added to Git.

Lock updates follow dependency order:

1. Update, commit, and push the public flake and its lock — a dirty Git input
   cannot be saved as a locked revision.
2. Pull that public commit into the workspace containing the private wrapper.
3. `nix flake update --flake ~/git/nixos/nixos-r6t-private nixos-r6t`, then
   commit and push the private lock with any private changes.
4. Deployment checkouts run `mrpull`, never a second local `nix flake update`.
   `mrpull` recovers a locally regenerated `flake.lock` only when that unstaged
   lock is the sole change on `main` tracking `origin/main`; anything else is
   left for manual review.

Compose hosts from public profiles in `inputs.nixos-r6t.modules.nixos.*` plus
private files such as `./hosts/<host>/configuration.nix`. Concrete
`nixosConfigurations.<host>` exist only in the wrapper; public and private
changes are reviewed in their own repos.
