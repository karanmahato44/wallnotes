#!/bin/sh
set -eu

: "${HOME:?HOME is not set}"

if [ "$(uname -s)" != "Darwin" ]; then
    echo "wallnotes: macOS is required" >&2
    exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
    echo "wallnotes: Swift compiler not found; install Xcode Command Line Tools first" >&2
    echo "Run: xcode-select --install" >&2
    exit 1
fi

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source_file=$project_dir/src/main.swift
notes_file=$HOME/Desktop/notes.md

if [ ! -f "$source_file" ]; then
    echo "wallnotes: missing $source_file" >&2
    exit 1
fi

path_contains() {
    case ":$PATH:" in
        *":$1:"*) return 0 ;;
        *) return 1 ;;
    esac
}

install_dir=
existing_wn=$(command -v wn 2>/dev/null || true)
case "$existing_wn" in
    "$HOME"/*|/opt/homebrew/bin/wn|/usr/local/bin/wn)
        install_dir=$(dirname -- "$existing_wn")
        ;;
esac

if [ -z "$install_dir" ] && path_contains "$HOME/.local/bin"; then
    install_dir=$HOME/.local/bin
elif [ -z "$install_dir" ] && path_contains "$HOME/bin"; then
    install_dir=$HOME/bin
elif [ -z "$install_dir" ] && path_contains /opt/homebrew/bin; then
    install_dir=/opt/homebrew/bin
elif [ -z "$install_dir" ] && path_contains /usr/local/bin; then
    install_dir=/usr/local/bin
fi

if [ -z "$install_dir" ]; then
    echo "wallnotes: no supported install directory is present on PATH" >&2
    exit 1
fi

case "$install_dir" in
    "$HOME"/*) mkdir -p "$install_dir" ;;
esac

temp_binary=$(mktemp "${TMPDIR:-/tmp}/wn.XXXXXX")
trap 'rm -f "$temp_binary"' EXIT HUP INT TERM

swiftc -O "$source_file" -o "$temp_binary"
codesign --force --sign - "$temp_binary" >/dev/null 2>&1
chmod 755 "$temp_binary"

if [ -d "$install_dir" ] && [ -w "$install_dir" ]; then
    mv -f "$temp_binary" "$install_dir/wn"
else
    sudo mkdir -p "$install_dir"
    sudo install -m 755 "$temp_binary" "$install_dir/wn"
fi
trap - EXIT HUP INT TERM

if [ ! -e "$notes_file" ]; then
    mkdir -p "$(dirname -- "$notes_file")"
    : > "$notes_file"
    echo "Created $notes_file"
fi

hash -r 2>/dev/null || true
if ! command -v wn >/dev/null 2>&1; then
    echo "wallnotes: installation succeeded, but wn is not available on PATH" >&2
    exit 1
fi

echo "Installed $install_dir/wn"
echo "Ready. Edit ~/Desktop/notes.md, then run: wn"
