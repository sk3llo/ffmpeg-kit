#!/usr/bin/env bash
# Writes the LICENSES/ folder of a Windows bundle: FFmpeg's and FFmpegKit's
# licenses, and a notice with every bundled third-party DLL, its MSYS2 package,
# license files and source package.
#
# Must run in the MSYS2 UCRT64 environment that built the bundle, with the same
# packages installed: every bundled DLL is checked byte for byte against
# /ucrt64/bin and the script aborts on any mismatch.
#
# License texts come from each package's installed /ucrt64/share/licenses;
# for packages that install none, they are extracted from the upstream sources
# inside the package's MSYS2 source package (repo.msys2.org/mingw/sources).
#
# Usage: licenses.sh <variant> <release name> <bundle dir> <out dir>
#   release name: e.g. 9.1.1; the notice links the tag windows-<release name>.
#   bundle dir: holds bin/ (prebuilt/bundle-windows/x86_64).
#   out dir: must not exist.
# Run from the repository root, with FFmpeg n9.1 in src/ffmpeg.
set -euo pipefail

v=${1:?variant}
VER=${2:?release name}
BUNDLE=${3:?bundle dir}
OUT=${4:?out dir}
SRC_TAG=windows-$VER
COMMIT=$(git rev-parse --short=12 HEAD)
FFSRC=src/ffmpeg
SOURCES=https://repo.msys2.org/mingw/sources

die() { echo "FATAL: $*" >&2; exit 1; }

[ "$(git -C "$FFSRC" describe --tags --exact-match 2>/dev/null)" = "n9.1" ] \
  || die "$FFSRC is not at tag n9.1"

WORK=$(mktemp -d)
[ -e "$OUT" ] && die "$OUT exists; give a new folder"
mkdir -p "$OUT"
PROBLEMS="$WORK/problems.txt"

desc_field() {  # desc_field <desc file> <FIELD>  -> values, one per line
  awk -v f="%$2%" '$0==f{on=1;next} /^%/{on=0} on && NF' "$1"
}

# MSYS2 source packages, downloaded once per run.
SRCCACHE=$WORK/msys2-src
mkdir -p "$SRCCACHE"
LICRE='^(COPYING|COPYRIGHT|LICEN[CS]E|NOTICE|UNLICENSE)[A-Za-z0-9._-]*$'

# source_url <base> <ver>  -> prints the URL of the source package that exists
# (MSYS2 used .tar.gz/.tar.xz before switching to .tar.zst); empty if none.
# Results are cached across variants, and rate limiting (429) or server errors
# are retried, so a busy mirror never reads as a missing source package.
source_url() {
  local ext u code try hit
  hit=$(awk -F'\t' -v k="$1-$2" '$1==k{print $2; exit}' "$SRCCACHE/urls.tsv" 2>/dev/null || true)
  if [ -n "$hit" ]; then [ "$hit" != "-" ] && echo "$hit"; return; fi
  for ext in zst gz xz; do
    u="$SOURCES/$1-$2.src.tar.$ext"
    for try in 1 2 3 4 5 6; do
      code=$(curl -s -o /dev/null -w '%{http_code}' -I "$u")
      case "$code" in 429|5??|000) sleep $((try * 15)) ;; *) break ;; esac
    done
    [ "$code" = 200 ] && { printf '%s\t%s\n' "$1-$2" "$u" >> "$SRCCACHE/urls.tsv"; echo "$u"; return; }
  done
  printf '%s\t-\n' "$1-$2" >> "$SRCCACHE/urls.tsv"
}

