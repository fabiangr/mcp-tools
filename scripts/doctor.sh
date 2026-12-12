#!/usr/bin/env bash
# doctor.sh - prueft Voraussetzungen und ob die Sandbox auf diesem System laeuft.

set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
FAILED=0

ok() { printf '  ok       %s\n' "$*"; }
missing() { printf '  FEHLT    %s\n' "$*"; FAILED=1; }
note() { printf '  hinweis  %s\n' "$*"; }

printf 'mcp-tools doctor\n\nWerkzeuge:\n'
for tool in bwrap jq git python3 node npm; do
    if command -v "$tool" >/dev/null 2>&1; then
        ok "$tool ($("$tool" --version 2>&1 | head -1))"
    else
        missing "$tool"
    fi
done

printf '\nSandbox:\n'
if bwrap --unshare-all --die-with-parent --clearenv \
    --tmpfs /tmp --proc /proc --dev /dev \
    --ro-bind /usr /usr \
    --symlink usr/lib /lib --symlink usr/lib64 /lib64 --symlink usr/bin /bin \
    /usr/bin/true 2>/dev/null; then
    ok "bwrap kann eine Sandbox starten (unprivileged userns)"
else
    missing "bwrap-Sandboxstart fehlgeschlagen"
fi

if [[ -r /proc/sys/user/max_user_namespaces ]]; then
    ok "max_user_namespaces = $(cat /proc/sys/user/max_user_namespaces)"
fi

for dir in vendor data secrets; do
    if [[ -d $ROOT/$dir ]]; then
        if [[ -w $ROOT/$dir ]]; then ok "$dir/ beschreibbar"; else missing "$dir/ nicht beschreibbar"; fi
    else
        note "$dir/ existiert noch nicht"
    fi
done

printf '\nServer:\n'
shopt -s nullglob
manifests=("$ROOT"/servers/*/mcp.json)
if ((${#manifests[@]} == 0)); then
    note "keine Manifeste unter servers/"
fi
for manifest in "${manifests[@]}"; do
    name="$(jq -r '.name // empty' "$manifest" 2>/dev/null)"
    if [[ -z $name ]]; then
        missing "$(basename "$(dirname "$manifest")")/mcp.json ist ungueltig"
        continue
    fi
    kind="$(jq -r '.runtime.kind // "binary"' "$manifest")"
    if [[ -d $ROOT/vendor/$name ]]; then
        ok "$name ($kind, vendor vorhanden)"
    else
        note "$name ($kind, noch nicht vendored: just vendor $name)"
    fi
done

printf '\n'
if ((FAILED)); then
    printf 'Ergebnis: Probleme gefunden\n'
    exit 1
fi
printf 'Ergebnis: alles bereit\n'
