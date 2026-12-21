#!/usr/bin/env bash
# wallpaper-organizer.sh
# Renames wallpapers sequentially (wallpaper-01.jpg, wallpaper-02.png, ...),
# optionally with a custom prefix, and optionally converts everything
# except .gif (and files that are already .webp) to .webp.

set -euo pipefail

DIR="."
PREFIX="wallpaper"
CONVERT=0
QUALITY=90
DRY=0
RECURSIVE=0

usage() {
  cat <<EOF
Usage: ${0##*/} [options]

Options:
  -d DIR     Directory with the wallpapers (default: current directory)
  -n NAME    Name prefix, e.g. -n abyss  ->  abyss-01.jpg   (default: wallpaper)
  -w         Convert every image that is not .gif to .webp
  -q NUM     WebP quality 1-100 (default: 90, only used with -w)
  -r         Search subdirectories too (files are renamed in place)
  -t         Test / dry run: only show what would happen
  -h         Show this help

Examples:
  ${0##*/}                       # wallpaper-01.jpg, wallpaper-02.png ...
  ${0##*/} -n abyss              # abyss-01.jpg, abyss-02.png ...
  ${0##*/} -n abyss -w           # abyss-01.webp, ... (gifs stay gifs)
  ${0##*/} -d ~/Pictures/walls -w -q 85
EOF
}

while getopts ":d:n:wq:rth" opt; do
  case "$opt" in
  d) DIR="$OPTARG" ;;
  n) PREFIX="$OPTARG" ;;
  w) CONVERT=1 ;;
  q) QUALITY="$OPTARG" ;;
  r) RECURSIVE=1 ;;
  t) DRY=1 ;;
  h)
    usage
    exit 0
    ;;
  :)
    echo "Option -$OPTARG needs an argument." >&2
    usage
    exit 1
    ;;
  \?)
    echo "Unknown option: -$OPTARG" >&2
    usage
    exit 1
    ;;
  esac
done

[[ -d "$DIR" ]] || {
  echo "Directory not found: $DIR" >&2
  exit 1
}
[[ "$QUALITY" =~ ^[0-9]+$ && "$QUALITY" -ge 1 && "$QUALITY" -le 100 ]] ||
  {
    echo "Quality must be a number from 1 to 100." >&2
    exit 1
  }
[[ -n "$PREFIX" && "$PREFIX" != */* ]] ||
  {
    echo "Invalid name prefix." >&2
    exit 1
  }

# --- pick a converter (only needed with -w) ---------------------------------
CONVERTER=""
if [[ $CONVERT -eq 1 ]]; then
  if command -v magick >/dev/null 2>&1; then
    CONVERTER="magick"
  elif command -v convert >/dev/null 2>&1; then
    CONVERTER="convert"
  elif command -v cwebp >/dev/null 2>&1; then
    CONVERTER="cwebp"
  elif command -v ffmpeg >/dev/null 2>&1; then
    CONVERTER="ffmpeg"
  else
    echo "No converter found. Install imagemagick, libwebp (cwebp) or ffmpeg." >&2
    exit 1
  fi
fi

to_webp() { # to_webp INPUT OUTPUT
  case "$CONVERTER" in
  magick) magick "$1[0]" -quality "$QUALITY" "$2" ;;
  convert) convert "$1[0]" -quality "$QUALITY" "$2" ;;
  cwebp) cwebp -quiet -q "$QUALITY" "$1" -o "$2" ;;
  ffmpeg) ffmpeg -loglevel error -y -i "$1" -frames:v 1 -quality "$QUALITY" "$2" ;;
  esac
}

# --- collect image files, natural sort --------------------------------------
find_args=("$DIR")
[[ $RECURSIVE -eq 0 ]] && find_args+=(-maxdepth 1)
find_args+=(-type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png'
  -o -iname '*.webp' -o -iname '*.gif' -o -iname '*.bmp' -o -iname '*.tif'
  -o -iname '*.tiff' -o -iname '*.avif' -o -iname '*.heic' -o -iname '*.jxl' \)
  -print0)

mapfile -d '' FILES < <(find "${find_args[@]}" | sort -zV)

TOTAL=${#FILES[@]}
if [[ $TOTAL -eq 0 ]]; then
  echo "No images found in $DIR"
  exit 0
fi

# zero-padding: at least 2 digits, more if there are 100+ files
WIDTH=${#TOTAL}
[[ $WIDTH -lt 2 ]] && WIDTH=2

# --- plan -------------------------------------------------------------------
# Two passes (temp names first) so existing files like wallpaper-01.jpg
# can never be overwritten by another file being renamed to that name.
TMPS=()
FINALS=()
i=0
for f in "${FILES[@]}"; do
  i=$((i + 1))
  d=$(dirname "$f")
  ext="${f##*.}"
  ext="${ext,,}"
  [[ "$ext" == "jpeg" ]] && ext="jpg"
  [[ "$ext" == "tif" ]] && ext="tiff"

  if [[ $CONVERT -eq 1 && "$ext" != "gif" ]]; then
    ext="webp"
  fi

  num=$(printf "%0${WIDTH}d" "$i")
  FINALS+=("$d/$PREFIX-$num.$ext")
  TMPS+=("$d/.wpo_tmp_$i.$ext")
done

if [[ $DRY -eq 1 ]]; then
  echo "Dry run, nothing will be changed:"
  for idx in "${!FILES[@]}"; do
    printf '  %s -> %s\n' "${FILES[$idx]}" "${FINALS[$idx]}"
  done
  exit 0
fi

# --- pass 1: move/convert to temp names ------------------------------------
for idx in "${!FILES[@]}"; do
  src="${FILES[$idx]}"
  tmp="${TMPS[$idx]}"
  src_ext="${src##*.}"
  src_ext="${src_ext,,}"

  if [[ $CONVERT -eq 1 && "$src_ext" != "gif" && "$src_ext" != "webp" ]]; then
    if to_webp "$src" "$tmp"; then
      rm -f -- "$src"
    else
      echo "Failed to convert: $src (keeping original)" >&2
      rm -f -- "$tmp"
      # keep the original, with its original extension
      orig_ext="${src_ext}"
      [[ "$orig_ext" == "jpeg" ]] && orig_ext="jpg"
      [[ "$orig_ext" == "tif" ]] && orig_ext="tiff"
      tmp="${tmp%.*}.$orig_ext"
      TMPS[$idx]="$tmp"
      FINALS[$idx]="${FINALS[$idx]%.*}.$orig_ext"
      mv -- "$src" "$tmp"
    fi
  else
    mv -- "$src" "$tmp"
  fi
done

# --- pass 2: temp names -> final names -------------------------------------
for idx in "${!TMPS[@]}"; do
  mv -- "${TMPS[$idx]}" "${FINALS[$idx]}"
  echo "${FINALS[$idx]}"
done

echo "Done: $TOTAL file(s) organized as $PREFIX-$(printf "%0${WIDTH}d" 1).* ... $PREFIX-$(printf "%0${WIDTH}d" "$TOTAL").*"
