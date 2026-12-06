#!/usr/bin/env fish
# pimp — photo import guard.
#
# Moves card media into a per-camera directory without ever overwriting:
#   - files absent at the destination are copied and verified
#   - files byte-identical to an existing one (including a prior -N rename)
#     are dropped from the card, so reruns are uneventful
#   - files whose name exists with different bytes get a -1/-2/... suffix
# Card copies are deleted only after a successful, verified copy.
#
# With no arguments, pimp finds the mounted camera card, reads the body from
# EXIF, and routes into a directory named exactly like the EXIF model
# (e.g. OM-1MarkII). One body per card is assumed; a mixed card stops for review.

set -g progname (basename (status filename))

# Optional overrides: EXIF model<TAB>subdir. By default the subdir IS the model.
set -g _pimp_builtin_map

set -g _pimp_media_ext \
    orf jpg jpeg mov mp4 avi mts png tif tiff dng rw2 nef cr2 cr3 arw raf

set -l dry_run 0
set -l auto_yes 0
set -l do_verify 1
set -l cameras_root "$PIMP_CAMERAS_ROOT"
set -l map_file ""
set -l auto_card 0

# --- helpers ----------------------------------------------------------------

function _pimp_usage
    echo "usage: $progname [source-dir] [--dry-run] [--yes] [--no-verify]"
    echo "                   [--camera-map FILE] [--cameras-root DIR] [--help]"
    echo
    echo "Move card media into a per-camera directory. Never overwrites."
    echo "  source-dir        card or media dir (auto-detected under /run/media)"
    echo "  --dry-run         print the plan and exit"
    echo "  --yes             skip the proceed prompt"
    echo "  --no-verify       skip cmp verification of copies"
    echo "  --camera-map FILE exif-model<TAB>subdir table (default: subdir = model)"
    echo "  --cameras-root D  camera subdirs root (else \$PIMP_CAMERAS_ROOT)"
end

function _pimp_is_media -a f
    set -l ext (string lower (string replace -- '.' '' (path extension "$f")))
    contains -- "$ext" $_pimp_media_ext
end

function _pimp_media_under -a dir
    find "$dir" -type f 2>/dev/null | while read -l f
        if _pimp_is_media "$f"
            echo "$f"
        end
    end
end

function _pimp_model_to_dir -a model
    for line in $map_entries
        set -l parts (string split \t "$line")
        if test (count $parts) -eq 2; and test "$parts[1]" = "$model"
            echo "$parts[2]"
            return 0
        end
    end
    # Identity default: the directory is named exactly like the EXIF model.
    echo "$model"
end

# --- CLI --------------------------------------------------------------------

argparse 'd/dry-run' 'y/yes' 'n/no-verify' 'camera-map=' 'cameras-root=' 'h/help' -- $argv
or begin
    _pimp_usage
    return 2
end
if set -q _flag_help
    _pimp_usage
    return 0
end
set -q _flag_dry_run; and set dry_run 1
set -q _flag_yes; and set auto_yes 1
set -q _flag_no_verify; and set do_verify 0
set -q _flag_camera_map; and set map_file $_flag_camera_map
set -q _flag_cameras_root; and set cameras_root $_flag_cameras_root
if test -n "$cameras_root"
    set cameras_root (string replace -r '/+$' '' "$cameras_root")
end

# --- camera map -------------------------------------------------------------

set -g map_entries
if test -n "$map_file"
    if not test -r "$map_file"
        echo "$progname: cannot read camera map '$map_file'" >&2
        return 2
    end
    set map_entries (string match -rv '^\s*(#|$)' <"$map_file")
else if test -r "$HOME/.config/pimp/cameras.tsv"
    set map_entries (string match -rv '^\s*(#|$)' <"$HOME/.config/pimp/cameras.tsv")
else
    set map_entries $_pimp_builtin_map
end

# --- source -----------------------------------------------------------------
# Either an explicit directory, or auto-detect a single mounted camera card.

set -l src_files
set -l card_label ""

if set -q argv[1]
    set -l source $argv[1]
    if not test -d "$source"
        echo "$progname: source '$source' is not a directory" >&2
        return 2
    end
    set src_files (_pimp_media_under "$source" | sort)
    set card_label "$source"
