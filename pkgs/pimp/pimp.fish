#!/usr/bin/env fish
# pimp — photo import guard.
#
# Moves card media into a per-camera directory without ever overwriting:
#   - files absent at the destination are copied and verified
#   - files byte-identical to an existing one are dropped from the card
#   - files whose name exists with different bytes get a -1/-2/... suffix
# Card copies are deleted only after a successful, verified copy.
#
# Camera detection samples up to 5 files' EXIF model and maps it to a
# subdirectory (see camera map below). Everything is confirmed in an
# interactive preview before any transfer starts.

set -g progname (basename (status filename))

# Built-in fallback camera map: EXIF model<TAB>subdir name.
# ~/.config/pimp/cameras.tsv or --camera-map take precedence.
set -g _pimp_builtin_map \
    "OM-1\tOM-1" \
    "OM-1 Mark II\tOM-1 mk2" \
    "OM-5\tOM-5" \
    "OM-5 Mark II\tOM-5"

set -g _pimp_media_ext \
    orf jpg jpeg mov mp4 avi mts png tif tiff dng rw2 nef cr2 cr3 arw raf

set -l dry_run 0
set -l auto_yes 0
set -l do_verify 1
set -l cameras_root ""
set -l map_file ""

# --- helpers ----------------------------------------------------------------

function _pimp_usage
    echo "usage: $progname [source-dir] [--dry-run] [--yes] [--no-verify]"
    echo "                   [--camera-map FILE] [--cameras-root DIR] [--help]"
    echo
    echo "Move card media into a per-camera directory. Never overwrites."
    echo "  source-dir        card media dir (auto-detected under /run/media)"
    echo "  --dry-run         print the plan and exit"
    echo "  --yes             skip the proceed prompt"
    echo "  --no-verify       skip cmp verification of copies"
    echo "  --camera-map FILE exif-model<TAB>subdir table"
    echo "                    (else ~/.config/pimp/cameras.tsv)"
    echo "  --cameras-root D  camera subdirs root (else \$PIMP_CAMERAS_ROOT)"
end

function _pimp_has_media -a dir
    find "$dir" -maxdepth 1 -type f 2>/dev/null | while read -l f
        set -l ext (string lower (string replace -- '.' '' (path extension "$f")))
        if contains -- "$ext" $_pimp_media_ext
            return 0
        end
    end
    return 1
end

function _pimp_count_files -a dir
    count (find "$dir" -maxdepth 1 -type f 2>/dev/null)
end

function _pimp_model_to_dir -a model
    for line in $map_entries
        set -l parts (string split \t "$line")
        if test (count $parts) -eq 2; and test "$parts[1]" = "$model"
            echo "$parts[2]"
            return 0
        end
    end
    return 1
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
if not set -q cameras_root[1]
    set cameras_root $PIMP_CAMERAS_ROOT
end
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

set -l source ""
if set -q argv[1]
    set source $argv[1]
    if not test -d "$source"
        echo "$progname: source '$source' is not a directory" >&2
        return 2
    end
else
    set -l candidates
    for m in /run/media/$USER/* /media/$USER/*
        if test -d "$m"
            find "$m" -maxdepth 5 -type d 2>/dev/null | while read -l d
                if _pimp_has_media "$d"
                    set -a candidates "$d"
                end
            end
        end
    end
    # pick the candidate with the most direct media files (tie: deepest)
    set -l best ""
    set -l best_count -1
    set -l best_depth -1
    for c in $candidates
        set -l n (_pimp_count_files "$c")
        set -l depth (count (string split / "$c"))
        if test $n -gt $best_count; or test $n -eq $best_count; and test $depth -gt $best_depth
            set best "$c"
            set best_count $n
            set best_depth $depth
        end
    end
    set source $best
    set -l others
    for c in $candidates
        if test "$c" != "$best"; and test (count (find "$c" -maxdepth 1 -type f 2>/dev/null)) -gt 0
            set -a others "$c"
        end
    end
    if test (count $others) -gt 0
        echo "! other media dirs on card: "(string join ", " $others) >&2
    end
end

if test -z "$source"
    echo "$progname: no media found under /run/media/$USER — pass a source dir" >&2
    return 3
end

set -l src_files (find "$source" -maxdepth 1 -type f 2>/dev/null | sort)
if test (count $src_files) -eq 0
    echo "$progname: no files in '$source'" >&2
    return 3
end

# --- refinement prompt -------------------------------------------------------

echo "source: $source ($(count $src_files) files)"
read -P "source> " -l refined_source
if test -z "$refined_source"
    set refined_source $source
end
if not test -d "$refined_source"
    echo "$progname: '$refined_source' is not a directory" >&2
    return 2
end
set source $refined_source
set src_files (find "$source" -maxdepth 1 -type f 2>/dev/null | sort)

# --- camera detection --------------------------------------------------------

set -l nfiles (count $src_files)
set -l sampled
if test $nfiles -le 5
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

set -l exif_model ""
if test (count $unique_models) -eq 1
    set exif_model $unique_models[1]
else if test (count $unique_models) -gt 1
    echo "! mixed camera models on card: "(string join ", " $unique_models) >&2
end

set -l camera_dirs
if test -n "$cameras_root"; and test -d "$cameras_root"
    set camera_dirs (find "$cameras_root" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort | string replace "$cameras_root/" "")
end

set -l suggested ""
if test -n "$exif_model"
    set suggested (_pimp_model_to_dir "$exif_model")
    if test -z "$suggested"
        echo "! unknown camera model '$exif_model' — pick from the list" >&2
    end
end

if test -n "$suggested"
    echo "camera: $exif_model → '$suggested'"
end
if test (count $camera_dirs) -gt 0
    echo "cameras:"
    set -l i 0
    for d in $camera_dirs
        set i (math $i + 1)
        if test "$d" = "$suggested"
            printf '  %2d: %s  (detected)\n' $i "$d"
        else
            printf '  %2d: %s\n' $i "$d"
        end
    end
end

read -P "camera> " -l camera_choice
if test -z "$camera_choice"
    set camera_choice $suggested
end
if string match -qr '^[0-9]+$' "$camera_choice"
    set camera_choice $camera_dirs[$camera_choice]
end
if test -z "$camera_choice"
    echo "$progname: no camera chosen" >&2
    return 3
end
if string match -q '*/*' "$camera_choice"
    echo "$progname: camera must be a subdir name, not a path" >&2
    return 3