# copy_source_licenses <src url> <ver> <dst>  -> number of files copied
# Extracts the top-level license files from the upstream sources inside the
# MSYS2 source package: release tarballs, or a bare git mirror (VCS packages,
# read at the commit encoded in the package version).
copy_source_licenses() {
  local url=$1 ver=$2 dst=$3 f x top a e b rev n=0
  f="$SRCCACHE/$(basename "$url")"
  [ -s "$f" ] || curl -fsSL --retry 6 --retry-delay 20 --retry-all-errors -o "$f" "$url" || die "download $url"
  x="$SRCCACHE/$(basename "$url").d"
  [ -d "$x" ] || { mkdir -p "$x" && bsdtar -xf "$f" -C "$x"; } || die "extract $f"
  top=$(ls "$x")
  for a in "$x/$top"/*; do
    case "$a" in *.sig|*.asc|*.patch|*.diff|*/PKGBUILD|*.in) continue ;; esac
    if [ -d "$a" ] && [ -f "$a/HEAD" ]; then
      rev=$(echo "$ver" | grep -oE '\.[0-9a-f]{7,40}-[0-9]+$' | sed -E 's/^\.//; s/-[0-9]+$//') \
        || die "$(basename "$url"): git mirror but no commit in version $ver"
      while read -r b; do
        [ -e "$dst/$b" ] && die "$(basename "$url"): license file name clash $b"
        git --git-dir="$a" show "$rev:$b" > "$dst/$b"; n=$((n+1))
      done < <(git --git-dir="$a" ls-tree --name-only "$rev" | grep -E "$LICRE" || true)
    elif [ -f "$a" ] && bsdtar -tf "$a" > "$SRCCACHE/list" 2>/dev/null; then
      while read -r e; do
        b=${e#*/}
        [ -e "$dst/$b" ] && die "$(basename "$url"): license file name clash $b"
        bsdtar -xOf "$a" "$e" > "$dst/$b"; n=$((n+1))
      done < <(awk -F/ 'NF==2 && $2!=""' "$SRCCACHE/list" | while read -r e; do
                 [[ "${e#*/}" =~ $LICRE ]] && echo "$e"; done)
    fi
  done
  echo "$n"
}

{
  [ -d "$BUNDLE/bin" ] || die "$v: no $BUNDLE/bin"
  mkdir -p "$WORK/$v"
  cp -r "$BUNDLE/bin" "$WORK/$v/"

  cfg=$(strings -n 8 "$WORK/$v"/bin/avutil-*.dll | grep -m1 -- '--prefix=') \
    || die "$v: no configure string in avutil"
  case "$cfg" in
    *--enable-gpl*)      ff_lic="GPL-3.0-or-later";  ff_files="COPYING.GPLv3 COPYING.GPLv2" ;;
    *--enable-version3*) ff_lic="LGPL-3.0-or-later"; ff_files="COPYING.LGPLv3 COPYING.GPLv3" ;;
    *)                   ff_lic="LGPL-2.1-or-later"; ff_files="COPYING.LGPLv2.1" ;;
  esac
  case "$cfg" in *--enable-gpl*) [[ "$cfg" == *--enable-version3* ]] || die "$v: gpl without version3, recheck mapping" ;; esac

  vd="$OUT"
  mkdir -p "$vd/FFmpeg" "$vd/ffmpeg-kit" "$vd/third-party"
  cp "$FFSRC/LICENSE.md" "$vd/FFmpeg/"
  for f in $ff_files; do cp "$FFSRC/$f" "$vd/FFmpeg/"; done
  cp LICENSE "$vd/ffmpeg-kit/LICENSE"
  cat > "$vd/ffmpeg-kit/FFTOOLS-CHANGES.txt" <<'TXT'
FFmpegKit's fftools/ files are modified copies of the fftools sources of
FFmpeg n9.1 (LGPL-2.1-or-later). They come from FFmpegKitNext
(https://github.com/arthenica/ffmpeg-kit-next, LGPL-3.0-or-later), whose
changes each file's header lists. Changes made in this repository, by date:

2026-11-20  (all) replaced with FFmpegKitNext's fftools (arthenica/ffmpeg-kit-
            next at d031df3, based on FFmpeg n9.0.2), merged with FFmpeg
            n9.1's fftools
2026-11-20  (Windows) prepare_app_arguments() keeps the arguments FFmpegKit
            passes instead of reading the host process's command line
