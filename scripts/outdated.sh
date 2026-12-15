#!/usr/bin/env bash
# outdated.sh - vergleicht die gepinnten Versionen mit den Upstream-Versionen.
#
# Aufruf: scripts/outdated.sh [--tsv] [name]
#
#   ohne Optionen   Tabelle NAME TYPE PINNED LATEST STATUS
#   --tsv           eine Zeile je Server, Felder mit Tab getrennt (fuer upgrade.sh)
#
# Liest nur die Manifeste und fragt die Quelle ab: npm-Registry, PyPI-JSON-API
# oder git ls-remote. Es wird nichts installiert und nichts geaendert.
# STATUS "?" heisst: Upstream nicht erreichbar oder kein passendes Tag gefunden.

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

die() { printf 'outdated: %s\n' "$*" >&2; exit 1; }

TSV=0
NAME=""
while (($#)); do
    case "$1" in
        --tsv) TSV=1; shift ;;
        -*) die "unbekannte Option: $1" ;;
        *)
            [[ -z $NAME ]] || die "nur ein Server pro Aufruf"
            NAME="$1"
            shift
            ;;
    esac
done

command -v jq >/dev/null 2>&1 || die "jq fehlt (sudo dnf install jq)"
[[ -z $NAME || -f $ROOT/servers/$NAME/mcp.json ]] ||
    die "Manifest nicht gefunden: servers/$NAME/mcp.json"

# ----------------------------------------------------- Upstream-Version holen --

npm_latest() {
    command -v npm >/dev/null 2>&1 || return 1
    npm view --silent "$1" version 2>/dev/null | tr -d '\r\n'
}

pypi_latest() {
    command -v python3 >/dev/null 2>&1 || return 1
    python3 - "$1" <<'PY' 2>/dev/null
import json
import sys
import urllib.request

url = f"https://pypi.org/pypi/{sys.argv[1]}/json"
with urllib.request.urlopen(url, timeout=15) as resp:
    print(json.load(resp)["info"]["version"])
PY
}

# Neuestes stabiles Tag. Vorabversionen (alpha/beta/rc/pre) zaehlen nicht:
# ein Update soll nicht versehentlich auf einen Release-Kandidaten springen.
git_latest() {
    command -v git >/dev/null 2>&1 || return 1
    local tags
    tags="$(git ls-remote --tags --refs "$1" 2>/dev/null)" || return 1
    printf '%s\n' "$tags" |
        sed -n 's#.*refs/tags/##p' |
        grep -E '^v?[0-9]+(\.[0-9]+)*(-[0-9A-Za-z.]+)?$' |
        grep -vE '(^|[.-])(alpha|beta|rc|pre)([.-]|$)' |
        sort -V |
        tail -n 1
}

# "v1.2.3" und "1.2.3" sind dieselbe Version.
same_version() { [[ "${1#v}" == "${2#v}" ]]; }

# ------------------------------------------------------------------- Vergleich --

row() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5"; }

shopt -s nullglob
manifests=("$ROOT"/servers/*/mcp.json)
((${#manifests[@]})) || die "keine Manifeste unter servers/"

{
    ((TSV)) || row NAME TYPE PINNED LATEST STATUS
    for m in "${manifests[@]}"; do
        n="$(jq -r '.name // empty' "$m")"
        [[ -n $n ]] || die "$(basename "$(dirname "$m")")/mcp.json ohne name"
        [[ -z $NAME || $NAME == "$n" ]] || continue

        t="$(jq -r '.source.type // empty' "$m")"
        pinned="$(jq -r '.source.version // .source.ref // empty' "$m")"
        case "$t" in
            npm) latest="$(npm_latest "$(jq -r '.source.package // empty' "$m")" || true)" ;;
            pypi) latest="$(pypi_latest "$(jq -r '.source.package // empty' "$m")" || true)" ;;
            git) latest="$(git_latest "$(jq -r '.source.url // empty' "$m")" || true)" ;;
            *) latest="" ;;
        esac

        if [[ -z $pinned || -z $latest ]]; then
            status='?'
        elif same_version "$pinned" "$latest"; then
            status='aktuell'
        else
            status='Update'
        fi

        row "$n" "$t" "$pinned" "$latest" "$status"
    done
} | if ((TSV)); then cat; else column -t -s $'\t'; fi
