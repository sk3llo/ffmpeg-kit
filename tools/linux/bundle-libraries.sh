#!/bin/bash
#
# bundle-libraries.sh <bundle lib dir> <licenses dir>
#
# Copies into <bundle lib dir> every shared library the bundle's libraries need from the build
# machine, except those every desktop Linux already has under the same soname (KEEP below), and
# sets RUNPATH=$ORIGIN on all of them, so the bundle loads on Ubuntu 22.04 and later without the
# exact library versions the build machine had (#190). Writes each bundled library's Debian
# copyright file to <licenses dir>/<package>.copyright and lists what it bundled in
# <licenses dir>/bundled-libraries.tsv (soname, package, version).
#
# Needs ldd, patchelf and dpkg; run it on the machine that built the bundle.
#
set -euo pipefail

LIB=${1:?usage: bundle-libraries.sh <bundle lib dir> <licenses dir>}
LIC=${2:?usage: bundle-libraries.sh <bundle lib dir> <licenses dir>}
mkdir -p "$LIC"

# Sonames left to the system. A soname matches when it starts with one of these followed by ".so".
# The C/C++ runtime, drivers, display, audio and TLS come from the system on purpose: a bundled copy
# would not match the user's kernel, GPU driver, sound server or certificate store. GTK's font stack
# is loaded by every Flutter Linux app already, so a bundled copy would never be used.
KEEP="linux-vdso ld-linux-x86-64 libc libm libdl libpthread librt libresolv libutil libanl
libstdc++ libgcc_s libatomic
libz libbz2 liblzma libexpat libpng16 libfontconfig libfreetype libharfbuzz libfribidi libglib-2.0
libgnutls libnettle libhogweed libgmp libtasn1 libidn2 libunistring libp11-kit libffi libxml2
libva libva-drm libva-x11 libvdpau libdrm libOpenCL libGL libGLX libGLdispatch libEGL libgbm
libX11 libXext libXfixes libXau libXdmcp libxcb libxcb-shm libxcb-shape libxcb-xfixes libxcb-render
libasound libpulse libudev libsystemd libdbus-1 libbsd libmd libcap libgcrypt libgpg-error liblz4 libzstd
libcairo libpixman-1 libXrender libuuid"

keep() {
  local name=$1 k
  for k in $KEEP; do
    case "$name" in "$k.so"*) return 0 ;; esac
  done
  return 1
}

declare -A seen=()
queue=()
for f in "$LIB"/*.so*; do
  [ -f "$f" ] && [ ! -L "$f" ] && queue+=("$f")
done

while [ ${#queue[@]} -gt 0 ]; do
  f=${queue[0]}
  queue=("${queue[@]:1}")
  # ldd lists the whole dependency tree, including what kept libraries need; walk only this
  # library's own NEEDED entries and take their paths from ldd.
  declare -A where=()
  while read -r name path; do where[$name]=$path; done \
    < <(LD_LIBRARY_PATH="$LIB" ldd "$f" | awk '/=>/ {print $1, $3}')
  while read -r soname; do
    [ -n "$soname" ] || continue
    [ -e "$LIB/$soname" ] && continue
    keep "$soname" && continue
    path=${where[$soname]:-not}
    if [ "$path" = "not" ]; then
      echo "bundle-libraries: $(basename "$f") needs $soname, which the build machine doesn't have" >&2
      exit 1
    fi
    [ -n "${seen[$soname]:-}" ] && continue
    seen[$soname]=1
    cp -L "$path" "$LIB/$soname"
    chmod 0755 "$LIB/$soname"
    queue+=("$LIB/$soname")
    pkg=$(dpkg -S "$(readlink -f "$path")" 2>/dev/null | head -1 | cut -d: -f1)
    [ -n "$pkg" ] || pkg=$(dpkg -S "$path" | head -1 | cut -d: -f1)
    ver=$(dpkg-query -W -f '${Version}' "$pkg")
    printf '%s\t%s\t%s\n' "$soname" "$pkg" "$ver" >>"$LIC/bundled-libraries.tsv"
    cp "/usr/share/doc/$pkg/copyright" "$LIC/$pkg.copyright"
  done < <(patchelf --print-needed "$f")
  unset where
done

for f in "$LIB"/*.so*; do
  [ -f "$f" ] && [ ! -L "$f" ] && patchelf --set-rpath '$ORIGIN' "$f"
done

[ -f "$LIC/bundled-libraries.tsv" ] && sort -o "$LIC/bundled-libraries.tsv" "$LIC/bundled-libraries.tsv"
echo "bundle-libraries: bundled ${#seen[@]} libraries"
