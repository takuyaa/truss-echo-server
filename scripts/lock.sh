#!/bin/sh
# Restore the dependency stores and refresh the locks and proof evidence of
# every package, in dependency order.
#
# Run this after a fresh checkout and after changing a package.truss, a
# contract, or a provider. The packages/ directories it fills are caches
# (ignored by Git); the lock and proof files are committed.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
cd "$root"
PATH="$root/.toolchain/truss/bin:$PATH"
command -v truss >/dev/null 2>&1 || { echo "lock: run scripts/bootstrap-toolchain.sh first" >&2; exit 1; }

contract=lib/plainhttp/server
provider=$contract/reactor
app=apps/echo-server

lock() {
    truss fetch --offline "$1"
    truss lock --offline "$1"
}

# The contract and its provider publish the proof evidence that their
# consumers verify against.
for package in "$contract" "$provider"; do
    lock "$package"
    truss proof update "$package"
done

# `truss fetch` does not follow the dependencies of a workspace package, so
# each consumer's store starts as a copy of the provider's.
for package in "$contract/tests/loopback" "$app" "$app/tests/routing" "$app/tests/config"; do
    mkdir -p "$package/packages"
    cp -Rn "$provider/packages/." "$package/packages/" 2>/dev/null || true
    lock "$package"
done