else
    # Mounted removable volumes under the usual automount roots. Iterate real
    # directory entries (handles spaces in labels) and keep actual mountpoints.
    set -l cards
    set -l empty_cards
    for base in "/run/media/$USER" "/media/$USER"
        test -d "$base"; or continue
        for m in "$base"/*
            test -d "$m"; or continue
            mountpoint -q "$m"; or continue
            set -l n (count (_pimp_media_under "$m"))
            if test $n -gt 0
                set -a cards "$m"
            else if test -d "$m/DCIM"
                set -a empty_cards "$m"
            end
        end
    end

    if test (count $cards) -eq 0
        if test (count $empty_cards) -gt 0
            echo "nothing to do — card already imported ($empty_cards[1])"
            return 0
        end
        echo "$progname: no camera card with media found under /run/media/$USER" >&2
        return 3
    else if test (count $cards) -eq 1
        set card_label $cards[1]
    else
        echo "cards:"
        set -l i 0
        for c in $cards
            set i (math $i + 1)
            printf '  %2d: %s\n' $i "$c"
        end
        read -P "card> " -l pick
        if not string match -qr '^[0-9]+$' "$pick"; or not set -q cards[$pick]
            echo "$progname: no card chosen" >&2
            return 3
        end
        set card_label $cards[$pick]
    end
    set auto_card 1
    set src_files (_pimp_media_under "$card_label" | sort)
end

if test (count $src_files) -eq 0
    echo "nothing to do — no media in '$card_label' (already imported?)"
    return 0
end

# --- camera detection -------------------------------------------------------

set -l nfiles (count $src_files)
set -l sampled
if test $nfiles -le 9
    set sampled $src_files
else
    set sampled \
        $src_files[1] \
        $src_files[(math "round($nfiles/4)")] \
        $src_files[(math "round($nfiles/2)")] \
        $src_files[(math "round(3*$nfiles/4)")] \
        $src_files[$nfiles]
end

set -l models
if command -q exiftool
    for f in $sampled
        set -a models (exiftool -q -s3 -Model "$f" 2>/dev/null | string trim)
    end
end
set -l unique_models
for m in $models
    if test -n "$m"; and not contains -- "$m" $unique_models
        set -a unique_models "$m"
    end
end

if test (count $unique_models) -gt 1
    echo "$progname: mixed camera bodies on one card: "(string join ", " $unique_models) >&2
    echo "  expected a single body per card; split the card and rerun" >&2
    return 2
end

set -l camera ""
if test (count $unique_models) -eq 1
    set camera (_pimp_model_to_dir "$unique_models[1]")
    echo "camera: $unique_models[1] → '$camera'"
else
    echo "! could not read a camera model from EXIF — name the destination subdir" >&2
    read -P "camera> " camera
end

if test -z "$camera"
    echo "$progname: no camera chosen" >&2
    return 3
end
if contains -- "$camera" . ..; or string match -q '*/*' "$camera"
    echo "$progname: camera must be a subdir name, not a path" >&2
    return 2
end
if test -z "$cameras_root"
    echo "$progname: no cameras root set (--cameras-root or \$PIMP_CAMERAS_ROOT)" >&2
    return 3
end

set -l dest_dir "$cameras_root/$camera"
if not test -d "$dest_dir"; and test $dry_run -eq 0
    read -P "create '$dest_dir'? [y/N] " -l mk
    switch "$mk"
        case y Y yes
            mkdir -p -- "$dest_dir"; or return 1
        case '*'
            echo "aborted"
            return 0
    end
end

# --- plan -------------------------------------------------------------------
# One batch into one body directory. Source paths are absolute, so media spread
# across several DCIM folders on the card is handled together.

set -l dest_names
if test -d "$dest_dir"
    for f in (find "$dest_dir" -maxdepth 1 -type f 2>/dev/null)
        set -a dest_names (basename "$f")
    end
end

set -l plan_src
set -l plan_target
set -l plan_kind
set -l card_names
for f in $src_files
    set -a card_names (basename "$f")
end

for f in $src_files
    set -l name (basename "$f")
    if not contains -- "$name" $dest_names
        set -a plan_src "$f"; set -a plan_target "$name"; set -a plan_kind new
        set -a dest_names "$name"
    else if cmp -s "$f" "$dest_dir/$name"
        set -a plan_src "$f"; set -a plan_target "$name"; set -a plan_kind dup
    else
        # Name taken by different bytes. If a prior -N rename is byte-identical
        # to this file, it was already imported on an earlier run: drop it.
        set -l ext (path extension "$name")
        set -l stem (string replace -r (string escape --style=regex -- "$ext")'$' '' "$name")
        set -l already ""
        set -l n 1
        while test -e "$dest_dir/$stem-$n$ext"
            if cmp -s "$f" "$dest_dir/$stem-$n$ext"
                set already "$stem-$n$ext"
                break
            end
            set n (math $n + 1)
        end
        if test -n "$already"
            set -a plan_src "$f"; set -a plan_target "$already"; set -a plan_kind dup
        else
            set -l target ""
            set -l n 1
            while true
                set -l cand "$stem-$n$ext"
                # Reserve names from the whole card, even files not planned yet.
                if not contains -- "$cand" $dest_names; and not contains -- "$cand" $card_names
                    set target "$cand"
                    break
                end
                set n (math $n + 1)
            end
            set -a dest_names "$target"
            set -a plan_src "$f"; set -a plan_target "$target"; set -a plan_kind clash
        end
    end
