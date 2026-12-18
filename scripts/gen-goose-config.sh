#!/usr/bin/env bash
# gen-goose-config.sh - traegt alle exponierten Server als Extensions in die
# goose-Config ein.
#
# Die goose-Config gehoert dem Client und enthaelt weitere Extensions
# (builtin/platform wie developer, skills, tom) sowie Provider-Einstellungen.
# Es wird deshalb gemergt, nie ersetzt: bestehende Schluessel bleiben erhalten.
# Pro Extension werden nur die Transportfelder gesetzt (type, cmd, args); ein
# vorhandenes timeout/enabled/description wird respektiert, damit manuelle
# Anpassungen einen erneuten Lauf ueberleben.
#
# Pfad ueberschreibbar mit GOOSE_CONFIG (Standard: ~/.config/goose/config.yaml).
#
# Hinweis: Die Datei wird per PyYAML neu geschrieben. Kommentare und
# Sonderformatierung gehen dabei verloren; deshalb wird vorher ein Backup
# angelegt und ein unveraenderter Stand nicht geschrieben.
#
# Aufruf:
#   scripts/gen-goose-config.sh [--dry-run] [--timeout N]

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="${GOOSE_CONFIG:-$HOME/.config/goose/config.yaml}"
SANDBOX="$ROOT/bin/mcp-sandbox"
DEFAULT_TIMEOUT=300

DRY_RUN=0
TIMEOUT="$DEFAULT_TIMEOUT"

die() { printf 'gen-goose-config: %s\n' "$*" >&2; exit 1; }
note() { printf 'gen-goose-config: %s\n' "$*" >&2; }

usage() {
    cat <<'EOF'
Usage: gen-goose-config.sh [OPTIONEN]

Traegt alle Server mit "expose": true aus servers/<name>/mcp.json als
stdio-Extensions in die goose-Config ein (merged, ersetzt nicht).

Optionen:
  --dry-run       Ergebnis auf stdout ausgeben, nichts schreiben
  --timeout N     Timeout in Sekunden fuer neue Extensions (Standard: 300)
  -h, --help      Diese Hilfe anzeigen

Umgebung:
  GOOSE_CONFIG    Pfad zur goose-Config (Standard: ~/.config/goose/config.yaml)
EOF
}

while (($#)); do
    case "$1" in
        --dry-run) DRY_RUN=1; shift ;;
        --timeout)
            [[ $# -ge 2 ]] || die "--timeout braucht eine Zahl"
            TIMEOUT="$2"; shift 2
            ;;
        -h | --help) usage; exit 0 ;;
        *) die "unbekannte Option: $1 (siehe --help)" ;;
    esac
done

[[ $TIMEOUT =~ ^[0-9]+$ ]] || die "timeout muss eine ganze Zahl sein: $TIMEOUT"

command -v python3 >/dev/null 2>&1 || die "python3 fehlt"
python3 -c 'import yaml' 2>/dev/null || die "PyYAML fehlt (sudo dnf install python3-pyyaml)"
[[ -x $SANDBOX ]] || die "Wrapper nicht ausfuehrbar: $SANDBOX"

