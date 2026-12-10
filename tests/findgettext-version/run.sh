#!/bin/sh
set -eu
REPL=${1:-cmake-repl/cfake}
case "$REPL" in /*) ;; *) REPL=$(pwd)/$REPL;; esac
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/b" "$T/bin"
printf '#!/bin/sh\necho "msgfmt (GNU gettext-tools) 0.22.5"\n' > "$T/bin/msgfmt"
printf '#!/bin/sh\necho "msgmerge (GNU gettext-tools) 0.22.5"\n' > "$T/bin/msgmerge"
chmod +x "$T/bin/msgfmt" "$T/bin/msgmerge"
mkdir -p "$T/b"
PATH="$T/bin:$PATH" "$REPL" -S "$(dirname "$0")/src" -B "$T/b" > "$T/conf.log" 2>&1 || { cat "$T/conf.log"; exit 1; }
grep -q "VER=\[0.22.5\]" "$T/conf.log" || { cat "$T/conf.log"; exit 1; }
echo "findgettext-version OK"
