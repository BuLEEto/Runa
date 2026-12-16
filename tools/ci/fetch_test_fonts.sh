#!/usr/bin/env bash
# Fetch the version-pinned test fonts the CI matrix runs against.
# This is the CI equivalent of the symlinks a developer maintains
# in tests/fonts/ for local work. Outputs land in tests/fonts/.
#
# Each font is downloaded to a temp file, checked to be a font, and only
# then moved into place. A failed or truncated download leaves NO file, so
# the tests that need it skip instead of failing on a broken font, and one
# failure does not stop the fonts after it. Exits non-zero if any font is
# missing at the end.

set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DEST="${FONT_DEST:-$ROOT/tests/fonts}"
mkdir -p "$DEST"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
missing=0

# is_font FILE: non-empty and starts with a TrueType / OpenType / TTC tag.
is_font() {
  [ -s "$1" ] || return 1
  case "$(head -c 4 "$1" | od -An -tx1 | tr -d ' \n')" in
    00010000|4f54544f|74727565|74746366) return 0 ;;
  esac
  return 1
}

# install TMPFILE OUT: move a verified font into place.
install_font() {
  if is_font "$1"; then
    mv -f "$1" "$DEST/$2"
    return 0
  fi
  rm -f "$1"
  return 1
}

# fetch OUT URL...: try each URL in turn until one yields a real font.
fetch() {
  local out="$1"; shift
  echo "fetching $out"
  local url
  for url in "$@"; do
    if curl -fsSL --retry 2 --max-time 60 "$url" -o "$TMP/dl" && install_font "$TMP/dl" "$out"; then
      return 0
    fi
    rm -f "$TMP/dl"
    echo "  failed: $url"
  done
  rm -f "$DEST/$out"
  echo "  $out NOT fetched; its tests will skip"
  missing=1
}

# Roboto (OFL-1.1) — Latin baseline.
fetch "Roboto-Regular.ttf" \
  "https://github.com/googlefonts/roboto-3-classic/raw/main/src/hinted/Roboto-Regular.ttf" \
  "https://raw.githubusercontent.com/googlefonts/roboto/main/src/hinted/Roboto-Regular.ttf"

# Inter Variable (OFL-1.1) — variable font load test.
fetch "InterVariable.ttf" \
  "https://github.com/rsms/inter/raw/master/docs/font-files/InterVariable.ttf"

# Fira Code (OFL-1.1) — programming-font ligature test. Ships as a
# release zip; unpack the Regular variant.
echo "fetching FiraCode-Regular.ttf"
if curl -fsSL --retry 2 --max-time 60 \
     "${FIRACODE_ZIP_URL:-https://github.com/tonsky/FiraCode/releases/download/6.2/Fira_Code_v6.2.zip}" \
     -o "$TMP/firacode.zip" \
   && unzip -p "$TMP/firacode.zip" 'ttf/FiraCode-Regular.ttf' > "$TMP/firacode.ttf" \
   && install_font "$TMP/firacode.ttf" "FiraCode-Regular.ttf"; then
  :
else
  rm -f "$TMP/firacode.ttf" "$DEST/FiraCode-Regular.ttf"
  echo "  FiraCode-Regular.ttf NOT fetched; its tests will skip"
  missing=1
fi

# Twemoji-Mozilla (Apache-2.0 tools, CC-BY-4.0 artwork) — COLRv0 test.
fetch "Twemoji-Mozilla.ttf" \
  "https://github.com/mozilla/twemoji-colr/releases/download/v0.7.0/Twemoji.Mozilla.ttf"

# Noto Sans Devanagari (OFL-1.1) — Indic shaping. The exact-gid shape tests
# stay pinned to a local font, but the version-robust reph and cluster
# regressions only need *a* Devanagari font.
fetch "NotoSansDevanagari.ttf" \
  "https://github.com/notofonts/notofonts.github.io/raw/main/fonts/NotoSansDevanagari/hinted/ttf/NotoSansDevanagari-Regular.ttf" \
  "https://github.com/google/fonts/raw/main/ofl/notosansdevanagari/NotoSansDevanagari%5Bwdth%2Cwght%5D.ttf"

echo "fetched:"
ls -lh "$DEST"
exit "$missing"
