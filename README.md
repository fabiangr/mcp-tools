# mcp-tools

MCP-Server lokal und isoliert betreiben — ohne Docker, mit stdio.

Jeder Server ist ein **Manifest** (`servers/<name>/mcp.json`), kein eigenes Skript.
`bin/mcp-sandbox` baut daraus einen bubblewrap-Aufruf und startet den Server so,
dass `stdin`/`stdout` unverändert beim Client ankommen.

## Tool-Auswahl

Es gilt **MCP-Vorrang**: Zuerst prüfen, welcher verbundene Server passt, dann ihn nutzen.
Die eingebauten Tools (`read_files`, `editor`, `run_commands`, `search_codebase`,
`fetch_web_content`) sind für Dateien, Repos, Code und Web nur Fallback.

| Aufgabe | MCP-Server |
|---|---|
| Dateien lesen/schreiben/suchen | `filesystem__*` |
| Git (Status, Diff, Log, Commit) | `git__*` |
| Web, Doku, APIs | `scraper-mcp__scrape_url_text` |
| Code-Suche, Symbole, IDE | `jetbrains-pycharm__*` |
| Langzeitnotizen, Gedächtnis | `memory__*` |

`run_commands` bleibt für just, Builds, Tests, Systemversionen, `jq`, Log- und
Prozessprüfung. Am Ende einer Aufgabe nennen, welche MCP-Tools verwendet wurden.

Die Regel liegt projektübergreifend in `~/Dokumente/Cline/Rules/mcp-vorrang.md`.

## Warum so

- **stdio bleibt**: Der Client spricht direkt mit dem Serverprozess, kein Port, kein Proxy.
- **Isolation per Policy**: In der Sandbox existieren nur `/srv`, `/data`, `/manifest`,
  `/usr` (lesbar) und `/tmp` (mit dem Sandbox-HOME `/tmp/home`). Kein `~`, kein
  `~/.ssh`, kein D-Bus, kein Netz. Ein Manifest kann per `rootRo`/`rw` optieren:
  filesystem und git binden das gesamte Dateisystem (nur lesbar) plus `/home`
  (schreibbar) ein.
- **Build ≠ Runtime**: Upstream-Code wird mit Netz nach `vendor/` geholt (Build) und
  danach ohne Netz nur lesbar in die Sandbox gemountet (Runtime).
- **Ein neuer Server = ein Manifest**. Am Wrapper ändert sich nichts.

## Quickstart

```bash
just doctor          # bwrap, jq, node, Sandboxstart prüfen
just vendor          # alle Server nach vendor/ holen (einzeln: just vendor <name>)
just check           # Isolationstests + MCP-Handshake
just cline-config    # Server in die Cline-Config eintragen
just list            # Server, Quelle, Runtime
```

`just run scraper-mcp` startet den Server direkt in der Sandbox (zum Debuggen).

## Struktur

