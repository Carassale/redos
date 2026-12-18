#!/bin/bash
# Reads RedOS's readiness.json and says in plain words what is missing and which System Settings page to
# open. It changes nothing: no setting, no permission, no Keychain item. RedOS writes the file at launch and on
# every request; the problems and their fixes are already in the language RedOS speaks.
#
#   scripts/doctor.sh [path/to/readiness.json]      (make doctor)
#
# Exit status: 0 when nothing is missing, 1 when something is, 2 when the file is missing or unreadable.
set -uo pipefail

DEFAULT_READINESS="$HOME/Library/Application Support/RedOS/readiness.json"

# value FILE KEYPATH: the value at KEYPATH, or nothing when it is absent or null.
value() {
    plutil -extract "$2" raw -o - "$1" 2>/dev/null
}

# say KEY: one framing sentence, in Italian when RedOS speaks Italian.
say() {
    if [ "${DOCTOR_LANGUAGE:-en}" = it ]; then
        case "$1" in
            missing) echo "RedOS non ha ancora scritto readiness.json: aprilo una volta, poi rilancia make doctor." ;;
            unreadable) echo "readiness.json non si legge: apri RedOS e fai una richiesta per riscriverlo." ;;
            written) echo "Stato scritto da RedOS" ;;
            provider) echo "Assistente" ;;
            key) echo "chiave presente" ;;
            nokey) echo "chiave assente" ;;
            permissions) echo "Permessi" ;;
            fine) echo "Tutto a posto: a RedOS non manca niente." ;;
            count) echo "Cose da sistemare" ;;
            fix) echo "Cosa fare" ;;
            open) echo "Pagina di Impostazioni di Sistema" ;;
        esac
    else
        case "$1" in
            missing) echo "RedOS has not written readiness.json yet: open it once, then run make doctor again." ;;
            unreadable) echo "readiness.json cannot be read: open RedOS and make a request to rewrite it." ;;
            written) echo "Status written by RedOS" ;;
            provider) echo "Assistant" ;;
            key) echo "key present" ;;
            nokey) echo "no key" ;;
            permissions) echo "Permissions" ;;
            fine) echo "All good: RedOS has everything it needs." ;;
            count) echo "Things to fix" ;;
            fix) echo "What to do" ;;
            open) echo "System Settings page" ;;
        esac
    fi
}

# doctor_report FILE: prints the report; returns 0 (nothing missing), 1 (something missing) or 2 (no file).
doctor_report() {
    local file=$1
    # Before the file exists: the Mac's first language.
    DOCTOR_LANGUAGE=$(defaults read -g AppleLanguages 2>/dev/null | sed -n 2p | grep -q '"it' && echo it || echo en)
    if [ ! -f "$file" ]; then
        say missing
        return 2
    fi
    local issues
    if ! issues=$(value "$file" issues) || ! [[ "$issues" =~ ^[0-9]+$ ]]; then
        say unreadable
        return 2
    fi
    DOCTOR_LANGUAGE=$(value "$file" language | cut -c1-2)

    echo "$(say written): $(value "$file" generatedAt) · RedOS $(value "$file" version) · macOS $(value "$file" macOS)"
    local key; key=$(say nokey)
    [ "$(value "$file" provider.hasKey)" = true ] && key=$(say key)
    if [ "$(value "$file" provider.needsKey)" = true ]; then
        echo "$(say provider): $(value "$file" provider.id) · $(value "$file" provider.model) · $key"
    else
        echo "$(say provider): $(value "$file" provider.id) · $(value "$file" provider.model)"
    fi
    local count i permissions=""
    count=$(value "$file" permissions)
    for ((i = 0; i < ${count:-0}; i++)); do
        permissions+="$(value "$file" "permissions.$i.name") $([ "$(value "$file" "permissions.$i.status")" = granted ] \
            && echo ✓ || echo ✗)  "
    done
    echo "$(say permissions): $permissions"
    echo

    if [ "$issues" -eq 0 ]; then
        say fine
        return 0
    fi
    echo "$(say count): $issues"
    for ((i = 0; i < issues; i++)); do
        echo
        echo "$((i + 1)). $(value "$file" "issues.$i.message")"
        echo "   $(say fix): $(value "$file" "issues.$i.fix")"
        local url; url=$(value "$file" "issues.$i.settingsURL")
        [ -n "$url" ] && echo "   $(say open): open \"$url\""
    done
    return 1
}

if [ "${REDOS_DOCTOR_LIBRARY:-0}" != 1 ]; then
    doctor_report "${1:-$DEFAULT_READINESS}"
fi
