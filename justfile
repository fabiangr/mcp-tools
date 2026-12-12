set shell := ["bash", "-euo", "pipefail", "-c"]

root := justfile_directory()

_default:
    @just --list

# Alle Server mit Quelle und Runtime anzeigen
list:
    @{ \
        printf 'NAME\tKIND\tREF\tDESCRIPTION\n'; \
        for m in "{{root}}"/servers/*/mcp.json; do \
            [ -e "$m" ] || continue; \
            jq -r '"\(.name)\t\(.runtime.kind)\t\(.source.type):\(.source.ref // .source.version // "-")\t\(.description // "")"' "$m"; \
        done; \
    } | column -t -s $'\t'

# Systemvoraussetzungen und Sandbox-Fähigkeit prüfen
doctor:
    @{{root}}/scripts/doctor.sh

# Isolationstests und Server-Handshake ausführen (optional: nur ein Server)
check name='':
    @{{root}}/tests/selftest.sh {{name}}

# Upstream-Server nach vendor/<name>/ installieren (rebuild)
vendor name:
    @{{root}}/scripts/vendor.sh {{name}}

# Wie vendor, zeigt danach die verfügbaren Upstream-Tags
update name:
    @{{root}}/scripts/vendor.sh {{name}} --show-tags

# .vscode/mcp.json aus allen exponierten Manifesten erzeugen
mcp-config:
    @{{root}}/scripts/gen-mcp-config.sh

# Server in die Cline-Config eintragen (mergt, ersetzt nicht)
cline-config:
    @{{root}}/scripts/gen-cline-config.sh

# Server direkt in der Sandbox starten (Debugging, ohne Client)
run name *ARGS:
    @{{root}}/bin/mcp-sandbox --server {{name}} {{ARGS}}

# Alle Server als Hintergrundprozesse starten (nur fuer Diagnose/Tests)
up:
    @{{root}}/scripts/supervise.sh up

# Alle Hintergrundprozesse stoppen
down:
    @{{root}}/scripts/supervise.sh down

# Laufende Hintergrundprozesse anzeigen
status:
    @{{root}}/scripts/supervise.sh status

# Log eines laufenden Servers verfolgen
logs name:
    @tail -n 40 -f {{root}}/.run/{{name}}.log

# JSON-RPC-Nachricht an einen laufenden Server senden
send name json:
    @{{root}}/scripts/supervise.sh send {{name}} {{quote(json)}}
