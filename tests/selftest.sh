#!/usr/bin/env bash
# selftest.sh - prueft Isolation und stdio-Funktion.
#
#   tests/selftest.sh            alle Tests, inkl. Handshake aller vendorten Server
#   tests/selftest.sh <name>     nur ein Server
#
# Exitcode 0 = alles gruen. Die Tests laufen ohne Netzwerkzugriff des Clients.

set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
ONLY="${1:-}"
FAILED=0
PASSED=0

pass() { printf '  ok    %s\n' "$*"; PASSED=$((PASSED + 1)); }
fail() { printf '  FAIL  %s\n' "$*"; FAILED=1; }
skip() { printf '  skip  %s\n' "$*"; }
section() { printf '\n%s\n' "$*"; }

# ------------------------------------------------------------- Voraussetzungen

section "Voraussetzungen"
if "$ROOT/scripts/doctor.sh" >/dev/null 2>&1; then
    pass "doctor: bwrap, jq und Sandboxstart"
else
    fail "doctor meldet Probleme (scripts/doctor.sh ausfuehren)"
fi

# ------------------------------------------------------------------- Isolation

section "Isolation (kein Home, kein Netz, data schreibbar)"
probe_out="$("$ROOT/bin/mcp-sandbox" --manifest "$ROOT/tests/fixtures/probe-nonet.json" 2>&1)"
probe_rc=$?
if ((probe_rc == 0)); then
    pass "alle Sandbox-Assertions (tests/fixtures/probe.sh)"
else
    fail "Sandbox-Assertions: ${probe_out:-keine Ausgabe}"
fi

# ---------------------------------------------------------------------- stdio

section "stdio-Durchreichung"
echo_out="$(printf 'ping\n' | "$ROOT/bin/mcp-sandbox" --manifest "$ROOT/tests/fixtures/echo.json" 2>&1)"
if [[ $echo_out == "ping" ]]; then
    pass "stdin/stdout/stderr bleiben erhalten"
else
    fail "stdio erwartet 'ping', erhalten: '${echo_out:-nichts}'"
fi

# ------------------------------------------------------- MCP-Handshake je Server

INIT='{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"selftest","version":"1.0"}}}'
INITED='{"jsonrpc":"2.0","method":"notifications/initialized"}'
LIST='{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}'

handshake() {
    local name="$1" out err rc tools

    err="$(mktemp)"
    out="$(
        {
            printf '%s\n' "$INIT" "$INITED" "$LIST"
            sleep 4
        } | timeout 60 "$ROOT/bin/mcp-sandbox" --server "$name" 2>"$err"
    )"
    rc=$?

    if ((rc != 0)); then
        fail "$name: Prozess endete mit $rc ($(tail -1 "$err"))"
        rm -f "$err"
        return
    fi

    tools="$(printf '%s\n' "$out" | jq -r 'select(.id == 2) | .result.tools[].name' 2>/dev/null)"
    rm -f "$err"

    if [[ -z $tools ]]; then
        fail "$name: keine tools/list-Antwort"
    else
        pass "$name: $(printf '%s' "$tools" | tr '\n' ' ')"
    fi
}

section "MCP-Handshake (initialize + tools/list)"
shopt -s nullglob
found=0
for manifest in "$ROOT"/servers/*/mcp.json; do
    name="$(jq -r '.name // empty' "$manifest")"
    [[ -n $name ]] || continue
    [[ -n $ONLY && $ONLY != "$name" ]] && continue
    found=1
    if [[ ! -d $ROOT/vendor/$name ]]; then
        skip "$name: nicht vendored (just vendor $name)"
        continue
    fi
    handshake "$name"
done
if ((found == 0)); then
    skip "keine Server-Manifeste gefunden"
fi

# ------------------------------------------------------------------- Ergebnis

printf '\n'
if ((FAILED)); then
    printf 'Ergebnis: %d bestanden, Fehler vorhanden\n' "$PASSED"
    exit 1
fi
printf 'Ergebnis: %d bestanden\n' "$PASSED"
