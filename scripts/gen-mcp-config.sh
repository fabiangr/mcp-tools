#!/usr/bin/env bash
# gen-mcp-config.sh - erzeugt .vscode/mcp.json aus allen exponierten Manifesten.
#
# Jeder Server mit "expose": true wird als stdio-Eintrag generiert, dessen
# command auf bin/mcp-sandbox zeigt. Die Datei ist generiert - Aenderungen
# gehoeren ins Manifest.

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/.vscode/mcp.json"

command -v jq >/dev/null 2>&1 || {
    echo "gen-mcp-config: jq fehlt" >&2
    exit 1
}

shopt -s nullglob
manifests=("$ROOT"/servers/*/mcp.json)
if ((${#manifests[@]} == 0)); then
    echo "gen-mcp-config: keine Manifeste unter servers/" >&2
    exit 1
fi

mkdir -p -- "$(dirname -- "$OUT")"

jq -s --arg cmd "$ROOT/bin/mcp-sandbox" '
    {
        servers: (
            map(select(.expose == true))
            | map({
                key: .name,
                value: {
                    type: "stdio",
                    command: $cmd,
                    args: ["--server", .name]
                }
            })
            | from_entries
        )
    }
' "${manifests[@]}" >"$OUT.tmp"

mv -- "$OUT.tmp" "$OUT"

printf 'gen-mcp-config: %s geschrieben\n' "${OUT#"$ROOT"/}"
jq -r '.servers | keys[] | "  - " + .' "$OUT"
