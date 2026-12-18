# mcp-tools

MCP-Server lokal und isoliert betreiben — ohne Docker, mit stdio.

[![Platform: Linux](https://img.shields.io/badge/platform-Linux-informational)](https://github.com/fabiangr/mcp-tools)
[![Sandbox: bubblewrap](https://img.shields.io/badge/sandbox-bubblewrap-blueviolet)](https://github.com/containers/bubblewrap)
[![Transport: stdio](https://img.shields.io/badge/transport-stdio-informational)](https://modelcontextprotocol.io)
[![Status: experimentell](https://img.shields.io/badge/status-experimentell-orange)](#grenzen)
[![License: MIT](https://img.shields.io/badge/license-MIT-green.svg)](LICENSE)

**Repository:** https://github.com/fabiangr/mcp-tools

Jeder Server ist ein **Manifest** (`servers/<name>/mcp.json`), kein eigenes Skript:
`bin/mcp-sandbox` baut daraus einen bubblewrap-Aufruf und startet den Server so, dass
`stdin`/`stdout` unverändert beim Client ankommen.

- **Isoliert:** kein Netz (außer das Manifest erlaubt es), kein `~`, kein `~/.ssh`, kein D-Bus —
  solange das Manifest keine Pfade freigibt. `rw`/`rootRo` erweitern den Zugriff bewusst
  (siehe `filesystem` und `git`, die das Dateisystem und `/home` einbinden).
- **Reproduzierbar:** Upstream-Code wird mit festen Versionen nach `vendor/` geholt und zur
  Laufzeit nur lesend eingebunden; `.lock.json` hält Version, Commit und Paketliste fest.
- **Client-agnostisch:** funktioniert mit jedem MCP-Client über stdio; getestet mit Cline.
- **Erweiterbar:** ein neuer Server = ein Manifest. Am Wrapper ändert sich nichts.

```
MCP-Client (Cline, …)  ──stdio──▶  bin/mcp-sandbox  ──▶  bubblewrap  ──▶  Server
                                        │                                   │
                                        └── Manifest + Secrets (Host)       └── /srv (ro), /data (rw)
```

## Inhalt

- [Was ist das?](#was-ist-das)
- [Voraussetzungen](#voraussetzungen)
- [Installation](#installation)
- [Quickstart](#quickstart)
- [Tool-Auswahl (MCP-Vorrang)](#tool-auswahl-mcp-vorrang)
- [Design](#design)
- [Server](#server)
- [Struktur](#struktur)
- [Manifest](#manifest)
- [Neuen Server einbinden](#neuen-server-einbinden)
- [Upstream aktualisieren](#upstream-aktualisieren)
- [Referenzserver im Detail](#referenzserver-im-detail)
- [Sandbox im Detail](#sandbox-im-detail)
- [Secrets](#secrets)
- [Befehle](#befehle)
- [Client-Anbindung](#client-anbindung)
- [Fehlerbehebung](#fehlerbehebung)
- [Grenzen](#grenzen)
- [Mitmachen](#mitmachen)
- [Lizenz](#lizenz)

## Was ist das?

[MCP (Model Context Protocol)](https://modelcontextprotocol.io) ist der Standard, über den
Coding-Agenten wie Cline externe Werkzeuge ansprechen — Dateien, Git, Web, Notizen.

`mcp-tools` betreibt solche Server **lokal und isoliert**: Statt sie ungeschützt im
Benutzerkonto zu starten (mit vollem Zugriff auf `~`, `~/.ssh`, Netz und Agenten), läuft jeder
Server in einer eigenen bubblewrap-Sandbox. Der Transport bleibt stdio: Der Client spricht
direkt mit dem Serverprozess — kein Port, kein Proxy, kein Container.

## Voraussetzungen

Linux mit unprivilegierten user namespaces; entwickelt und getestet auf Fedora.

| Werkzeug | Wofür | Hinweis |
|---|---|---|
| `bubblewrap` (`bwrap`) | Sandbox | muss ohne Root eine Sandbox starten können |
| `just` | Task-Runner | alle Befehle stehen im `justfile` |
| `jq` | Manifeste, Configs, Lock-Dateien | wird von allen Skripten genutzt |
| `git` | Vendor | Quellen nach `vendor/` holen |
| `python3` ≥ 3.12 | Python-Server | inkl. `venv`/`pip` (Paket `python3-venv`, `python3-pip`) |
| `node` + `npm` ≥ 24 | Node-Server | Node-Version aus `.lock.json` beachten |

```bash
# Fedora
sudo dnf install bubblewrap jq just git python3 nodejs npm

# Debian/Ubuntu (just ggf. über den Paketmanager oder als Release-Binary)
sudo apt install bubblewrap jq git python3-venv python3-pip nodejs npm
```

Die Node-Manifeste pinnen `/usr/bin/node-24`, weil `filesystem` und `memory` **Node ≥ 24**
verlangen. Auf Systemen mit anderem Pfad `runtime.node` im Manifest anpassen oder das Feld
weglassen, damit `node` aus dem `PATH` genommen wird. `just doctor` prüft alle Werkzeuge und
testet einen echten Sandboxstart.

## Installation

```bash
git clone https://github.com/fabiangr/mcp-tools.git
cd mcp-tools
just doctor    # Voraussetzungen, bwrap, Vendor-Status
just vendor    # Upstream-Code nach vendor/ holen (braucht Netz)
just check     # Isolationstests + MCP-Handshake je Server
```

`vendor/`, `data/` und `secrets/` sind nicht versioniert und entstehen ausschließlich lokal.

## Quickstart

```bash
just list              # Server, Quelle, Runtime
just run scraper-mcp   # Server direkt in der Sandbox starten (Debugging)
just cline-config      # exponierte Server in die Cline-Config eintragen
just goose-config      # exponierte Server in die goose-Config eintragen
```

Danach im Client die MCP-Server neu laden. Für einen ersten Test ohne Client:

```bash
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1.0"}}}' \
  | just run memory
```

## Tool-Auswahl (MCP-Vorrang)

Das Projekt folgt einer einfachen Regel: **erst den passenden MCP-Server nutzen, dann die
eingebauten Werkzeuge des Agenten.** Die MCP-Server laufen in der Sandbox und sind auditierbar;
`read_files`, `editor`, `run_commands`, `search_codebase` und `fetch_web_content` bleiben
Fallback für alles, was kein Server abdeckt.

| Aufgabe | MCP-Server |
|---|---|
| Dateien im geöffneten PyCharm-Projekt | `jetbrains-pycharm__*` (`read_file`, `search_file`, `search_text`, `apply_patch`) |
| Dateien außerhalb, projektübergreifend | eingebaute Werkzeuge (`read_files`, `editor`, `run_commands`) |
| Git (Status, Diff, Log, Commit) | `git__*` |
| Web, Doku, APIs | `scraper-mcp__scrape_url_text` |
| Code-Suche, Symbole, IDE | `jetbrains-pycharm__*` |
| Langzeitnotizen, Gedächtnis | `memory__*` |

`run_commands` bleibt für `just`, Builds, Tests, Systemversionen, `jq`, Log- und
Prozessprüfung. Am Ende einer Aufgabe nennen, welche MCP-Tools verwendet wurden.

Für Agenten lässt sich die Regel als globale Cline-Regel (projektübergreifend, `Rules/*.md`)
hinterlegen — hier im Repo ist sie verbindlich dokumentiert.

## Design

- **stdio bleibt:** Der Client spricht direkt mit dem Serverprozess, kein Port, kein Proxy.
- **Isolation per Policy:** In der Sandbox existieren nur `/srv`, `/data`, `/manifest`,
  `/usr` (lesbar) und `/tmp` (mit dem Sandbox-HOME `/tmp/home`). Kein `~`, kein `~/.ssh`,
  kein D-Bus, kein Netz. Ein Manifest kann per `rootRo`/`rw` optieren: `filesystem` und `git`
  binden das gesamte Dateisystem (nur lesbar) plus `/home` (schreibbar) ein.
- **Build ≠ Runtime:** Upstream-Code wird mit Netz nach `vendor/` geholt (Build) und danach
  ohne Netz nur lesend in die Sandbox gemountet (Runtime).
- **Ein neuer Server = ein Manifest.** Am Wrapper ändert sich nichts.

## Server

| Server | Quelle | Runtime | Netz | Zweck |
|---|---|---|---|---|
| `filesystem` | npm `@modelcontextprotocol/server-filesystem` 2.4.3 | Node ≥ 24 | nein | Referenzserver: Dateien lesen, schreiben, suchen (nicht exponiert) |
| `git` | PyPI `mcp-server-git` 2026.12.11 | Python | nein | Git-Repos lesen und bearbeiten |
| `memory` | npm `@modelcontextprotocol/server-memory` 2.2.3 | Node ≥ 24 | nein | Knowledge-Graph-Gedächtnis über Sessions |
| `scraper-mcp` | git `cotdp/scraper-mcp` v0.5.0 | Python | **ja** | Web-Scraping (FastMCP) |

`memory`, `git` und `scraper-mcp` sind `expose: true` und landen damit in der Client-Config.
`filesystem` ist `expose: false`: Der Server bleibt als Referenz im Repo, wird aber nicht
eingetragen — Cline und PyCharm decken den Dateizugriff ab, und sein Manifest (`rw: /home`)
hebt die Isolation ohnehin auf.
Provenienz (Version, Commit, Build-Zeit, Paketliste) steht in `servers/<name>/.lock.json`.

## Struktur

```
bin/mcp-sandbox              Wrapper: Manifest -> bwrap -> Server (stdio)
scripts/vendor.sh            holt/installiert Upstream-Code nach vendor/<name>/
scripts/outdated.sh          vergleicht Pine mit den Upstream-Versionen
scripts/upgrade.sh           hebt Pine auf die neueste Upstream-Version, vendored neu
scripts/doctor.sh            Voraussetzungen und Sandboxstart prüfen
scripts/gen-cline-config.sh  trägt exponierte Server in die Cline-Config ein
scripts/gen-goose-config.sh  trägt exponierte Server in die goose-Config ein
justfile                     Einstiegspunkte: just doctor, vendor, upgrade, check, …
servers/<name>/mcp.json      Manifest (versioniert)
servers/<name>/.lock.json    Provenienz: Commit/Version, Build-Zeit, Paketliste
vendor/<name>/               installierter Code + eigene venv/node_modules (nicht in git)
data/<name>/                 einziger beschreibbarer Pfad, sichtbar als /data (nicht in git)
secrets/<name>.env           optionale Secrets, 0600, nicht in git, nicht gemountet
tests/                       Isolationstests und Fixtures
```

## Manifest

```json
{
  "name": "scraper-mcp",
  "description": "Context-optimized web scraping (FastMCP, Python)",
  "source": { "type": "git", "url": "https://github.com/cotdp/scraper-mcp", "ref": "v0.5.0" },
  "runtime": {
    "kind": "python",
    "entry": ["{python}", "{server}/stdio_entry.py"],
    "network": true,
    "workdir": "{data}",
    "env": { "CACHE_DIR": "{data}/cache" }
  },
  "expose": true
}
```

| Feld | Bedeutung |
|---|---|
| `source.type` | `git` (url + ref), `pypi` (package + version), `npm` (package + version) |
| `runtime.kind` | `python` (venv), `node` (node_modules), `binary` (vorgebaut/clone) |
| `runtime.entry` | argv des Servers; Platzhalter werden ersetzt |
| `runtime.network` | `true` = `--share-net` + DNS-Dateien; Default `false` |
| `runtime.workdir` | Arbeitsverzeichnis in der Sandbox, Default `{data}` |
| `runtime.env` | zusätzliche Umgebungsvariablen (Werte dürfen Platzhalter nutzen) |
| `runtime.dirs` | Verzeichnisse unter `{data}`, die vor dem Start angelegt werden |
| `runtime.node` | optionaler Node-Binärpfad, wenn das System-Node zu alt ist |
| `runtime.ro` | zusätzliche Read-only-Binds (z. B. `/usr/share/zoneinfo`) |
| `runtime.rootRo` | `true` = vorhandene Top-Level-Verzeichnisse des Hosts (`/etc`, `/usr`, `/home`, `/opt`, `/srv`, `/var`, …) read-only einbinden |
| `runtime.rw` | Host-Pfade, die zusätzlich schreibbar eingebunden werden (z. B. `["/home"]`) |
| `expose` | `true` = Server wird in die Cline-Config aufgenommen (`just cline-config`) |

Platzhalter: `{vendor}` → `/srv`, `{data}` → `/data`, `{server}` → `/manifest`,
`{python}` → `/srv/venv/bin/python`, `{node}` → Host-`node` bzw. `runtime.node`,
`{sandbox}` → `/home/mcp`.

`data/<name>` wird immer als `/data` eingebunden und ist der **einzige** schreibbare Pfad.
Weitere Schreibpfade sind nicht vorgesehen (bewusste Einschränkung).

## Neuen Server einbinden

```bash
mkdir -p servers/<name>
$EDITOR servers/<name>/mcp.json
just vendor <name>     # holt die Quelle, schreibt .lock.json
just check <name>      # Handshake prüfen
just cline-config      # in die Cline-Config eintragen
```

Beispiele für `source`:

| Upstream | Manifest |
|---|---|
| npm-Paket | `{"type":"npm","package":"@scope/server","version":"1.2.3"}` |
| PyPI-Paket | `{"type":"pypi","package":"some-mcp","version":"1.2.3"}` |
| Git-Repo | `{"type":"git","url":"https://github.com/o/r","ref":"v1.2.3"}` |

`npx` wird zur Laufzeit bewusst **nicht** verwendet: Es bräuchte Netz, `~/.npm` und würde bei
jedem Client-Start eine unbestimmte Version ziehen. `just vendor` löst `npx foo@1.2.3` in ein
festes `vendor/<name>/node_modules/...` auf.

## Upstream aktualisieren

```bash
just outdated          # Tabelle: NAME TYPE PINNED LATEST STATUS
just outdated git      # nur ein Server
just upgrade           # alle veralteten Server neu pinnen und installieren
just upgrade memory    # nur ein Server
just check             # Handshake nach dem Update prüfen
```

`just outdated` liest nur die Manifeste und fragt die Quellen ab — `npm view` für npm,
`pypi.org/pypi/<paket>/json` für PyPI, `git ls-remote --tags` für git. Es installiert nichts
und ändert nichts. `?` in der Spalte STATUS heißt: Upstream nicht erreichbar oder kein
passendes Tag gefunden.

`just upgrade` ersetzt bei einem Treffer genau eine Zeile im Manifest — `source.version` bei
npm/PyPI, `source.ref` bei git — und ruft danach `scripts/vendor.sh` auf. Das Manifest behält
seine Formatierung, weil keine JSON-Neuschreibung passiert. Bei git wird nur auf das neueste
**stabile** Tag gehoben; Vorabversionen (`-rc1`, `-beta.2`) bleiben außen vor. Danach
`just check` (bzw. `just check <name>`) laufen lassen und die neue Version im selben Commit in
der Tabelle unter [Server](#server) nachziehen.

## Referenzserver im Detail

### scraper-mcp

- **Kein npm-Paket**, nur Git → `source.type = "git"`.
- **Python/FastMCP** → `runtime.kind = "python"`, benötigt Python ≥ 3.12.
- **stdio nicht über die CLI erreichbar**: `__main__.py` erlaubt nur `streamable-http` und
  `sse`; `run_server(transport="stdio")` funktioniert aber. Deshalb der Drei-Zeilen-Entry-Point
  `servers/scraper-mcp/stdio_entry.py` — Upstream-Code bleibt unverändert.
- **Netzwerk nötig** (Scraping) → `runtime.network = true`.
- **Cache**: Upstream-Default ist `/app/cache` (Docker-Pfad) → `CACHE_DIR=/data/cache`.
- Optional: `PERPLEXITY_API_KEY` bzw. `OPENROUTER_API_KEY` in `secrets/scraper-mcp.env`
  aktivieren die beiden Perplexity-Tools; ohne Key fehlen sie im `tools/list`.

### git

`mcp-server-git` (PyPI, offiziell) arbeitet auf lokalen Repositories — hier bleibt
`network: false` bestehen. Das ist der Fall, der zeigt, dass echte Funktionalität keine
Netz-Ausnahme braucht.

- Repos unter `data/git/repos/` (Sandbox: `/data/repos`) — zusätzlich sieht der Server dank
  `rootRo: true` alle Repos im System und kann dank `rw: ["/home"]` in Repos unter `/home`
  committen. Repos außerhalb von `/home` sind nur lesbar.
- **Kein `~/.gitconfig`** in der Sandbox: Die Identität kommt über `GIT_AUTHOR_*`/
  `GIT_COMMITTER_*` aus dem Manifest. Ohne diese Variablen scheitert `git_commit` mit
  „Author identity unknown".
- **Klonen geht nicht** (kein Netz, kein `~/.ssh`). Repos vorher auf dem Host ablegen:

  ```bash
  git clone --no-hardlinks /pfad/zu/repo data/git/repos/mein-repo
  just check git
  ```

- Konfinierung übernimmt die Sandbox (`/data`). Wer zusätzlich auf genau ein Repo begrenzen
  will, ergänzt `--repository /data/repos/<name>` im `entry` — der Flag erwartet aber ein
  Repository, keinen Ordner voller Repos, sonst bricht der Server beim Start ab.
- Der Server bringt 14 Tools mit (`git_status`, `git_diff*`, `git_add`, `git_commit`, `git_log`,
  `git_branch`, `git_merge`, …) und zwei Prompts.

### filesystem

`@modelcontextprotocol/server-filesystem` 2.4.3 — verlangt **Node ≥ 24**, deshalb pinnt
`runtime.node` den Pfad `/usr/bin/node-24`, statt dem System-`node` zu folgen.

- Erlaubtes Verzeichnis per CLI-Argument → `/` (gesamtes Dateisystem der Sandbox).
- Doppelte Absicherung bleibt: Whitelist des Servers **und** Sandbox. `rootRo: true` bindet die
  Host-Top-Level-Verzeichnisse read-only ein, `rw: ["/home"]` macht `/home` schreibbar. Schreiben
  gelingt also nur dort, wo der Sandbox-Benutzer (uid 1000) Rechte hat und der Pfad unter einem
  rw-Bind liegt. `/run`, `/sys`, `/dev` und `/tmp` werden nie gespiegelt (Sockets, tmpfs).
- 16 Tools, u. a. `read_file`, `write_file`, `edit_file`, `search_files`, `directory_tree`,
  `list_allowed_directories`.
- Read-only-Variante: `--read-only` in `entry` ergänzen — dann registriert der Server nur noch
  lesende Tools. Für ein einzelnes geschütztes Verzeichnis: `--read-only-dir /data/reference`.

### memory

`@modelcontextprotocol/server-memory` 2.2.3 — Knowledge-Graph-Gedächtnis, das der Agent über
Sessions hinweg fortschreibt. Verlangt wie `filesystem` **Node ≥ 24**, daher
`runtime.node = /usr/bin/node-24`.

- Zustand: `MEMORY_FILE_PATH=/data/memory.json` → `data/memory/memory.json`, also der einzige
  schreibbare Pfad. `network: false`, kein Host-Bind, kein Secret.
- 9 Tools: `create_entities`, `create_relations`, `add_observations`, `delete_entities`,
  `delete_observations`, `delete_relations`, `read_graph`, `search_nodes`, `open_nodes`.
- Der Graph verlässt die Sandbox nicht; `data/memory/memory.json` löschen setzt das Gedächtnis
  zurück.

## Sandbox im Detail

```
/usr            ro    Systembinaries (python3, node, dynamische Libraries)
/srv            ro    vendor/<name> (Upstream-Code, venv, node_modules)
/data           rw    data/<name> (Cache, Zustand)
/manifest       ro    servers/<name> (Manifest + Entry-Skript)
/etc /usr /home  ro    optional: Host-Top-Level-Dirs (runtime.rootRo)
/home           rw    optional: Host-Home schreibbar (runtime.rw)
/tmp/home       tmpfs HOME (flüchtig, ohne .ssh, ohne .config)
/tmp            tmpfs
/proc /dev            eigene PID-Namespace bzw. minimale Geräte
```

Feste Flags: `--unshare-all --die-with-parent --new-session --cap-drop ALL --clearenv`,
`LANG/LC_ALL=C.UTF-8`. Der Sandbox-Benutzer behält `uid=1000`, Dateien in `/data` bleiben also
zugreifbar.

Bewusst **nicht** eingebunden (sofern das Manifest nicht optiert): `$HOME`, `~/.ssh`,
`~/.config`, `~/.npm`, GPG-/SSH-Agent, D-Bus, Wayland/X11, Podman/Docker-Sockets. `filesystem`
und `git` optieren ein: gesamtes Dateisystem (ro) plus `/home` (rw) — SSH-Keys, Agenten und
D-Bus bleiben trotzdem draußen, und der Sandbox-Benutzer behält uid 1000.

## Secrets

```bash
install -m 600 /dev/null secrets/scraper-mcp.env
printf 'PERPLEXITY_API_KEY=...\n' >> secrets/scraper-mcp.env
```

Der Wrapper liest die Datei **außerhalb** der Sandbox und setzt die Werte per `--setenv`.
Die Datei selbst wird nicht gemountet und steht nicht in git.

## Befehle

| Befehl | Wirkung |
|---|---|
| `just list` | Server, Quelle, Runtime |
| `just doctor` | Voraussetzungen, Sandboxstart, Vendor-Status |
| `just vendor <name>` | installiert/aktualisiert nach `vendor/`, schreibt `.lock.json` |
| `just vendor` | alle Server nacheinander |
| `just outdated [name]` | Pine vs. Upstream (npm/PyPI/git), ändert nichts |
| `just upgrade [name]` | hebt die Pine auf die neueste Upstream-Version und vendored neu |
| `just check [name]` | Isolationstests + `initialize`/`tools/list` je Server |
| `just cline-config` | merged alle exponierten Server in die Cline-Config |
| `just goose-config` | merged alle exponierten Server in die goose-Config |
| `just goose-config-dry` | zeigt das Ergebnis für goose, ohne zu schreiben |
| `just run <name>` | Server direkt in der Sandbox starten |

`bin/mcp-sandbox --print-cmd --server <name>` zeigt den kompletten `bwrap`-Aufruf, ohne etwas
zu starten.

## Client-Anbindung

- **Cline**: `just cline-config` merged alle `expose: true`-Server in die
  Cline-MCP-Settings (Standard: `~/.cline/data/settings/cline_mcp_settings.json`, Pfad
  überschreibbar mit `CLINE_MCP_SETTINGS`). Andere Server bleiben erhalten, ein bereits
  gesetztes `autoApprove` ebenfalls; vorher wird ein Backup angelegt (die fünf neuesten
  bleiben). Danach in Cline die MCP-Server neu laden; nach Manifest-Änderungen
  `just cline-config` erneut ausführen.
- **goose**: `just goose-config` merged alle `expose: true`-Server als `stdio`-Extensions
  in die goose-Config (Standard: `~/.config/goose/config.yaml`, Pfad überschreibbar mit
  `GOOSE_CONFIG`). Gesetzt werden nur `type`, `cmd` (`bin/mcp-sandbox`), `args` und `name`;
  ein vorhandenes `enabled`, `timeout` oder `description` bleibt erhalten, andere Extensions,
  Provider und `GOOSE_MAX_TURNS` bleiben unberührt. Backup wie bei Cline (fünf neueste),
  unveränderter Stand wird nicht geschrieben. `just goose-config-dry` zeigt das Ergebnis,
  ohne zu schreiben. Hinweis: die Datei wird per PyYAML neu geschrieben — Kommentare gehen
  dabei verloren.
- **Andere Clients**: kein generierter Weg. Die Einträge sind immer gleich aufgebaut —
  `command` ist `<Projekt>/bin/mcp-sandbox`, `args` sind `["--server", "<name>"]`:

  ```json
  {
    "mcpServers": {
      "filesystem": {
        "command": "/pfad/zu/mcp-tools/bin/mcp-sandbox",
        "args": ["--server", "filesystem"]
      },
      "git": {
        "command": "/pfad/zu/mcp-tools/bin/mcp-sandbox",
        "args": ["--server", "git"]
      }
    }
  }
  ```

- **Nicht mischen**: Echte Clients starten ihre Server selbst per stdio. Ein Serverprozess
  gehört genau einem Client — nicht parallel `bin/mcp-sandbox --server <name>` dagegenlaufen
  lassen (außer für einen isolierten Test mit `just run`).

## Fehlerbehebung

| Symptom | Ursache und Lösung |
|---|---|
| `just doctor`: „bwrap-Sandboxstart fehlgeschlagen" | Unprivilegierte user namespaces sind deaktiviert oder eingeschränkt (z. B. `kernel.apparmor_restrict_unprivileged_userns` auf Ubuntu). `max_user_namespaces` und die Policy der Distribution prüfen. |
| `just vendor` bricht ab | Netz/Proxy, fehlendes `python3-venv`/`npm` oder falsches `source.type` für den `runtime.kind`. |
| Server startet nicht: „Exec format error" / falscher Interpreter | `runtime.node` bzw. `runtime.entry` passt nicht zur Distribution — Pfade im Manifest anpassen. |
| Node-Server meldet zu alte Node-Version | Manifest verlangt Node ≥ 24: `runtime.node` auf einen passenden Binärpfad setzen. |
| `git_commit`: „Author identity unknown" | `GIT_AUTHOR_*`/`GIT_COMMITTER_*` fehlen im Manifest — in der Sandbox gibt es kein `~/.gitconfig`. |
| Server fehlt in Cline | Manifest ohne `expose: true`, `just cline-config` nicht (erneut) gelaufen oder Server nicht neu geladen; Config-Pfad ggf. über `CLINE_MCP_SETTINGS` setzen. |
| `just check` meldet `skip` | Server ist nicht vendored: `just vendor <name>`. |
| `just outdated` zeigt `?` | Upstream nicht erreichbar (Netz/Proxy) oder kein passendes Tag gefunden. Der Pin bleibt unverändert; `just vendor <name>` installiert weiter aus der gepinnten Quelle. |
| Perplexity-Tools fehlen bei `scraper-mcp` | Kein API-Key in `secrets/scraper-mcp.env`. |

## Grenzen

- bubblewrap ist eine Policy-Engine, kein fertiges Sicherheitsprofil. Wirksam ist nur, was
  gebunden ist — die Bind-Liste ist deshalb kurz und explizit.
- Gleicher Kernel: kein Ersatz für eine VM bei wirklich feindseligem Code.
- Innerhalb der Sandbox darf der Server alles tun, was ihm die Binds erlauben. Tool-Rechte
  (z. B. „darf jede URL scrapen") regelt der Server, nicht die Sandbox.
- Prompt Injection über Tool-Ausgaben bleibt ein Risiko; die Sandbox begrenzt den Schaden,
  nicht die Entscheidung.
- `network: true` (wie bei `scraper-mcp`) hebt die Netz-Isolation für diesen Server auf.
- Der Client selbst (z. B. Cline in der IDE) läuft ungesandboxt.
- Nur Linux mit funktionierenden user namespaces; macOS/Windows werden nicht unterstützt.

## Mitmachen

Beiträge sind willkommen — Fehlerberichte und Pull Requests über
[GitHub Issues](https://github.com/fabiangr/mcp-tools/issues) bzw.
[Pull Requests](https://github.com/fabiangr/mcp-tools/pulls).

- Vor einem PR lokal `just doctor` und `just check` ausführen; beides muss grün sein.
- Neue Server kommen als Manifest plus `.lock.json` (via `just vendor`); `vendor/`, `data/`,
  `secrets/` und generierte Client-Configs gehören nicht ins Repo.
- Manifest-Änderungen und die passende README-Anpassung im selben Commit.
- Commit-Nachrichten auf Deutsch im Stil `<bereich>: <änderung>` (z. B.
  `memory-Server: Version pinnen`).
- Sicherheitslücken bitte **nicht** als öffentliches Issue melden, sondern vertraulich an den
  Maintainer (Kontakt über das GitHub-Profil).

## Lizenz

Dieses Projekt steht unter der [MIT-Lizenz](LICENSE).

Eingebundene Upstream-Server sind nicht Teil dieses Repositories: `scripts/vendor.sh`
installiert sie aus fest gepinnten Quellen nach `vendor/`, wobei `npm`/`pip` deren Lizenz- und
Copyright-Hinweise automatisch mitinstallieren. `mcp-server-git` und `scraper-mcp` stehen unter
MIT; `@modelcontextprotocol/server-filesystem` und `@modelcontextprotocol/server-memory` stehen
im Lizenzübergang MIT → Apache-2.0. Wird jemals eine Distribution inklusive `vendor/`
weitergegeben (z. B. als Release-Tarball), sind diese Hinweise mitzuliefern.
