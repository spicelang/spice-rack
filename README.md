
<p align="center">
  <img alt="Spice Logo" src="./media/logo-readme.png" height="230" />
  <h3 align="center">Spice Rack</h3>
  <p align="center">Package registry for the Spice programming language.</p>
  <p align="center">
    <a target="_blank" href="https://github.com/spicelang/spice-rack/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/spicelang/spice-rack?include_prereleases"></a>
    <a target="_blank" href="https://hub.docker.com/r/chillibits/spice-rack"><img alt="Docker pulls" src="https://img.shields.io/docker/pulls/chillibits/spice-rack"></a>
    <a target="_blank" href="https://github.com/spicelang/spice-rack/actions/workflows/ci.yml"><img alt="CI status" src="https://github.com/spicelang/spice-rack/actions/workflows/ci.yml/badge.svg"></a>
    <a target="_blank" href="./LICENSE"><img alt="License" src="https://img.shields.io/github/license/spicelang/spice-rack"></a>
    <a target="_blank" href="https://discord.gg/D6sCsJyWPg"><img alt="Discord server" src="https://dcbadge.limes.pink/api/server/D6sCsJyWPg?style=flat"></a>
  </p>
</p>

---

This is the package registry for the [Spice](https://github.com/spicelang/spice) programming language, meant to run at
<https://rack.spicelang.com>. Every package is a GitHub repository (or a directory in one); its releases are the package versions.

## Features

**Public:** package search with tag/maintainer filters and six sort orders · package pages with the GitHub-rendered README,
an expandable dependency tree (plus "used by"), versions with release date and changelog from GitHub releases, and download/view
statistics with charts · a JSON API · `robots.txt`, `sitemap.xml`, OpenSearch.

**Maintainers** sign in with GitHub, add repositories they have push access to as packages, edit description/tags/homepage,
trigger a sync, delete packages and see their stats.

**Admins** get a usage dashboard (downloads, views, sign-ups, top packages), maintainer account management (promote/demote,
suspend, delete) and package management (create on behalf of a user, edit incl. rename/transfer, delete).

## How it is built

The application logic is written in **Spice** (`src/`) and compiled to **WebAssembly** (`build/rack.wasm`). A WebAssembly module
cannot open sockets or talk to MySQL, so a ~400 line Node.js host (`host/`) does the I/O and nothing else:

```
browser ──HTTP──▶ host/app.mjs ──▶ rackStep(request JSON) ──▶ wasm (Spice)
                      ▲                                           │
                      └──── runs the SQL / GitHub calls ◀──── "effects" (JSON)
```

The wasm module is a pure function. It receives the request, the configuration and the results of earlier effects, and answers
with either the next batch of effects (SQL statements with parameters, HTTP calls to GitHub) or the finished response. Routing,
authentication, authorization, CSRF checks, SQL, JSON, HTML rendering, semver resolution and the GitHub sync are all Spice code.
The markup is not: it lives in `templates/` and is rendered by a small template engine (see [Templates](#templates)). The UI is
server-rendered HTML + one CSS file; the only scripts are `public/theme.js` (light/dark switch, remembered in `localStorage`),
`public/dismiss.js` (closes green notices), `public/local-time.js` (shows times of day in the visitor's timezone) and
`public/copy-code.js` (copy buttons on the code blocks of READMEs and changelogs).

Because WebAssembly has no libc, `src/libc.spice` provides the handful of C functions the Spice runtime needs (a bump allocator
that is reset for every call, `strtoll`, `snprintf`, ...); `memcpy` and the other memory and string functions come with the
freestanding runtime of Spice. See `scripts/build-wasm.sh` for why `wasm-ld` is invoked directly.

```
src/            Spice sources (main.spice = router and wasm exports, one file per area; unit tests sit next to the code)
                and spice.toml / spice.lock for the Spice packages it uses (manifest, semver, template), installed to src/spice_packages/
templates/      HTML and XML templates for every page, partial and feed
host/           Node.js host, MySQL pool, migrations runner, end-to-end tests (host/test), demo seeding (host/dev)
db/migrations/  MySQL schema, applied in file name order on startup (tracked in the `schema_migrations` table)
public/         CSS, the two scripts and favicons
media/          Images for the README
deployment/     Compose setup for a server that already runs nginx-proxy (production + staging)
```

## Templates

All markup is in `templates/`; the Spice code only prepares data. A handler binds names to values and renders a template inside
the layout (`templates/layout.html`):

```spice
View view;
view.bind("results", rows);                     // database rows are bound as they are
view.json("pager", paginationJson(...));        // small view models are assembled with a JsonWriter
view.flag("single", total == 1l);
return ctx.html(200, renderPage(ctx, "pages/search", title, description, view));
```

```html
{% for r in results %}{% include "partials/package-card" with pkg=r %}{% endfor %}
<p>{{ total|thousands }}{% if single %} package{% else %} packages{% endif %} found</p>
```

Templates are rendered by the [`template` package](https://github.com/spicelang/packages/tree/main/packages/template) (a Spice
dependency in `src/spice.toml`), whose README describes the full Jinja-like syntax. The parts used here:

| Syntax | Meaning |
|---|---|
| `{{ user.login }}` | value, **HTML-escaped**; missing values render as nothing |
| `{{{ readme_html }}}` | value without escaping, only for markup that GitHub already sanitized |
| `{{ x\|filter }}` | filters, chained. Rack's own: `url` (also encodes `/`), `count` (12.4k), `thousands`, `date`, `datetime`, `dayshort`, `isoutc`; from the package e.g. `lower`, `head:10`, `prefix:"v"`, `split(",")`, `raw` |
| `{% if a and not b %}` … `{% elif a == "x" %}` … `{% else %}` … `{% endif %}` | conditions; comparisons are typed (database ids are numbers, `"1"` is not `1`) |
| `{% for x in list %}` … `{% else %}` … `{% endfor %}` | loops; inside: `loop.index`, `loop.index0`, `loop.first`, `loop.last`, `loop.length` |
| `{% include "partials/tile" with value=x label="Text" %}` | partial; sees the current scope plus the arguments. The name can be a variable (`{% include page %}`); includes may recurse (dependency tree) |
| `{# comment #}` | |

Template names are the paths below `templates/` without the extension. Indentation is removed from the output (the package's
`stripIndentation`): whitespace with a line break between two tags (or a tag and a template tag) disappears. A space between
inline elements has to stay on one line. The host packs `templates/` into the wasm memory at startup (`host/templates.mjs`), the
module compiles a template when a render first needs it (the package's `lazyCompile`), and the host refuses to start if one is
broken. `host/test/templates.test.mjs` checks the same without a database, and also fails for templates nothing uses. A mistake
that only shows at render time (e.g. an unknown filter) replaces the page with `<!-- template error: … -->`; the e2e tests fail on
it.

## Deploying (Linux server with Docker)

1. Create a GitHub OAuth app (Settings → Developer settings → OAuth Apps) with the callback URL
   `https://rack.spicelang.com/auth/github/callback`.
2. `cp .env.example .env` and fill in the passwords, the OAuth client id/secret and `ADMIN_LOGINS` (your GitHub login).
3. Point the DNS record of `DOMAIN` at the server (ports 80 and 443 open) and run `scripts/init-tls.sh` once to obtain the
   Let's Encrypt certificate, then `docker compose up -d --build`. Certificates are stored in `./data/letsencrypt` and renewed by
   the `certbot` service; nginx reloads every 6 hours to pick them up.
   For local use, `DOMAIN=localhost scripts/init-tls.sh` creates a self-signed certificate instead.

`docker-compose.yml` starts MySQL 26.7 (persistent volume), the app (the `Dockerfile` downloads the Spice release given by
`SPICE_VERSION` and the Spice packages of `src/spice.lock` from the registry, compiles the wasm module and ships it with the Node
host) and nginx, which terminates TLS (Let's Encrypt via certbot, renewed automatically). The schema is migrated on startup. Back
up `./volumes/mysql-data` (or use `mysqldump`).

Without nginx (own proxy): publish port 8080 of `app`, set `TRUST_PROXY=1` only if a proxy sets `X-Forwarded-For`.

### Configuration

| Variable | Meaning |
|---|---|
| `BASE_URL` | Public URL (OAuth redirect, sitemap, cookies are `Secure` for https) |
| `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD`, `DB_NAME` | MySQL connection |
| `DB_ALLOW_PUBLIC_KEY_RETRIEVAL` | `true` lets the host fetch MySQL's RSA key for `caching_sha2_password` without TLS (set in the compose files, where the database is only on the private network); keep it off for databases reached over an untrusted network |
| `GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET` | OAuth app for sign-in |
| `GITHUB_TOKEN` | optional token for the background sync (raises the API limit from 60 to 5000 requests/hour) |
| `ADMIN_LOGINS` | comma separated GitHub logins that are admins (applied at sign-in) |
| `SYNC_INTERVAL_MINUTES` | how often stale packages (not synced for 6 h, 5 per run) are refreshed |
| `RATE_LIMIT_READ_PER_MINUTE`, `RATE_LIMIT_WRITE_PER_MINUTE` | per-IP limits (600 / 60) |

## Publishing a package

Add a `spice.toml` manifest to the repository root (optional, it feeds the dependency tree), create a GitHub release with a semver
tag such as `v1.0.0`, then add the repository in the dashboard. Constraints: `1.2.3`, `^1.2.3`, `~1.2.3`, `1.2.x`, `>=1.0.0, <2.0.0`, `*`.

```toml
[package]
name = "my-package"
version = "1.0.0"

[dependencies]
json-parser = "^1.2.0"
http-client = { version = ">=2.0.0, <3.0.0" }

[dev-dependencies]
test-kit = "*"
```

The manifest format is specified by the [manifest package](https://github.com/spicelang/packages/tree/main/packages/manifest), which
[Spice Shaker](https://github.com/spicelang/spice-shaker), the Spice package manager, uses as well. The registry only lists the registry
dependencies of `[dependencies]` and `[dev-dependencies]`; GitHub and path dependencies are skipped, and so are dependencies with an
invalid name or version constraint. `readManifest` in `src/github.spice` reads a manifest with the package and keeps its valid parts even
if others are invalid. The package uses the TOML parser of the std (for the wasm build, `src/libc.spice` provides the `strtoll`/`strtod`
it needs).

**Several packages in one repository** (like [spicelang/packages](https://github.com/spicelang/packages)): every package lives in its
own directory (`packages/github`) with its own `spice.toml` and README, and is created with that directory (`repo_path`). Its releases
are the ones whose tag starts with the directory, as full path or last segment, and `-`, `/` or `@`: `github-v1.0.0`, `github/v1.0.0`,
`github@1.0.0`, `packages/github/v1.0.0`. Its description comes from `[package] description` of the manifest instead of the
repository. The download is still the archive of the whole repository; the API reports the directory as `path`.

API: `GET /api/v1/packages?q=&tag=&owner=&sort=&page=` · `/api/v1/packages/{name}` · `/api/v1/packages/{name}/versions/{version|latest}`
· `…/download` (counts the download, redirects to the GitHub archive) · `/api/v1/bulk?names=a,b,c` (up to 50 packages with their versions in one request; unknown names are listed under `missing`) · `/api/v1/tags` · `/api/v1/stats`.

## Development

```bash
(cd src && spice-shaker sync)         # Spice packages of src/spice.lock (semver) -> src/spice_packages
scripts/build-wasm.sh                 # needs the spice compiler (SPICE=/path/to/spice) and wasm-ld (package lld)
spice test src/tests.spice            # Spice unit tests
cd host && npm install
docker run -d --name rack-db -e MYSQL_ROOT_PASSWORD=root -e MYSQL_DATABASE=rack_test -e MYSQL_USER=rack -e MYSQL_PASSWORD=rack -p 3307:3306 mysql:26.7
E2E_DB_PORT=3307 E2E_DB_NAME=rack_test npm test   # end-to-end: real wasm + MySQL, mocked GitHub
DB_PORT=3307 DB_NAME=rack_test node dev/seed.mjs  # demo data (+ a ready-made admin session cookie), then: node server.mjs
```

```bash
cd host && npm run lint               # ESLint (host, scripts in public/) and Stylelint (public/style.css); runs in CI as well
scripts/test.sh                       # Spice unit tests + wasm build + host tests in one go (set SPICE=... and E2E_DB_* first)
```

Schema changes go into a new, numbered file in `db/migrations/` (never edit one that was already released). Package names must be
lower kebab-case; the rule is `isValidRegistryName` of the manifest package (not its looser `isValidPackageName`), and
`packageNameRule` in `src/util.spice` words it for forms and error messages, so they cannot drift from the check. On startup the host logs a warning for packages whose names predate that rule.

Template files are read at startup, so restart the host after changing one (the wasm module only needs a rebuild when Spice code
changes). Spice quirks met on the way, in case you touch the code: method calls cannot be chained on call results (`a.b().c()`), globals must be
`UPPER_CASE`, struct fields need `public` to be used from another file, and `result`/`p` are reserved as variable names. Function names,
`#[test]` functions included, share one namespace with those of the Spice packages and the std, so a clash is an error.

## Notes and limits

* GitHub sessions keep the user's OAuth token (scope `read:user`) in the `sessions` table; it is only used to list the user's
  repositories and to verify push access when creating a package. Sessions last 14 days.
* Downloads are counted per API download request; page views skip obvious bots. There is no de-duplication per client.
* Dependencies in the tree are resolved against the latest version of each package on the registry (with a mismatch badge if
  that version violates the constraint), not with a full solver.
