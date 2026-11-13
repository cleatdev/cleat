#!/bin/sh
# Builds GNU bash 3.2.57, the bash a Mac ships, inside the BSD userland image
# of test/e2e/bsd-leg.sh. It runs in the build stage of the Dockerfile beside
# it and nowhere else: clang on musl, FreeBSD sh, gmake.
# portlint: linux-only, it runs inside the build of the leg's image
#
# What a 2006 source tree needs from a 2026 compiler:
#   -std=gnu89 and the warnings that became errors turned back into warnings.
#   The flags ride in CC and CC_FOR_BUILD. CFLAGS alone do not reach the
#   helpers the build compiles for itself (bashversion, mksyntax).
#   No NLS and no fortify: with both on the build stopped in the bundled
#   libintl. They were turned off together, so which of the two it was is
#   not known. No bash malloc: it grows its heap with sbrk, which musl does
#   not serve (the usual choice on musl, not tried the other way here).
set -eu

VERSION=3.2.57
SHA256=3fa9daf85ebf35068f090ce51283ddeeb3c75eb5bc70b1a4a7cb05868bfe06a4
URL="https://ftp.gnu.org/gnu/bash/bash-$VERSION.tar.gz"
WORK=/tmp/bash32-build
PREFIX=/opt/bash-3.2

mkdir -p "$WORK"
cd "$WORK"
curl -fsSL -o "bash-$VERSION.tar.gz" "$URL"
got="$(sha256sum < "bash-$VERSION.tar.gz" | cut -d' ' -f1)"
if [ "$got" != "$SHA256" ]; then
  echo "build-bash32: the tarball is not the one this recipe was written for" >&2
  echo "  expected $SHA256" >&2
  echo "  got      $got" >&2
  exit 1
fi
tar -xzf "bash-$VERSION.tar.gz"
cd "bash-$VERSION"

W="-std=gnu89 -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -w"
W="$W -Wno-error=implicit-function-declaration -Wno-error=int-conversion"
W="$W -Wno-error=incompatible-pointer-types -Wno-error=implicit-int -Wno-error=return-type"
if ! CC="clang $W" CC_FOR_BUILD="clang $W" CFLAGS="-O2" ./configure \
    --build="$(uname -m)-unknown-linux-gnu" --prefix="$PREFIX" \
    --without-bash-malloc --disable-nls > "$WORK/configure.log" 2>&1; then
  tail -n 30 "$WORK/configure.log" >&2
  exit 1
fi
if ! gmake -j4 > "$WORK/make.log" 2>&1; then
  grep -n -E '(: error|Error [0-9]|undefined|ld: )' "$WORK/make.log" | head -n 20 | cut -c1-300 >&2
  exit 1
fi
gmake install > "$WORK/install.log" 2>&1

# shellcheck disable=SC2016
v="$("$PREFIX/bin/bash" -c 'echo "$BASH_VERSION"')"
case "$v" in
  3.2.57*) echo "built bash $v" ;;
  *) echo "build-bash32: the binary says '$v', not 3.2.57" >&2; exit 1 ;;
esac
