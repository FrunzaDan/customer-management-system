# Customer Management System

A learning full-stack CRUD app: a merchant logs in and manages customers, products and purchases. A zoneless Angular 22 app with SSR (`src/UI/`) calls a
.NET 10 Web API (`src/API/CustomerManagementSystemApi/`), which reaches SQL Server only through stored procedures (`src/DB/CustomerManagement/`).

Before non-trivial work, read `ai_docs/index.md`, then open only the docs that match the task.

## Commands (repo root unless noted)

| Task | Command |
|---|---|
| Full check, starts nothing | `./build-test.sh` (`--skip-tests` for a faster one) |
| The same checks and tests without the full build | `./test.sh` |
| Build only | `./build.sh` |
| Release files in `output/`, deploys nothing | `./publish.sh` (builds first; no checks or tests) |
| API tests | `dotnet test --solution src/API/CustomerManagementSystemApi/CustomerManagementSystem.slnx` |
| API format check | `dotnet format src/API/CustomerManagementSystemApi/CustomerManagementSystem.slnx --verify-no-changes` |
| DB project | `dotnet build src/DB/CustomerManagement/CustomerManagement.sqlproj` |
| UI checks (in `src/UI/`) | `npm run lint`, `npm run format:check`, `npm test -- --watch=false`, `npm run build` |
| Run the app | `./run.sh` (Docker database, schema, API, UI; opens a browser) |

## Environment

- UI `http://localhost:4204`, API `https://localhost:7145`, SQL Server 1433. Check a port before starting anything.
- The `azure-sql-dev` container also holds the databases of employee-management-system and imalo-education-webapp.
- No e2e tests, no CI, no API client generator: `src/UI/src/app/interfaces/` mirrors the C# models by hand.

## Hard rules

- Never run `docker compose down --volumes`: it deletes the databases of all three apps. `compose.yaml` stays identical in all three repos.
- Data access only through stored procedures with typed parameters; never `AddWithValue`, never SQL built from strings.
- The schema changes only through the `.sqlproj`, published by `run.sh`. No migration scripts.
- A column change touches the table, its procs, `FieldLengthConstants`, the typed `SqlParameter`, the C# model and the TypeScript interface.
- A regex exists twice, in C# (`Validations/`, `RegexConstants`) and `environment.ts`. Change both.
- Errors are Problem Details: no try/catch in controllers, handlers or repositories (the audit write is the one exception).
- UI state a template reads must be a signal: the app is zoneless.
- Before editing a file the sibling apps share, see `ai_docs/frontend/ui-conventions.md`: all copies change together.
- Limitations listed under "Gotchas" in the docs are accepted. Don't fix them without asking.
- No test covers the procs or repositories. If you change one and didn't run the app, say so.

When code and docs disagree, trust the code and fix the doc in the same change.