end

set -l n_new (count (string match -r '^new$' $plan_kind))
set -l n_dup (count (string match -r '^dup$' $plan_kind))
set -l n_clash (count (string match -r '^clash$' $plan_kind))

echo
echo "card:   $card_label"
echo "dest:   $dest_dir"
echo "files:  $nfiles"
echo "plan:"
printf '  copy        %d new files\n' $n_new
printf '  skip-dup    %d already imported\n' $n_dup
printf '  save-as     %d name clashes\n' $n_clash
for i in (seq (count $plan_kind))
    if test "$plan_kind[$i]" = clash
        echo "  ! "(basename "$plan_src[$i]")" → $plan_target[$i]"
    end
end

if test $n_new -eq 0; and test $n_clash -eq 0
    if test $n_dup -eq 0
        echo "nothing to do — card already fully imported"
        return 0
    end
    echo "only already-imported duplicates remain; they will be cleared from the card"
end

if test $dry_run -eq 1
    echo "dry run — nothing copied"
    return 0
end

if test $auto_yes -eq 0
    read -P "Proceed? [y/N] " -l ans
    if not string match -qi 'y*' "$ans"
        echo "aborted"
        return 0
    end
end

# --- execute -----------------------------------------------------------------

set -l moved 0
set -l dup_removed 0
set -l saved 0
set -l failed 0

set -l total (count $plan_src)
echo "importing $total files → $dest_dir"

for i in (seq $total)
    set -l src "$plan_src[$i]"
    set -l target "$plan_target[$i]"
    set -l kind "$plan_kind[$i]"

    printf '\r  %d/%d (%d%%)  %s                         ' \
        $i $total (math "round(100*$i/$total)") (basename "$src")

    if test "$kind" = dup
        if cmp -s -- "$src" "$dest_dir/$target"; and rm -- "$src"
            set dup_removed (math $dup_removed + 1)
        else
            echo "! duplicate changed or could not be removed: "(basename "$src")" (left on card)" >&2
            set failed (math $failed + 1)
        end
        continue
    end

    # Publish a complete file without replacing one that arrived after the preview.
    set -l tmp (mktemp --tmpdir="$dest_dir" .pimp-XXXXXXXX.tmp); or return 1
    if cp --preserve=timestamps,mode -- "$src" "$tmp"
        and begin; test $do_verify -eq 0; or cmp -s -- "$src" "$tmp"; end
        and mv -T --update=none-fail -- "$tmp" "$dest_dir/$target"
        and rm -- "$src"
        if test "$kind" = clash
            set saved (math $saved + 1)
        else
            set moved (math $moved + 1)
        end
    else
        rm -f -- "$tmp"
        echo "! import failed: "(basename "$src")" (left on card)" >&2
        set failed (math $failed + 1)
    end
end

printf '\r                                                                      \r'

echo "done: moved $moved, skipped-dups $dup_removed, collision-saved $saved"
echo "add to darktable: $dest_dir"
if test $failed -gt 0
    echo "failed: $failed (left on card)"
    return 1
end

# Auto-detected cards are unmounted (and, if the reader supports it, powered
# off) so the card can be safely removed. Explicit source args stay mounted.
if test $auto_card -eq 1
    if not mountpoint -q "$card_label"
        echo "card already unmounted"
    else
        set -l dev (findmnt -rn -o SOURCE -T "$card_label")
        if test -n "$dev"; and command -q udisksctl
            echo "unmounting card ($dev)"
            sync
            if udisksctl unmount -b "$dev" >/dev/null 2>&1
                if udisksctl power-off -b "$dev" >/dev/null 2>&1
                    echo "card powered off — safe to remove"
                else
                    echo "card unmounted — safe to remove"
                end
            else
                echo "! could not unmount card at '$card_label' — eject manually before removing" >&2
            end
        else
            echo "! could not unmount card at '$card_label' — eject manually before removing" >&2
        end
    end
end
return 0
