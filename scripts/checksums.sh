#!/bin/bash
# Writes SHA256SUMS for release files ("<hash>  <name>", as `shasum -a 256` prints it), or checks one file against
# it with the same code docs/install.sh runs on users' Macs.
# Usage: scripts/checksums.sh write DIR FILE...     (FILE names relative to DIR; writes DIR/SHA256SUMS)
#        scripts/checksums.sh verify FILE SHA256SUMS [NAME]
set -euo pipefail

command="${1:?usage: $0 write DIR FILE... | verify FILE SHA256SUMS [NAME]}"
shift
case "$command" in
    write)
        dir="${1:?missing DIR}"
        shift
        (( $# > 0 )) || { echo "error: no files"; exit 1; }
        (cd "$dir" && shasum -a 256 "$@") > "$dir/SHA256SUMS.tmp"
        mv "$dir/SHA256SUMS.tmp" "$dir/SHA256SUMS"
        ;;
    verify)
        file="${1:?missing FILE}"
        sums="${2:?missing SHA256SUMS}"
        name="${3:-$(basename "$file")}"
        # shellcheck source=../docs/install.sh
        REDOS_INSTALL_LIBRARY=1 source "$(dirname "$0")/../docs/install.sh"
        verify_checksum "$file" "$sums" "$name"
        ;;
    *)
        echo "error: unknown command $command"
        exit 1
        ;;
esac
