#!/bin/sh
# Generate src/version.h from VERSION.
# At an annotated tag: use VERSION as-is.
# Else with git and .git present: $VERSION-<short-sha>-<commits since tag>.
set -e
cd "$(dirname "$0")/.."

VERSION=$(sed 's/[[:space:]]*$//' VERSION)
DESC=""

if git describe --tags --exact-match HEAD >/dev/null 2>&1; then
  DESC="$VERSION"
elif command -v git >/dev/null 2>&1 && [ -d .git ]; then
  TAG=$(git describe --tags --abbrev=0 2>/dev/null || true)
  if [ -n "$TAG" ]; then
    SHA=$(git rev-parse --short HEAD)
    N=$(git rev-list --count "$TAG"..HEAD)
    DESC="$VERSION-$SHA-$N"
  else
    DESC="$VERSION-$(git rev-parse --short HEAD)"
  fi
fi

{
  printf '#define CFAKE_VERSION "%s"\n' "$VERSION"
  printf '#define CFAKE_VERSION_FULL "%s"\n' "$DESC"
} > src/version.h.tmp
# Only replace the header when the text changed. Moving it in
# unconditionally would touch version.h on every make run and make
# every object out of date (a plain "make install" recompiled all).
if cmp -s src/version.h.tmp src/version.h; then
  rm -f src/version.h.tmp
else
  mv src/version.h.tmp src/version.h
fi