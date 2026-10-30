# Private Wrapper Flake

`nixos-r6t` is the public reusable layer. A private wrapper flake owns real
hosts, hardware inventory, LAN/storage topology, Incus runtime state, and
runbooks.

Keep public:

- reusable NixOS/Home Manager modules
- reusable profiles under `modules/profiles/`
- generic packages, devshells, checks, and shared helpers
- upstream and eventually-online flake dependencies

Keep private:

- `hosts/`, containers, runtime profiles, seed files, and runbooks
- MACs, PCI/USB IDs, static leases, hostnames, storage UUIDs, and local paths
- SOPS/default secret paths and local agent instructions

Local wrapper input:

```nix
nixos-r6t.url = "git+file:///home/replace-me/git/nixos/nixos-r6t";
```

The private lock pins the public repo's commit. Deployment and local iteration
are separate:

```fish
nrs                      # committed private HEAD and its locked public revision
nrs -w                   # tracked working files in both checkouts (--working-tree)
nrs -w --print            # preview only; no build or activation
```

Neither mode updates lockfiles. Working-tree mode uses explicit temporary input
overrides; Nix's dirty-tree/unsaved-lock warnings are expected in that mode.
Untracked files must be added to Git before Nix can see them. Configure local
overrides with `mine.home.fish.workingTreeInputs`; the private wrapper supplies
the sibling public checkout.

Author and commit lock updates in dependency order:

1. Update, commit, and push the public flake and its lock.
2. Pull that public commit into the workspace containing the private wrapper.
3. Run `nix flake update --flake ~/git/nixos/nixos-r6t-private nixos-r6t`, then
   commit and push the private lock alongside any private code changes. Commit
   public changes first: a dirty Git input cannot be saved as a locked revision.
4. On deployment checkouts, run `mrpull` to receive both commits; do not run a
   second local `nix flake update`.

If a deployment checkout already regenerated either wrapper's `flake.lock`,
`mrpull` can recover the pull only when that unstaged lock is the repository's
sole change on `main` tracking `origin/main`. Other changes and pull failures are
left untouched for manual review.

The private wrapper must not add a direct upstream input. `nixos-r6t` owns and
re-exports those modules, packages, and integration files. Refresh upstream
inputs in the public flake first, then refresh the private wrapper's
`nixos-r6t` path input.

Use public profiles from `inputs.nixos-r6t.modules.nixos.*`, then add private
host files such as `./hosts/<host>/configuration.nix`.

Concrete `nixosConfigurations.<host>` belong in the private wrapper. Public-layer
changes and private host-composition changes are reviewed in their own repos.