```
bin/mcp-sandbox              Wrapper: Manifest -> bwrap -> Server (stdio)
scripts/vendor.sh            holt/installiert Upstream-Code nach vendor/<name>/
scripts/doctor.sh            Voraussetzungen und Sandboxstart prüfen
scripts/gen-cline-config.sh  trägt exponierte Server in die Cline-Config ein
scripts/supervise.sh         alle Server als Hintergrundprozesse (Diagnose)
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
`{python}` → `/srv/venv/bin/python`, `{node}` → Host-`node`, `{sandbox}` → `/home/mcp`.

`data/<name>` wird immer als `/data` eingebunden und ist der **einzige** schreibbare
Pfad. Weitere Schreibpfade sind nicht vorgesehen (bewusste Einschränkung).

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

`npx` wird zur Laufzeit bewusst **nicht** verwendet: Es bräuchte Netz, `~/.npm` und
würde bei jedem Client-Start eine unbestimmte Version ziehen. `just vendor` löst
`npx foo@1.2.3` in ein festes `vendor/<name>/node_modules/...` auf.

## scraper-mcp (Referenzserver)

Besonderheiten, die im Manifest bzw. im Entry-Skript stecken:

- **Kein npm-Paket**, nur Git → `source.type = "git"`.
- **Python/FastMCP** → `runtime.kind = "python"`, benötigt Python ≥ 3.12 (hier 3.15).
- **stdio nicht über die CLI erreichbar**: `__main__.py` erlaubt nur `streamable-http`
  und `sse`; `run_server(transport="stdio")` funktioniert aber. Deshalb der
  Drei-Zeilen-Entry-Point `servers/scraper-mcp/stdio_entry.py` — Upstream-Code bleibt
  unverändert.
- **Netzwerk nötig** (Scraping) → `runtime.network = true`.
- **Cache**: Upstream-Default ist `/app/cache` (Docker-Pfad) → `CACHE_DIR=/data/cache`.
- Optional: `PERPLEXITY_API_KEY` bzw. `OPENROUTER_API_KEY` in
  `secrets/scraper-mcp.env` aktivieren die beiden Perplexity-Tools.

## git (Referenzserver ohne Netz)

`mcp-server-git` (PyPI, offiziell) arbeitet auf lokalen Repositories – hier bleibt
`network: false` bestehen. Das ist der Fall, der zeigt, dass echte Funktionalität
keine Netz-Ausnahme braucht.

- Repos liegen unter `data/git/repos/` (Sandbox: `/data/repos`) — zusätzlich sieht der
  Server dank `rootRo: true` alle Repos im System und kann dank `rw: ["/home"]` in
  Repos unter `/home` committen. Repos außerhalb von `/home` sind nur lesbar.
- **Kein `~/.gitconfig`** in der Sandbox: Die Identität kommt über
  `GIT_AUTHOR_*`/`GIT_COMMITTER_*` aus dem Manifest. Ohne diese Variablen scheitert
  `git_commit` mit „Author identity unknown".
- **Klonen geht nicht** (kein Netz, kein `~/.ssh`). Repos vorher auf dem Host ablegen:

  ```bash
  git clone --no-hardlinks /pfad/zu/repo data/git/repos/mein-repo
  just check git
  ```

- Konfinierung übernimmt die Sandbox (`/data`). Wer zusätzlich auf genau ein Repo
  begrenzen will, ergänzt `--repository /data/repos/<name>` im `entry` – der Flag
  erwartet aber ein Repository, keinen Ordner voller Repos, sonst bricht der Server
  beim Start ab.
- Der Server bringt 14 Tools mit (`git_status`, `git_diff*`, `git_add`, `git_commit`,
  `git_log`, `git_branch`, `git_merge`, …) und zwei Prompts.

## filesystem (Node, ohne Netz)

`@modelcontextprotocol/server-filesystem` 2.4.3 – verlangt **Node ≥ 24**, deshalb
pinnt `runtime.node` den Pfad `/usr/bin/node-24`, statt dem System-`node` zu folgen.

- Erlaubtes Verzeichnis per CLI-Argument → `/` (gesamtes Dateisystem der Sandbox).
- Doppelte Absicherung bleibt: Whitelist des Servers **und** Sandbox. `rootRo: true`
  bindet die Host-Top-Level-Verzeichnisse read-only ein, `rw: ["/home"]` macht
  `/home` schreibbar. Schreiben gelingt also nur dort, wo der Sandbox-Benutzer
  (uid 1000) Rechte hat und der Pfad unter einem rw-Bind liegt. `/run`, `/sys`,
  `/dev` und `/tmp` werden nie gespiegelt (Sockets, tmpfs).
- 16 Tools, u. a. `read_file`, `write_file`, `edit_file`, `search_files`,
  `directory_tree`, `list_allowed_directories`.
- Read-only-Variante: `--read-only` in `entry` ergänzen – dann registriert der Server
  nur noch lesende Tools. Für ein einzelnes geschütztes Verzeichnis:
  `--read-only-dir /data/reference`.

## memory (Node, ohne Netz)

`@modelcontextprotocol/server-memory` 2.2.3 – Knowledge-Graph-Gedächtnis, das der
Agent über Sessions hinweg fortschreibt. Verlangt wie `filesystem` **Node ≥ 24**,
daher `runtime.node = /usr/bin/node-24`.

- Zustand: `MEMORY_FILE_PATH=/data/memory.json` → `data/memory/memory.json`,
  also der einzige schreibbare Pfad. `network: false`, kein Host-Bind, kein Secret.
- 9 Tools: `create_entities`, `create_relations`, `add_observations`,
  `delete_entities`, `delete_observations`, `delete_relations`, `read_graph`,
  `search_nodes`, `open_nodes`.
- Der Graph verlässt die Sandbox nicht; `data/memory/memory.json` löschen setzt
  das Gedächtnis zurück.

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

feste Flags: `--unshare-all --die-with-parent --new-session --cap-drop ALL
--clearenv`, `LANG/LC_ALL=C.UTF-8`. Der Sandbox-Benutzer behält `uid=1000`,
Dateien in `/data` bleiben also zugreifbar.

Bewusst **nicht** eingebunden (sofern das Manifest nicht optiert): `$HOME`,
`~/.ssh`, `~/.config`, `~/.npm`, GPG-/SSH-Agent, D-Bus, Wayland/X11,
Podman/Docker-Sockets. filesystem und git optieren ein: gesamtes Dateisystem (ro)
plus `/home` (rw) — SSH-Keys, Agenten und D-Bus bleiben trotzdem draußen, und der
Sandbox-Benutzer behält uid 1000.

## Secrets

```bash
install -m 600 /dev/null secrets/scraper-mcp.env
printf 'PERPLEXITY_API_KEY=...\n' >> secrets/scraper-mcp.env
```

Der Wrapper liest die Datei **außerhalb** der Sandbox und setzt die Werte per
`--setenv`. Die Datei selbst wird nicht gemountet und steht nicht in git.

## Grenzen

- bubblewrap ist eine Policy-Engine, kein fertiges Sicherheitsprofil. Wirksam ist nur,
  was gebunden ist — die Bind-Liste ist deshalb kurz und explizit.
- Gleicher Kernel: kein Ersatz für eine VM bei wirklich feindseligem Code.
- Innerhalb der Sandbox darf der Server alles tun, was ihm die Binds erlauben.
  Tool-Rechte (z. B. „darf jede URL scrapen") regelt der Server, nicht die Sandbox.
- Prompt Injection über Tool-Ausgaben bleibt ein Risiko; die Sandbox begrenzt den
  Schaden, nicht die Entscheidung.
- `network: true` (wie bei scraper-mcp) hebt die Netz-Isolation für diesen Server auf.
- Der Client selbst (Cline in der IDE) läuft ungesandboxt.

## Befehle

| Befehl | Wirkung |
|---|---|
| `just list` | Server, Quelle, Runtime |
| `just doctor` | Voraussetzungen, Sandboxstart, Vendor-Status |
| `just vendor <name>` | installiert/aktualisiert nach `vendor/`, schreibt `.lock.json` |
| `just vendor` | alle Server nacheinander |
| `just update <name>` | wie vendor, zeigt danach verfügbare Upstream-Tags |
| `just check [name]` | Isolationstests + `initialize`/`tools/list` je Server |
| `just cline-config` | merged alle exponierten Server in die Cline-Config |
| `just run <name>` | Server direkt in der Sandbox starten |
| `just up` / `just down` | alle Server als Hintergrundprozesse starten/stoppen (Diagnose) |
| `just status` | laufende Prozesse und Logpfade |
| `just logs <name>` | Log eines laufenden Servers verfolgen |
| `just send <name> '<json>'` | JSON-RPC an einen laufenden Server senden |

## Client-Anbindung

- **Cline**: `just cline-config` merged alle `expose: true`-Server in
  `~/.cline/data/settings/cline_mcp_settings.json` (Backup daneben, andere Server
  bleiben erhalten, nur die fünf neuesten Backups). Ein bereits gesetztes
  `autoApprove` bleibt beim Merge erhalten. Pfad überschreibbar mit
  `CLINE_MCP_SETTINGS`. Danach in Cline die MCP-Server neu laden; nach
  Manifest-Änderungen `just cline-config` erneut ausführen.
- **Globale Cline-Regeln** (projektübergreifend): liegen unter
  `~/Dokumente/Cline/Rules/*.md`; die Tool-Auswahl regelt
  [`mcp-vorrang.md`](#tool-auswahl).
- **Andere Clients**: kein generierter Weg. `command` ist immer
  `<Projekt>/bin/mcp-sandbox`, `args` sind `["--server", "<name>"]`.
- **Nicht mischen**: `just up` ist nur für Diagnose gedacht. Echte Clients starten
  ihre Server selbst per stdio – ein Server kann nicht zwei stdin-Clients bedienen.
