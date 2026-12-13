#!/bin/sh
# Check one Truss source file as a throwaway package, outside the project's
# packages. Use it to settle a syntax or proof question in seconds before
# editing real code.
#
#   sh try-snippet.sh FILE.truss [check|run|json] [MANIFEST]
#
#   check  (default) truss check, text diagnostics
#   run    truss check, then truss run; prints the program's exit status
#   json   truss check --diagnostic-format=json
#
# FILE.truss must define main() -> UInt8. Without MANIFEST the package has no
# dependencies. Pass a package.truss as MANIFEST to use bundled standard
# library packages (they resolve offline).
#
# A passing check prints "check: ok" on standard error; the compiler itself is
# silent on success. The exit status is that of the last truss command (4 for
# a rejected check). Set KEEP=1 to keep the scratch package and print its
# path.
#
# The compiler is the one named by TRUSS (a path, or a command name), or
# `truss` on PATH.
set -eu

[ $# -ge 1 ] || { sed -n '2,22p' "$0" >&2; exit 2; }
source_file=$1
mode=${2:-check}
manifest=${3:-}

truss=${TRUSS:-truss}
case $truss in
    */*) ;;
    *) truss=$(command -v "$truss" || true) ;;
esac
if [ -z "$truss" ] || [ ! -x "$truss" ]; then
    echo "try-snippet: no truss compiler; put truss on PATH or set TRUSS=/path/to/truss" >&2
    exit 2
fi
truss=$(CDPATH= cd -- "$(dirname -- "$truss")" && pwd -P)/$(basename -- "$truss")

work=$(mktemp -d "${TMPDIR:-/tmp}/truss-snippet.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = 1 ]; then echo "kept: $work" >&2; else rm -rf "$work"; fi; }
trap cleanup EXIT

cp "$source_file" "$work/main.truss"
if [ -n "$manifest" ]; then
    cp "$manifest" "$work/package.truss"
else
    printf 'package "snippet" {}\n' > "$work/package.truss"
fi

"$truss" lock --offline "$work" >/dev/null

case $mode in
    check)
        "$truss" check "$work"
        echo "check: ok" >&2
        ;;
    json)
        "$truss" check "$work" --diagnostic-format=json
        echo "check: ok" >&2
        ;;
    run)
        "$truss" check "$work"
        status=0
        "$truss" run "$work" || status=$?
        echo "exit status: $status" >&2
        exit "$status"
        ;;
    *) echo "try-snippet: unknown mode: $mode" >&2; exit 2 ;;
esac
