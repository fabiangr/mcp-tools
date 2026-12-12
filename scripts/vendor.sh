#!/usr/bin/env bash
# vendor.sh - installiert einen Upstream-MCP-Server nach vendor/<name>/.
#
# Trennung von Build und Runtime:
#   * hier: Netzwerk erlaubt, Schreibzugriff auf vendor/ (upstream Code holen)
#   * mcp-sandbox: kein Netz (ausser Manifest erlaubt es), vendor/ nur lesbar
#
# Aufruf: scripts/vendor.sh <name> [--show-tags]

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

die() { printf 'vendor: %s\n' "$*" >&2; exit 1; }

SHOW_TAGS=0
NAME=""
while (($#)); do
    case "$1" in
        --show-tags) SHOW_TAGS=1; shift ;;
        -*) die "unbekannte Option: $1" ;;
        *)
            [[ -z $NAME ]] || die "nur ein Server pro Aufruf"
            NAME="$1"
            shift
            ;;
    esac
done

# Ohne Name: alle Server nacheinander vendoren.
if [[ -z $NAME ]]; then
    [[ $SHOW_TAGS == 0 ]] || die "--show-tags braucht einen Servernamen"
    shopt -s nullglob
    manifests=("$ROOT"/servers/*/mcp.json)
    ((${#manifests[@]})) || die "keine Manifeste unter servers/"
    for m in "${manifests[@]}"; do
        n="$(jq -r '.name // empty' "$m")"
        [[ -n $n ]] || die "$(basename "$(dirname "$m")")/mcp.json ohne name"
        "$0" "$n"
    done
    exit 0
fi

MANIFEST="$ROOT/servers/$NAME/mcp.json"
[[ -f $MANIFEST ]] || die "Manifest nicht gefunden: $MANIFEST"

command -v jq >/dev/null 2>&1 || die "jq fehlt (sudo dnf install jq)"
command -v git >/dev/null 2>&1 || die "git fehlt"

KIND="$(jq -r '.runtime.kind // "binary"' "$MANIFEST")"
TYPE="$(jq -r '.source.type // empty' "$MANIFEST")"
URL="$(jq -r '.source.url // empty' "$MANIFEST")"
REF="$(jq -r '.source.ref // empty' "$MANIFEST")"
PKG="$(jq -r '.source.package // empty' "$MANIFEST")"
VER="$(jq -r '.source.version // empty' "$MANIFEST")"

VENDOR="$ROOT/vendor/$NAME"

resolve_commit() {
    local sha=""
    # annotated tag: ^{} liefert den Commit, nicht das Tag-Objekt
    sha="$(git ls-remote "$URL" "refs/tags/$REF^{}" 2>/dev/null | awk 'NR==1{print $1}')"
    [[ -n $sha ]] || sha="$(git ls-remote "$URL" "refs/tags/$REF" 2>/dev/null | awk 'NR==1{print $1}')"
    [[ -n $sha ]] || sha="$(git ls-remote "$URL" "refs/heads/$REF" 2>/dev/null | awk 'NR==1{print $1}')"
    printf '%s' "$sha"
}

printf 'vendor: %s (%s, kind=%s)\n' "$NAME" "$TYPE" "$KIND"

rm -rf -- "$VENDOR"
mkdir -p -- "$VENDOR"

PACKAGES='[]'

case "$KIND" in
    python)
        command -v python3 >/dev/null 2>&1 || die "python3 fehlt"
        python3 -m venv "$VENDOR/venv" || die "venv konnte nicht erstellt werden"
        "$VENDOR/venv/bin/pip" install --quiet --upgrade pip

        case "$TYPE" in
            git)
                [[ -n $URL && -n $REF ]] || die "source.url und source.ref sind Pflicht"
                "$VENDOR/venv/bin/pip" install --quiet --disable-pip-version-check \
                    "git+${URL}@${REF}"
                ;;
            pypi)
                [[ -n $PKG && -n $VER ]] || die "source.package und source.version sind Pflicht"
                "$VENDOR/venv/bin/pip" install --quiet --disable-pip-version-check \
                    "${PKG}==${VER}"
                ;;
            *) die "source.type '$TYPE' passt nicht zu runtime.kind 'python'" ;;
        esac

        PACKAGES="$("$VENDOR/venv/bin/pip" freeze --exclude-editable |
            jq -R -s 'split("\n") | map(select(length > 0))')"
        ;;
    node)
        command -v npm >/dev/null 2>&1 || die "npm fehlt"
        NODE_PREFIX="$VENDOR"
        case "$TYPE" in
            npm)
                [[ -n $PKG && -n $VER ]] || die "source.package und source.version sind Pflicht"
                npm install --prefix "$VENDOR" --no-audit --no-fund --omit=dev \
                    "${PKG}@${VER}"
                ;;
            git)
                [[ -n $URL && -n $REF ]] || die "source.url und source.ref sind Pflicht"
                NODE_PREFIX="$VENDOR/app"
                git clone --quiet --depth 1 --branch "$REF" "$URL" "$VENDOR/app"
                (
                    cd "$VENDOR/app"
                    npm install --no-audit --no-fund --omit=dev
                )
                ;;
            *) die "source.type '$TYPE' passt nicht zu runtime.kind 'node'" ;;
        esac
        # Provenienz wie bei Python: installierte Abhaengigkeiten mit Version.
        # "npm ls --long" liefert je Zeile "pfad:name@version"; die erste Zeile
        # ist das Projekt selbst und faellt weg.
        PACKAGES="$(jq -R -s 'split("\n") | map(select(length > 0))' \
            < <(npm ls --all --parseable --long --prefix "$NODE_PREFIX" 2>/dev/null |
                tail -n +2 | sed 's/^[^:]*://' | sort -u))"
        ;;
    binary)
        case "$TYPE" in
            git)
                [[ -n $URL && -n $REF ]] || die "source.url und source.ref sind Pflicht"
                git clone --quiet --depth 1 --branch "$REF" "$URL" "$VENDOR/app"
                ;;
            *) die "source.type '$TYPE' passt nicht zu runtime.kind 'binary'" ;;
        esac
        ;;
    *) die "unbekannter runtime.kind '$KIND'" ;;
esac

COMMIT=""
[[ $TYPE == git ]] && COMMIT="$(resolve_commit)"

# Node-Version wie zur Laufzeit bestimmen: runtime.node hat Vorrang vor dem
# System-Node (siehe mcp-sandbox). Sonst wuerde .lock.json eine falsche
# Version beschreiben.
NODE_BIN="$(jq -r '.runtime.node // empty' "$MANIFEST")"
[[ -n $NODE_BIN ]] || NODE_BIN="$(command -v node || true)"
NODE_VER="-"
if [[ -n $NODE_BIN && -x $NODE_BIN ]]; then
    NODE_VER="$("$NODE_BIN" -v 2>/dev/null || echo '-')"
fi

LOCKS="$ROOT/servers/$NAME/.lock.json"
jq -n \
    --arg name "$NAME" \
    --arg type "$TYPE" \
    --arg url "$URL" \
    --arg ref "$REF" \
    --arg package "$PKG" \
    --arg version "$VER" \
    --arg commit "$COMMIT" \
    --arg kind "$KIND" \
    --arg built_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg python "$(python3 -V 2>&1 | awk '{print $2}')" \
    --arg node "$NODE_VER" \
    --argjson packages "$PACKAGES" \
    '{
        name: $name,
        runtime: { kind: $kind, python: $python, node: $node },
        source: ({ type: $type } + (if $url != "" then { url: $url } else {} end)
                 + (if $ref != "" then { ref: $ref } else {} end)
                 + (if $package != "" then { package: $package } else {} end)
                 + (if $version != "" then { version: $version } else {} end)
                 + (if $commit != "" then { commit: $commit } else {} end)),
        built_at: $built_at,
        packages: $packages
    }' >"$LOCKS"

printf 'vendor: installiert in %s\n' "$VENDOR"
printf 'vendor: Provenienz in %s\n' "$LOCKS"
printf 'vendor: naechster Schritt: just check %s\n' "$NAME"

if [[ $SHOW_TAGS == 1 && $TYPE == git ]]; then
    printf '\nvendor: verfuegbare Upstream-Tags (neueste zuletzt):\n'
    git ls-remote --tags --refs "$URL" 2>/dev/null |
        sed 's#.*refs/tags/##' | sort -V | tail -5
fi
