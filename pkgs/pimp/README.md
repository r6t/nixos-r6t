# pimp

Collision-safe import of camera-card media into a per-camera directory.
Never overwrites: new files are copied and verified, byte-identical files
are dropped from the card, and same-name/different-byte files get a `-N`
suffix before the extension. Card copies are deleted only after a verified
copy. Reports per-file progress while importing; after a fully successful
run it unmounts (and, where the reader supports it, powers off) an
auto-detected card so it can be removed safely. Explicit-source runs leave
the source mounted.

Camera detection samples up to 5 files' EXIF model; the destination
subdirectory is named exactly like the model (e.g. `OM-1MarkII`). An
optional `model<TAB>dirname` table changes that mapping. Priority:
`--camera-map`, `~/.config/pimp/cameras.tsv`, then the identity default.
One camera body per card; a mixed card stops for review.

```fish
pimp                          # auto-detect card, preview, ask, move, eject
pimp /run/media/r6t/SD/DCIM/100OLYMP   # explicit source (not unmounted)
pimp --dry-run                # preview only
pimp --yes                    # skip the proceed prompt
pimp --no-verify              # skip cmp readback of copies
```

The `mine.home.pimp` home-manager module installs the package, renders the
camera map from its `cameras` option, and exports `camerasRoot`.