TXT
  printf '\nHistory: https://github.com/sk3llo/ffmpeg-kit/commits/%s\n' "$SRC_TAG" >> "$vd/ffmpeg-kit/FFTOOLS-CHANGES.txt"

  notice="$vd/NOTICE.txt"
  {
    echo "FFmpegKit $VER for Windows x86_64, \"$v\" variant"
    echo
    echo "FFmpeg n9.1 (https://github.com/FFmpeg/FFmpeg/tree/n9.1), built as shared"
    echo "libraries and licensed $ff_lic. See FFmpeg/. scripts/main-windows.sh makes"
    echo "av_log_level in libavutil/log.c thread-local, so each session keeps its own log"
    echo "level. No other FFmpeg source file is changed."
    echo "libffmpegkit.dll is FFmpegKit, licensed LGPL-3.0. See ffmpeg-kit/LICENSE. Its"
    echo "fftools/ files are modified copies of FFmpeg's fftools (LGPL-2.1-or-later), ported"
    echo "by FFmpegKitNext (https://github.com/arthenica/ffmpeg-kit-next, LGPL-3.0-or-later),"
    echo "which also wrote ffmpeg_context.c; ffmpeg-kit/FFTOOLS-CHANGES.txt lists the changes."
    echo "Build scripts and wrapper source: https://github.com/sk3llo/ffmpeg-kit/tree/$SRC_TAG"
    echo "(built at commit $COMMIT)."
    echo "Toolchain: $(gcc --version | head -1), $(ld --version | head -1)"
    echo
    echo "Bundled third-party DLLs. All are unmodified MSYS2 (mingw-w64-ucrt-x86_64) package"
    echo "binaries. Each package's license files are under third-party/<package>/,"
    echo "and its complete corresponding source is the MSYS2 source package listed."
    echo
  } > "$notice"

  for p in "$WORK/$v"/bin/*.dll; do
    dll=$(basename "$p")
    [[ "$dll" =~ ^(av|sw)[a-z]+-[0-9]+\.dll$|^libffmpegkit\.dll$ ]] && continue
    sys=/ucrt64/bin/$dll
    [ -f "$sys" ] || die "$v: $dll not found in /ucrt64/bin"
    sha=$(sha256sum "$p" | cut -d' ' -f1)
    [ "$sha" = "$(sha256sum "$sys" | cut -d' ' -f1)" ] \
      || die "$v: $dll differs from $sys (package changed since build?)"
    pkg=$(pacman -Qqo "$sys") || die "$v: no package owns $sys"
    ver=$(pacman -Q "$pkg" | cut -d' ' -f2)
    desc=/var/lib/pacman/local/$pkg-$ver/desc
    [ -f "$desc" ] || die "$v: missing $desc"
    base=$(desc_field "$desc" BASE); base=${base:-$pkg}
    lics=$(desc_field "$desc" LICENSE | paste -sd' ' -)
    url=$(desc_field "$desc" URL)

    dst="$vd/third-party/$pkg"
    if [ ! -d "$dst" ]; then
      mkdir -p "$dst"
      src=$(source_url "$base" "$ver")
      [ -n "$src" ] || echo "SOURCE_MISSING $SOURCES/$base-$ver.src.tar.{zst,gz,xz}" >> "$PROBLEMS"
      n=0
      while read -r lf; do
        [ -f "$lf" ] || continue
        rel=${lf#/ucrt64/share/licenses/}; rel=${rel#*/}   # keep subdirs (e.g. libiconv/libcharset/)
        mkdir -p "$dst/$(dirname "$rel")"
        cp "$lf" "$dst/$rel"; n=$((n+1))
      done < <(pacman -Qlq "$pkg" | grep '^/ucrt64/share/licenses/' || true)
      lic_from="installed package (/ucrt64/share/licenses)"
      if [ "$n" -eq 0 ] && [ -n "$src" ]; then
        n=$(copy_source_licenses "$src" "$ver" "$dst")
        lic_from="upstream sources in the MSYS2 source package (package installs none)"
      fi
      [ "$n" -gt 0 ] || echo "NO_LICENSE_FILES $pkg" >> "$PROBLEMS"
      {
        echo "$pkg $ver"
        echo "  License: $lics"
        echo "  License files: $lic_from"
        echo "  Upstream: $url"
        echo "  Source: ${src:-MISSING}"
        echo "  DLLs:"
      } > "$dst/.entry"
    fi
    echo "    $dll  sha256:$sha" >> "$dst/.entry"
  done

  for e in "$vd"/third-party/*/.entry; do cat "$e"; echo; rm "$e"; done >> "$notice"
  echo "$v: $(ls "$vd/third-party" | wc -l) packages, FFmpeg $ff_lic"
}

if [ -s "$PROBLEMS" ]; then
  echo "PROBLEMS:"; cat "$PROBLEMS"; exit 2
fi
echo "OK: notices in $OUT"
