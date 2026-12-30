#!/bin/sh
# Installs or updates qscan on macOS and Linux:
#   curl -fsSL https://raw.githubusercontent.com/eimexdev/qscan/main/install.sh | sh
# QSCAN_BIN picks another folder. QSCAN_FILE installs a qscan built here instead of the latest release.
set -eu

main() {
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64) name=qscan-macos-arm64 ;;
        Linux-x86_64) name=qscan-linux-x86_64 ;;
        *) echo "qscan has no build for $(uname -s) on $(uname -m). It runs on Macs with Apple silicon and Linux on x86-64." >&2; exit 1 ;;
    esac
    bin="${QSCAN_BIN:-$HOME/.local/bin}"
    mkdir -p "$bin"
    new="$bin/.qscan.new"
    trap 'rm -f "$new"' EXIT

    if [ -n "${QSCAN_FILE:-}" ]; then cp "$QSCAN_FILE" "$new"; else
        echo "Downloading qscan"
        from=https://github.com/eimexdev/qscan/releases/latest/download
        want=$(curl -fsSL --retry 3 "$from/SHA256SUMS.txt" | awk -v n="$name" '$2 == n { print $1 }')
        curl -fsSL --retry 3 -o "$new" "$from/$name"
        if command -v sha256sum >/dev/null; then got=$(sha256sum "$new"); else got=$(shasum -a 256 "$new"); fi
        [ -n "$want" ] && [ "${got%% *}" = "$want" ] || { echo "The download arrived damaged. Try again." >&2; exit 1; }
    fi
    chmod 755 "$new"
    # Replaced in one step, so one that is running keeps its old copy until it stops.
    mv -f "$new" "$bin/qscan"

    echo "Installed $("$bin/qscan" --version) in $bin"
    case ":$PATH:" in *":$bin:"*) ;; *) [ -n "${QSCAN_BIN:-}" ] || add_to_path ;; esac
    echo "Next, connect your iPhone: qscan pair"
}

add_to_path() {
    case "${SHELL:-}" in */zsh) file="$HOME/.zshrc" ;; */bash) file="$HOME/.bashrc" ;; *) file="$HOME/.profile" ;; esac
    # shellcheck disable=SC2016
    line='export PATH="$HOME/.local/bin:$PATH"'
    grep -qsF "$line" "$file" || printf '\n%s\n' "$line" >> "$file"
    echo "Added it to your PATH in $file. Open a new terminal, or run: $line"
}

main
