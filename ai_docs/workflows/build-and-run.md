# Build and run

Read when: building, starting the app, or a start-up, Docker, certificate or database problem.
Last verified: 2026-12-30, 7213237d

## Files

- `build.sh` — only builds: the API with warnings as errors (`-warnaserror`), the DB project, then `npm ci` and `npm run build`. It starts nothing.
- `build-test.sh` — the full check: `build.sh`, then `test.sh`.
- `test.sh` — the checks and tests alone. Compiles what changed in the .NET solution first, then `dotnet format --verify-no-changes`, `dotnet test`, `npm run format:check`, `npm run lint`, `npm test`.
  `--skip-tests` skips only the two test runs.
- `publish.sh` — makes the [release files](#release-files-publishsh).
- `run.sh` — the full dev environment. Safe to re-run. On Windows, run it inside WSL2.
- `scripts/common.sh` — what the root scripts share: numbered steps, failure messages, tool checks. The same file in every sibling repo.
- `compose.yaml` — the database container.
- `.run/` — logs and the exported dev certificate (gitignored).
- `.vscode/` — shared VS Code tasks (the five root scripts, `dotnet test`, `ng serve`, `ng test`), launch configs (API, `ng serve`, `ng test` in Node, "API + UI") and recommended extensions. Same in all three sibling apps. Open the repo root, not `src/UI/`.
- `src/DB/CustomerManagement/Scripts/PostDeployment/Seed_Merchant.sql` — the test login.

## `run.sh`

It checks the `SQL_*` values first, then:

1. Checks the tools, the .NET SDK version and that the ports are free.
2. Starts Docker if it isn't running.
3. Starts or creates the `azure-sql-dev` container from `compose.yaml` and waits until it's healthy. It's shared with the sibling apps; each app uses its own database.
4. Installs `sqlpackage` 170.3.93 if it's missing or can't run, and builds the `.sqlproj`.
5. Creates the database if it doesn't exist, waits until it can be opened, and publishes the schema with `BlockOnPossibleDataLoss=false` (up to 3 attempts):
   a schema change that drops a column drops its data without asking.
6. Starts the API at `https://localhost:7145` with `ConnectionStrings__Docker` pointing at that container, and waits about a minute for it. If the API doesn't
   come up, the script fails, at once if the process stopped. Then it exports the API's TLS certificate to `.run/dev-cert.pem` and sets `NODE_EXTRA_CA_CERTS`, so Node (SSR) trusts it. No route calls the API from Node at the moment (see [app](../frontend/app.md), Render modes).
7. Runs `npm ci` if `package-lock.json` changed, then `npm start -- --open` at `http://localhost:4204`, which opens it in the browser. `Ctrl+C` stops the API
   and the dev server; the database container keeps running.

You can override `SQL_PORT`, `SQL_SA_PASSWORD`, `SQL_DATABASE`, `SQL_CONTAINER_NAME`, `SQL_IMAGE` and `API_URL`. `API_URL` only tells the script where to
look for the API; the API's own port comes from `launchSettings.json`.

## Release files (`publish.sh`)

Runs `build.sh` (no checks or tests: `build-test.sh` first), then fills `output/` (gitignored, replaced on every run) and prints how to start each part. There is no deploy target.

- **`api/`:** a framework-dependent Release build for any OS. Start it from inside `api/`, or it doesn't find `appsettings.json`. That file holds the local-dev `sa` password and JWT signing key:
  override `ConnectionStrings__Docker` and `Auth__SecureJwtKey`. `appsettings.<Environment>.json`, certificates and keys are left out.
- **`db/`:** publishing the dacpac also runs the post-deployment scripts, which seed the test login and the sample products. Not for a real database as it is.
- **`ui/`:** the SSR build with its packages bundled, so it needs no `node_modules`. The API address (`environment.ts`) is fixed at build time. Start it on port 4204,
  the only origin `Cors:AllowedOrigins` lets in.

## The database container (`compose.yaml`)

```bash
docker compose up -d --wait        # start it, and wait until it's ready
docker compose stop                # stop it; the data stays
docker compose down --volumes      # delete the databases of all three apps and start over
```

- **Image:** Microsoft's Azure SQL Database container, native on x64 and ARM64. It's a public preview, for development only. Pinned by digest, because Microsoft only publishes a `latest` tag.
- **Access:** published on `127.0.0.1` only, with every Linux capability dropped except `NET_BIND_SERVICE`.
- **Data:** in the `azure-sql-dev_data` volume, so removing or updating the container keeps the databases.
- **Shared:** the file is identical in all three sibling apps. Keep it that way: Compose recreates the container when the copies differ.
- **Fallback:** regular SQL Server 2025 also works. It has no ARM build, so on Apple Silicon it runs emulated. Give it its own name, because the two can't share a volume, and stop the other container first:

  ```bash
  docker compose stop
  SQL_CONTAINER_NAME=sql2025 SQL_IMAGE=mcr.microsoft.com/mssql/server:2025-latest ./run.sh
  ```

## Which database the API uses

- **macOS:** always the Docker container.
- **Windows:** the Docker container if it answers within 3 s. Otherwise the local SQL Server (`ConnectionStrings:LocalSqlServer`, Windows auth).
- The choice is logged at startup. On Windows, start Docker before the API. See [api](../backend/api.md).

## Test login

- Username `TestMerchantID`, password `Merchant123`.

## When `run.sh` stops with an error

It checks the usual problems first and says what to do. Problems that waiting can't fix
fail in seconds:

- **.NET SDK missing:** names the version `global.json` needs, the installed SDKs and the download page.
- **Port taken** (API, Angular dev server or SQL): checked before anything starts; names the process holding it (usually a leftover run, so `kill <pid>`).
- **Docker Desktop missing or slow to start:** says so instead of hanging.
- **Wrong SA password:** the password is fixed when the volume is first created. Offers `SQL_SA_PASSWORD='…' ./run.sh`, or deleting the container and its volume in Docker Desktop, which deletes every app's database.
- **Unusable `SQL_*` value** (weak password, bad port, system database): says what's wrong before starting anything.
- **Container doesn't start:** prints its last log lines (usually too little Docker memory: give it 4 GB).
- **Container paused or unhealthy:** resumes it, waits up to 30 s for it to recover, then restarts it.
- **Deploy or API failure:** prints the end of `.run/sqlpackage.log` or `.run/api.log`.
- **Changed `package-lock.json`** (e.g. after a `git pull`): reinstalls the npm packages before starting Angular.

## Gotchas

- **One-time setup:** `run.sh` runs `dotnet dev-certs https --trust` when the certificate is missing or not trusted; the system may ask for a password.
- **Browser shows `ERR_CERT_AUTHORITY_INVALID`:** run `dotnet dev-certs https --clean && dotnet dev-certs https --trust`. Never use `--export-path`, which regenerates the certificate.
- **Node SSR `AbortError`s** (only if a route that calls the API is rendered on the server again): Node doesn't read the keychain. That's why `run.sh` step 6 exports it.
- **Pinned versions:**
  - `sqlpackage` is pinned; don't bump it without checking the installed .NET runtime.
- **Formatting:** Prettier (`npm run format`, `npm run format:check`), configured the same in all three apps.
- The `sa` password is a local-dev credential only.