shopt -s nullglob
manifests=("$ROOT"/servers/*/mcp.json)
((${#manifests[@]})) || die "keine Manifeste unter servers/"

if [[ $DRY_RUN == 0 ]]; then
    [[ -f $TARGET ]] || die "goose-Config nicht gefunden: $TARGET (Pfad mit GOOSE_CONFIG setzen)"
    [[ -r $TARGET && -w $TARGET ]] || die "goose-Config nicht lesbar/schreibbar: $TARGET"
fi

if [[ -f $TARGET ]] && grep -qE '^[[:space:]]*#' "$TARGET"; then
    note "Hinweis: $TARGET enthaelt Kommentare - PyYAML schreibt sie nicht zurueck (Backup wird angelegt)"
fi

WORK="$(mktemp -d)"
trap 'rm -rf -- "$WORK"' EXIT

# Merge: YAML laden, nur die exponierten Eintraege anfassen, Ergebnis nach
# $WORK/out.yaml schreiben und einen Bericht als JSON auf stdout ausgeben.
REPORT="$(
    python3 - "$ROOT" "$TARGET" "$TIMEOUT" "$SANDBOX" "$WORK/out.yaml" "${manifests[@]}" <<'PY'
import json
import os
import sys

import yaml

root, target, timeout, sandbox, out_path = sys.argv[1:6]
timeout = int(timeout)
manifests = [json.load(open(path, encoding="utf-8")) for path in sys.argv[6:]]

if os.path.isfile(target):
    with open(target, encoding="utf-8") as fh:
        config = yaml.safe_load(fh) or {}
else:
    config = {}
if not isinstance(config, dict):
    sys.exit("goose-Config ist kein YAML-Mapping")

extensions = config.get("extensions")
if extensions is None:
    extensions = config["extensions"] = {}
if not isinstance(extensions, dict):
    sys.exit("'extensions' in der goose-Config ist kein Mapping")

missing_vendor, added, updated, kept = [], [], [], []
for manifest in manifests:
    if manifest.get("expose") is not True:
        continue
    name = manifest["name"]
    existing = extensions.get(name)
    if existing is not None and not isinstance(existing, dict):
        sys.exit(f"Extension '{name}' ist kein Mapping")

    entry = dict(existing or {})
    before = dict(entry)

    entry.setdefault("enabled", True)
    entry.setdefault("timeout", timeout)
    entry.setdefault("description", manifest.get("description", ""))
    entry["type"] = "stdio"
    entry["name"] = name
    entry["cmd"] = sandbox
    entry["args"] = ["--server", name]

    if existing is None:
        added.append(name)
    elif entry != before:
        updated.append(name)
    else:
        kept.append(name)
    extensions[name] = entry

    if not os.path.isdir(os.path.join(root, "vendor", name)):
        missing_vendor.append(name)

# Server mit expose != true, die aber (noch) in der Config stehen.
hidden = sorted(
    m["name"]
    for m in manifests
    if m.get("expose") is not True and m.get("name") in extensions
)

with open(out_path, "w", encoding="utf-8") as fh:
    yaml.safe_dump(
        config,
        fh,
        sort_keys=False,
        default_flow_style=False,
        allow_unicode=True,
        indent=2,
        width=4096,
    )

print(
    json.dumps(
        {
            "added": added,
            "updated": updated,
            "kept": kept,
            "missing_vendor": missing_vendor,
            "hidden": hidden,
        }
    )
)
PY
)"

list_json() { jq -r --arg k "$1" '.[$k] | if length == 0 then "" else join(", ") end'; }

for key in added updated kept; do
    value="$(printf '%s' "$REPORT" | list_json "$key")"
    [[ -n $value ]] && printf '  %-14s %s\n' "$key:" "$value" >&2
done

hidden="$(printf '%s' "$REPORT" | list_json hidden)"
[[ -n $hidden ]] && note "Hinweis: in der Config vorhanden, aber nicht exponiert: $hidden"

missing="$(printf '%s' "$REPORT" | list_json missing_vendor)"
[[ -n $missing ]] && note "Hinweis: nicht vendored, Start scheitert bis 'just vendor <name>': $missing"

if [[ $DRY_RUN == 1 ]]; then
    cat -- "$WORK/out.yaml"
    note "--dry-run: nichts geschrieben"
    exit 0
fi

if [[ -f $TARGET ]] && cmp -s -- "$WORK/out.yaml" "$TARGET"; then
    note "keine Aenderung, $TARGET bleibt unberuehrt"
    exit 0
fi

[[ -f $TARGET ]] && cp -a -- "$TARGET" "$TARGET.bak-$(date +%Y%m%d-%H%M%S)"

# Nur die fuenf juengsten Backups behalten.
shopt -s nullglob
backups=("$TARGET".bak-*)
if ((${#backups[@]} > 5)); then
    printf '%s\n' "${backups[@]}" | sort -r | tail -n +6 | xargs -r -d '\n' rm -f --
fi

mv -- "$WORK/out.yaml" "$TARGET"
printf 'gen-goose-config: %s aktualisiert\n' "$TARGET"
printf 'Naechster Schritt: goose neu starten, damit die Extensions geladen werden.\n'