end
if test -z "$cameras_root"
    echo "$progname: no cameras root set (--cameras-root or \$PIMP_CAMERAS_ROOT)" >&2
    return 3
end

set -l dest_dir "$cameras_root/$camera_choice"
if not test -d "$dest_dir"
    read -P "create '$dest_dir'? [y/N] " -l mk
    switch "$mk"
        case y Y yes
            mkdir -p "$dest_dir"
        case '*'
            echo "aborted"
            return 0
    end
end

# --- plan --------------------------------------------------------------------

set -l dest_names
for f in (find "$dest_dir" -maxdepth 1 -type f 2>/dev/null)
    set -a dest_names (basename "$f")
end

set -l move_names
set -l dup_names
set -l clash_lines

for f in $src_files
    set -l name (basename "$f")
    if not contains -- "$name" $dest_names
        set -a move_names "$name"
    else if cmp -s "$f" "$dest_dir/$name"
        set -a dup_names "$name"
    else
        set -l ext (path extension "$name")
        set -l stem (string replace -r (string escape --style=regex -- "$ext")'$' '' "$name")
        set -l n 1
        set -l target ""
        while true
            set -l cand "$stem-$n$ext"
            if not contains -- "$cand" $dest_names
                set target "$cand"
                break
            end
            set n (math $n + 1)
        end
        set -a dest_names "$target"
        set -a clash_lines "$name → $target"
    end
end

if test (count $move_names) -eq 0; and test (count $dup_names) -eq 0; and test (count $clash_lines) -eq 0
    echo "nothing to do — card already fully imported"
    return 0
end

echo
echo "plan:"
printf '  copy        %d new files\n' (count $move_names)
printf '  skip-dup    %d already present\n' (count $dup_names)
printf '  save-as     %d name clashes\n' (count $clash_lines)
for l in $clash_lines
    echo "  ! $l"
end

if test $dry_run -eq 1
    echo "dry run — nothing copied"
    return 0
end

if test $auto_yes -eq 0
    read -P "Proceed? [Y/n] " -l ans
    if test -n "$ans"; and not string match -qi 'y*' "$ans"
        echo "aborted"
        return 0
    end
end

# --- execute -----------------------------------------------------------------

set -l moved 0
set -l dup_removed 0
set -l saved 0
set -l failed 0

if test (count $move_names) -gt 0
    rsync -a --ignore-existing "$source/" "$dest_dir/"
end

for name in $move_names
    set -l ok 1
    if test $do_verify -eq 1
        cmp -s "$source/$name" "$dest_dir/$name"; or set ok 0
    else
        test -f "$dest_dir/$name"; or set ok 0
    end
    if test $ok -eq 1
        rm -- "$source/$name"
        set moved (math $moved + 1)
    else
        echo "! verify failed: $name (left on card)"
        set failed (math $failed + 1)
    end
end

for name in $dup_names
    rm -- "$source/$name"
    set dup_removed (math $dup_removed + 1)
end

for line in $clash_lines
    set -l parts (string split ' → ' "$line")
    set -l name $parts[1]
    set -l target $parts[2]
    if not rsync -a "$source/$name" "$dest_dir/$target"
        echo "! copy failed: $name (left on card)"
        set failed (math $failed + 1)
        continue
    end
    set -l ok 1
    if test $do_verify -eq 1
        cmp -s "$source/$name" "$dest_dir/$target"; or set ok 0
    end
    if test $ok -eq 1
        rm -- "$source/$name"
        set saved (math $saved + 1)
        echo "! collision: $name → $target"
    else
        echo "! verify failed: $name (left on card)"
        set failed (math $failed + 1)
    end
end

echo
echo "done: moved $moved, skipped-dups $dup_removed, collision-saved $saved"
if test $failed -gt 0
    echo "failed: $failed (left on card)"
    return 1
end
return 0
