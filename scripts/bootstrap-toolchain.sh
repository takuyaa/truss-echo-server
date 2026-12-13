#!/bin/sh
# Install the pinned Truss toolchain into .toolchain/truss.
#
# Truss has no binary releases, so the toolchain is built from a pinned source
# commit. Everything lands under .toolchain/ (ignored by Git); nothing outside
# the repository is modified.
#
# Requirements: git, a C linker (Xcode command line tools on macOS), and either
# Rust >= 1.89 on PATH or rustup (a project-local toolchain is installed).
set -eu

TRUSS_REPOSITORY=finiteloop/truss
TRUSS_COMMIT=281b9611f459b8e43b5934046649de40edeff162
MINIMUM_RUST_MINOR=89

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
toolchain="$root/.toolchain"
source_dir="$toolchain/src"
install_dir="$toolchain/truss"
stamp="$toolchain/truss.commit"

log() { printf 'bootstrap: %s\n' "$*" >&2; }
die() { log "$*"; exit 1; }

if [ -x "$install_dir/bin/truss" ] && [ "$(cat "$stamp" 2>/dev/null || true)" = "$TRUSS_COMMIT" ]; then
    log "Truss $("$install_dir/bin/truss" --version) at $TRUSS_COMMIT is already installed"
    exit 0
fi

# The installer needs let chains (Rust 1.88) and File::lock (Rust 1.89).
rust_is_usable() {
    version=$(rustc --version 2>/dev/null) || return 1
    cargo --version >/dev/null 2>&1 || return 1
    minor=$(printf '%s\n' "$version" | sed -n 's/^rustc 1\.\([0-9][0-9]*\)\..*/\1/p')
    [ -n "$minor" ] && [ "$minor" -ge "$MINIMUM_RUST_MINOR" ]
}

if ! rust_is_usable; then
    command -v rustup >/dev/null 2>&1 || die "install Rust >= 1.$MINIMUM_RUST_MINOR or rustup first"
    export RUSTUP_HOME="$toolchain/rustup" CARGO_HOME="$toolchain/cargo"
    if ! rust_is_usable; then
        log "installing a project-local stable Rust toolchain into $RUSTUP_HOME"
        rustup toolchain install stable --profile minimal --no-self-update
        rustup default stable
    fi
    rust_is_usable || die "the project-local Rust toolchain is older than 1.$MINIMUM_RUST_MINOR"
fi
log "using $(rustc --version)"

# The source is a checkout of the one pinned commit, fetched without history.
source_is_current() {
    [ -e "$source_dir/.git" ] && [ "$(git -C "$source_dir" rev-parse HEAD 2>/dev/null)" = "$TRUSS_COMMIT" ]
}

if ! source_is_current; then
    command -v git >/dev/null 2>&1 || die "install git first"
    log "fetching $TRUSS_REPOSITORY@$TRUSS_COMMIT"
    rm -rf "$source_dir"
    git init -q "$source_dir"
    git -C "$source_dir" fetch -q --depth 1 "https://github.com/$TRUSS_REPOSITORY.git" "$TRUSS_COMMIT"
    git -C "$source_dir" checkout -q --detach FETCH_HEAD
fi

# The installer refuses to overwrite, so a stale or partial install is removed first.
rm -rf "$install_dir" "$stamp"
log "building Truss (bootstrap compiler, self-hosted compiler, proof replay)"
sh "$source_dir/tools/install-truss.sh" "$install_dir"
printf '%s\n' "$TRUSS_COMMIT" > "$stamp"
log "installed $("$install_dir/bin/truss" --version) into $install_dir"
