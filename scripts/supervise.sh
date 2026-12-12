#!/usr/bin/env bash
# supervise.sh - startet/stoppt alle Server als Hintergrundprozesse.
#
# Nur fuer Diagnose und manuelle Tests gedacht: echte MCP-Clients (Cline, ...)
# starten ihre Server selbst per stdio. Hier laeuft ein Supervisor, der alle
# Server als Kinder haelt - dadurch bleibt --die-with-parent wirksam und ein
# "down" raeumt garantiert alles ab.
#
# Aufruf: supervise.sh up|down|status|send <name> <json>

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
RUN="$ROOT/.run"
BASE="$ROOT/bin/mcp-sandbox"

die() { printf 'supervise: %s\n' "$*" >&2; exit 1; }

names() {
    local m
    for m in "$ROOT"/servers/*/mcp.json; do
        [[ -e $m ]] || continue
        jq -r '.name // empty' "$m"
    done
}

supervisor_pid() {
    [[ -f $RUN/supervisor.pid ]] || return 1
    local pid
    pid="$(cat "$RUN/supervisor.pid" 2>/dev/null)"
    [[ -n $pid ]] && kill -0 "$pid" 2>/dev/null && printf '%s' "$pid"
}

# ---------------------------------------------------------------- Supervisor --

pids=()

cleanup() {
    local pid
    for pid in "${pids[@]}"; do
        kill -TERM "$pid" 2>/dev/null || true
    done
    sleep 1
    for pid in "${pids[@]}"; do
        kill -KILL "$pid" 2>/dev/null || true
    done
    rm -f "$RUN"/*.pid "$RUN"/*.in
    exit 0
}

cmd_run() {
    trap cleanup TERM INT HUP
    mkdir -p "$RUN"
    # Eigene PID schreiben: setsid kann forken, "$!" in cmd_up ist dann nicht
    # verlaesslich. "$$" ist die PID dieses Prozesses.
    printf '%s' "$$" >"$RUN/supervisor.pid"
    local name pid fd
    for name in $(names); do
        rm -f "$RUN/$name.in" "$RUN/$name.pid" "$RUN/$name.log"
        mkfifo -m 600 "$RUN/$name.in"
        "$BASE" --server "$name" <"$RUN/$name.in" >"$RUN/$name.log" 2>&1 &
        pid=$!
        printf '%s' "$pid" >"$RUN/$name.pid"
        # O_RDWR auf dem FIFO blockiert nicht und haelt stdin offen,
        # solange der Supervisor lebt.
        exec {fd}<>"$RUN/$name.in"
        pids+=("$pid")
    done

    printf 'supervisor: %d Server gestartet\n' "${#pids[@]}"
    while :; do
        sleep 2
        local alive=0
        for pid in "${pids[@]}"; do
            kill -0 "$pid" 2>/dev/null && alive=1
        done
        ((alive)) || break
    done
    printf 'supervisor: alle Server beendet\n'
    rm -f "$RUN"/*.pid "$RUN"/*.in
}

# ------------------------------------------------------------------ Befehle --

cmd_status() {
    local pid name spid
    if pid="$(supervisor_pid)"; then
        printf 'Supervisor laeuft (PID %s)\n\n' "$pid"
    else
        printf 'kein Supervisor aktiv\n'
        return 0
    fi
    printf '%-14s %-7s %s\n' SERVER PID LOG
    for name in $(names); do
        spid="-"
        [[ -f $RUN/$name.pid ]] && spid="$(cat "$RUN/$name.pid")"
        if kill -0 "$spid" 2>/dev/null; then
            printf '%-14s %-7s %s\n' "$name" "$spid" "$RUN/$name.log"
        else
            printf '%-14s %-7s %s (beendet)\n' "$name" "$spid" "$RUN/$name.log"
        fi
    done
}

cmd_up() {
    local i name ready
    if supervisor_pid >/dev/null; then
        printf 'Supervisor laeuft bereits (PID %s)\n' "$(supervisor_pid)"
        cmd_status
        return 0
    fi
    mkdir -p "$RUN"
    rm -f "$RUN/supervisor.pid" "$RUN"/*.pid "$RUN"/*.in
    setsid "$0" __run >"$RUN/supervisor.log" 2>&1 </dev/null &

    # Auf die vom Supervisor selbst geschriebene PID warten, dann auf die Server.
    for i in $(seq 1 50); do
        [[ -f $RUN/supervisor.pid ]] && supervisor_pid >/dev/null && break
        sleep 0.1
    done
    if ! supervisor_pid >/dev/null; then
        printf 'Supervisor konnte nicht gestartet werden - Log:\n'
        tail -n 10 "$RUN/supervisor.log" 2>/dev/null
        return 1
    fi

    for i in $(seq 1 150); do
        ready=1
        for name in $(names); do
            [[ -f $RUN/$name.pid ]] || ready=0
        done
        ((ready)) && break
        sleep 0.2
    done
    sleep 2
    cmd_status
    for name in $(names); do
        if ! kill -0 "$(cat "$RUN/$name.pid" 2>/dev/null || echo 0)" 2>/dev/null; then
            printf '\n%s ist sofort beendet - Log:\n' "$name"
            tail -n 10 "$RUN/$name.log" 2>/dev/null
        fi
    done
}

cmd_down() {
    local name pid i alive
    # 1. Server direkt beenden - unabhaengig davon, ob der Supervisor noch lebt.
    for name in $(names); do
        [[ -f $RUN/$name.pid ]] || continue
        kill -TERM "$(cat "$RUN/$name.pid")" 2>/dev/null || true
    done

    # 2. Supervisor beenden (falls vorhanden).
    if pid="$(supervisor_pid)"; then
        kill -TERM "$pid" 2>/dev/null || true
    fi

    # 3. Auf das Ende der Server warten.
    for i in $(seq 1 50); do
        alive=0
        for name in $(names); do
            [[ -f $RUN/$name.pid ]] || continue
            kill -0 "$(cat "$RUN/$name.pid")" 2>/dev/null && alive=1
        done
        ((alive)) || break
        sleep 0.2
    done

    # 4. Reste hart beenden.
    for name in $(names); do
        [[ -f $RUN/$name.pid ]] || continue
        kill -KILL "$(cat "$RUN/$name.pid")" 2>/dev/null || true
    done
    [[ -n ${pid:-} ]] && kill -KILL "$pid" 2>/dev/null || true

    rm -f "$RUN/supervisor.pid" "$RUN"/*.pid "$RUN"/*.in
    printf 'alle Server gestoppt\n'
}

cmd_send() {
    local name="${1:-}" json="${2:-}"
    [[ -n $name && -n $json ]] || die "Aufruf: supervise.sh send <name> <json>"
    [[ -p $RUN/$name.in ]] || die "Server '$name' laeuft nicht (just up)"
    printf '%s\n' "$json" >"$RUN/$name.in"
    printf 'an %s gesendet (Antwort in %s)\n' "$name" "$RUN/$name.log"
}

case "${1:-}" in
    up) cmd_up ;;
    down) cmd_down ;;
    status) cmd_status ;;
    send) shift; cmd_send "$@" ;;
    __run) cmd_run ;;
    *) die "Aufruf: supervise.sh up|down|status|send <name> <json>" ;;
esac
