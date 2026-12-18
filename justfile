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

# Upstream-Server nach vendor/<name>/ installieren (ohne Name: alle)
vendor name='':
    @{{root}}/scripts/vendor.sh {{name}}

# Neuere Upstream-Versionen anzeigen, ohne etwas zu ändern (ohne Name: alle)
outdated name='':
    @{{root}}/scripts/outdated.sh {{name}}

# Server auf die neueste Upstream-Version heben und neu installieren
upgrade name='':
    @{{root}}/scripts/upgrade.sh {{name}}

# Isolationstests und Server-Handshake ausführen (optional: nur ein Server)
check name='':
    @{{root}}/tests/selftest.sh {{name}}

# Server in die Cline-Config eintragen (mergt, ersetzt nicht)
cline-config:
    @{{root}}/scripts/gen-cline-config.sh

# Server als Extensions in die goose-Config eintragen (mergt, ersetzt nicht)
goose-config:
    @{{root}}/scripts/gen-goose-config.sh

# Nur anzeigen, was goose-config schreiben würde
goose-config-dry:
    @{{root}}/scripts/gen-goose-config.sh --dry-run

# Server direkt in der Sandbox starten (Debugging, ohne Client)
run name *ARGS:
    @{{root}}/bin/mcp-sandbox --server {{name}} {{ARGS}}
