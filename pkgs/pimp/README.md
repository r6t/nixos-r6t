# pimp

Collision-safe import of camera-card media into a per-camera directory.
Never overwrites: new files are copied and verified, byte-identical files
are dropped from the card, and same-name/different-byte files get a `-N`
suffix before the extension. Card copies are deleted only after a verified
copy.

Camera detection samples up to 5 files' EXIF model and maps it to a
subdirectory via a `model<TAB>dirname` table. Priority: `--camera-map`,
`~/.config/pimp/cameras.tsv`, built-in table, then a numbered menu of the
directories under `--cameras-root`.

```fish
pimp                          # auto-detect card, preview, ask, move
pimp /run/media/r6t/SD/DCIM/100OLYMP   # explicit source
pimp --dry-run                # preview only
pimp --yes                    # skip the proceed prompt
pimp --no-verify              # skip cmp readback of copies
```

The `mine.home.pimp` home-manager module installs the package, renders the
camera map from its `cameras` option, and exports `camerasRoot`.
