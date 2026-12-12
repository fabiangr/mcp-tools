#!/bin/sh
# Laeuft INNERHALB der Sandbox (kein Netz, data/ schreibbar).
# Jede verletzte Annahme beendet das Skript mit Exitcode != 0.
set -eu

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

[ "$HOME" = "/home/mcp" ] || fail "HOME ist '$HOME', erwartet /home/mcp"
[ "$(pwd)" = "/data" ] || fail "Arbeitsverzeichnis ist $(pwd), erwartet /data"

# /home/fabi existiert nur als leeres Parent-Verzeichnis fuer den data/-Bind.
# Entscheidend ist, dass keine Inhalte des echten Homes sichtbar sind.
# Hinweis: Diese Pfade sind maschinenspezifisch. Auf einem System mit anderem
# Benutzer existieren sie nicht, und die Checks laufen ins Leere.
for path in /home/fabi/.ssh /home/fabi/.bashrc /home/fabi/.config \
    /home/fabi/Projekte/mcp-tools/.git /home/fabi/Projekte/mcp-tools/justfile; do
    [ ! -e "$path" ] || fail "$path ist sichtbar"
done

[ ! -e /root ] || fail "/root ist sichtbar"
[ ! -e /etc/shadow ] || fail "/etc/shadow ist vorhanden"
[ ! -e /home/mcp/.ssh ] || fail "~/.ssh existiert in der Sandbox"

if [ -w /usr ]; then
    fail "/usr ist beschreibbar"
fi

touch /data/probe || fail "/data ist nicht beschreibbar"
[ -f /data/probe ] || fail "/data/probe wurde nicht angelegt"

if command -v python3 >/dev/null 2>&1; then
    if python3 -c 'import socket; socket.create_connection(("1.1.1.1", 443), timeout=2)' 2>/dev/null; then
        fail "Netzwerk ist erreichbar, obwohl network=false"
    fi
fi

echo "hello-stdio"
