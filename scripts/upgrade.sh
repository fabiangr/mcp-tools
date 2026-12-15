#!/usr/bin/env bash
# upgrade.sh - hebt Server auf die neueste Upstream-Version und vendored neu.
#
# Aufruf: scripts/upgrade.sh [name ...]    (ohne Name: alle Server)
#
# Aendert im Manifest genau eine Zeile - source.version bei npm/pypi,
# source.ref bei git - und ruft danach scripts/vendor.sh. Die Formatierung der
# Manifeste bleibt damit erhalten (kein jq-Roundtrip). Was nicht veraltet ist,
# bleibt unangetastet.

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

die() { printf 'upgrade: %s\n' "$*" >&2; exit 1; }

WANTED=("$@")
for name in "${WANTED[@]}"; do
    [[ -f $ROOT/servers/$name/mcp.json ]] || die "Manifest nicht gefunden: servers/$name/mcp.json"
done

selected() {
    local w
    for w in "${WANTED[@]}"; do
        [[ $w == "$1" ]] && return 0
    done
    return 1
}

# Bei genau einem Namen nur den abfragen, sonst alle.
if ((${#WANTED[@]} == 1)); then
    rows="$("$ROOT/scripts/outdated.sh" --tsv "${WANTED[0]}")"
else
    rows="$("$ROOT/scripts/outdated.sh" --tsv)"
fi

changed=0
while IFS=$'\t' read -r name type pinned latest status; do
    [[ -n $name ]] || continue
    if ((${#WANTED[@]})) && ! selected "$name"; then
        continue
    fi
    if [[ $status != Update ]]; then
        printf 'upgrade: %-12s bleibt bei %s%s\n' "$name" "${pinned:--}" \
            "$([[ $status == '?' ]] && echo ' (Upstream unbekannt)' || echo '')"
        continue
    fi

    case "$type" in
        npm | pypi) key=version ;;
        git) key=ref ;;
        *)
            printf 'upgrade: %s: source.type %s nicht unterstuetzt\n' "$name" "${type:--}" >&2
            continue
            ;;
    esac

    manifest="$ROOT/servers/$name/mcp.json"
    grep -qF "\"$key\": \"$pinned\"" "$manifest" ||
        die "$name: \"$key\": \"$pinned\" nicht gefunden - Manifest bitte manuell anpassen"

    printf 'upgrade: %-12s %s -> %s\n' "$name" "$pinned" "$latest"
    sed -i "s|\"$key\": \"$pinned\"|\"$key\": \"$latest\"|" "$manifest"
    [[ "$(jq -r ".source.$key" "$manifest")" == "$latest" ]] ||
        die "$name: $key im Manifest nicht aktualisiert"

    "$ROOT/scripts/vendor.sh" "$name"
    changed=$((changed + 1))
done <<<"$rows"

if ((changed == 0)); then
    printf 'upgrade: keine neuen Upstream-Versionen\n'
else
    printf 'upgrade: %d Server aktualisiert - naechster Schritt: just check\n' "$changed"
fi
