#!/usr/bin/env bash
# gen-cline-config.sh - traegt alle exponierten Server in die Cline-Config ein.
#
# Die Cline-Config gehoert dem Client und enthaelt ggf. weitere Server
# (z. B. das JetBrains-Plugin). Es wird deshalb gemerged, nie ersetzt.
# Ein bereits gesetztes autoApprove bleibt erhalten (Auto-Approval pro Tool).
#
# Pfad ueberschreibbar mit CLINE_MCP_SETTINGS.

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="${CLINE_MCP_SETTINGS:-$HOME/.cline/data/settings/cline_mcp_settings.json}"

die() { printf 'gen-cline-config: %s\n' "$*" >&2; exit 1; }

command -v jq >/dev/null 2>&1 || die "jq fehlt"
[[ -f $TARGET ]] || die "Cline-Config nicht gefunden: $TARGET (Pfad mit CLINE_MCP_SETTINGS setzen)"
jq -e . "$TARGET" >/dev/null 2>&1 || die "Cline-Config ist kein gueltiges JSON: $TARGET"

shopt -s nullglob
manifests=("$ROOT"/servers/*/mcp.json)
((${#manifests[@]})) || die "keine Manifeste unter servers/"

cp -a -- "$TARGET" "$TARGET.bak-$(date +%Y%m%d-%H%M%S)"
# Nur die fuenf juengsten Backups behalten.
shopt -s nullglob
backups=("$TARGET".bak-*)
if ((${#backups[@]} > 5)); then
    printf '%s\n' "${backups[@]}" | sort -r | tail -n +6 | xargs -r -d '\n' rm -f --
fi

jq --arg cmd "$ROOT/bin/mcp-sandbox" \
    --slurpfile manifests <(jq -s '.' "${manifests[@]}") '
        . as $cfg
        | reduce ($manifests[0][] | select(.expose == true)) as $m ($cfg;
            .mcpServers[$m.name] = (
                (.mcpServers[$m.name] // {})
                | {
                    command: $cmd,
                    args: ["--server", $m.name],
                    disabled: false,
                    autoApprove: (.autoApprove // [])
                  }
            ))
    ' "$TARGET" >"$TARGET.tmp"

jq -e . "$TARGET.tmp" >/dev/null || die "Ergebnis ist kein gueltiges JSON"
mv -- "$TARGET.tmp" "$TARGET"

printf 'gen-cline-config: %s aktualisiert\n' "$TARGET"
jq -r '.mcpServers | keys[] | "  - " + .' "$TARGET"
printf 'In Cline die MCP-Server neu laden, damit die Aenderung greift.\n'
