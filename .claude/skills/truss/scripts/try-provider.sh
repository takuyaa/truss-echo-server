#!/bin/sh
# Check and publish one contract and one provider as throwaway packages. Use
# it to reduce a failure of proof publication ("package.proof does not support
# these declarations yet", "could not derive a required package.proof
# witness"), which try-snippet.sh cannot reach: those checks run only on an
# implementation of a contract.
#
#   sh try-provider.sh CONTRACT.truss PROVIDER.truss [check|json] [REQUIRES]
#
#   check  (default) truss check, truss proof update, truss proof inspect, then
#          truss-bootstrap proof check on the evidence truss wrote
#   json   truss check --diagnostic-format=json only
#
# The last step of check matters: native builds replay a provider's proof with
# the bootstrap compiler, and the two disagree on some shapes that truss alone
# accepts ("stale or malformed evidence for f"). It is skipped with a note
# when truss-bootstrap is not installed beside truss.
#
# CONTRACT.truss holds one `contract Name { ... }` and the records, enums, and
# constants it publishes. PROVIDER.truss holds `implementation X of Name`.
# REQUIRES is an optional file of manifest lines for the provider, such as
#     requires ByteOrder from "truss/encoding/byte-order" version "1.0.0"
#     bind ByteOrder to provider "truss/encoding/byte-order/inline" version "1.0.0"
# Bundled standard-library packages are restored offline.
#
# The contract is published first, because a provider of a contract with an
# opaque resource type is rejected until the contract has a package.proof.
# A pass prints "publish: ok" on standard error. The exit status is that of
# the first truss command that failed. Set KEEP=1 to keep the scratch
# packages and print their path.
#
# The compiler is the one named by TRUSS (a path, or a command name), or
# `truss` on PATH. truss-bootstrap is looked for in the same directory.
set -eu

[ $# -ge 2 ] || { sed -n '2,33p' "$0" >&2; exit 2; }
contract_file=$1
provider_file=$2
mode=${3:-check}
requires=${4:-}

truss=${TRUSS:-truss}
case $truss in
    */*) ;;
    *) truss=$(command -v "$truss" || true) ;;
esac
if [ -z "$truss" ] || [ ! -x "$truss" ]; then
    echo "try-provider: no truss compiler; put truss on PATH or set TRUSS=/path/to/truss" >&2
    exit 2
fi
truss=$(CDPATH= cd -- "$(dirname -- "$truss")" && pwd -P)/$(basename -- "$truss")

name=$(sed -n 's/^contract[[:space:]][[:space:]]*\([A-Za-z0-9_]*\).*/\1/p' "$contract_file" | head -n 1)
[ -n "$name" ] || { echo "try-provider: no 'contract Name' line in $contract_file" >&2; exit 2; }

work=$(mktemp -d "${TMPDIR:-/tmp}/truss-provider.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = 1 ]; then echo "kept: $work" >&2; else rm -rf "$work"; fi; }
trap cleanup EXIT

# The provider is the package being authored. Its contract sits in the
# provider's own store, the way a released dependency would.
store=$work/packages/try/contract/1.0.0
mkdir -p "$store"
printf 'package "try/contract" {}\n' > "$store/package.truss"
cp "$contract_file" "$store/contract.truss"
"$truss" lock --offline "$store" >/dev/null
"$truss" proof update "$store"

{
    printf 'package "try/provider" {\n'
    printf '    requires %s from "try/contract" version "1.0.0"\n' "$name"
    if [ -n "$requires" ]; then cat "$requires"; fi
    printf '}\n'
} > "$work/package.truss"
cp "$provider_file" "$work/provider.truss"

if [ -n "$requires" ]; then "$truss" fetch --offline "$work" >/dev/null; fi
"$truss" lock --offline "$work" >/dev/null

case $mode in
    check)
        "$truss" check "$work"
        "$truss" proof update "$work"
        "$truss" proof inspect "$work"
        bootstrap=$(dirname -- "$truss")/truss-bootstrap
        if [ -x "$bootstrap" ]; then
            "$bootstrap" proof check "$work"
            echo "publish: ok (truss and truss-bootstrap)" >&2
        else
            echo "publish: ok (truss only; no truss-bootstrap beside it)" >&2
        fi
        ;;
    json)
        "$truss" check "$work" --diagnostic-format=json
        echo "check: ok" >&2
        ;;
    *) echo "try-provider: unknown mode: $mode" >&2; exit 2 ;;
esac
