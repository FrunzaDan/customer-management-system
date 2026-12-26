# Parallel work with several agents

Read when: more than one agent works on this repo at once, or you plan such work.
Last verified: 2026-12-26, 708c0121

## Who owns what

| Area | Paths |
|---|---|
| Database | `src/DB/CustomerManagement/` |
| API | `src/API/CustomerManagementSystemApi/` with its tests, `src/API/Postman/` |
| UI | `src/UI/` |
| Lead only | `BusinessLogic/Contracts/`, `Domain/Models/`, `src/UI/src/app/interfaces/`, `app.routes.ts`, `styles.css`, package files, the root scripts (`*.sh`), `compose.yaml`, `global.json`, `CLAUDE.md`, `ai_docs/index.md` |

Files shared with the sibling apps ([list](../frontend/ui-conventions.md#files-shared-with-the-sibling-apps)) also belong to the lead: one agent changes all copies.

A small feature is faster as one agent's vertical slice. Split by layer only when each layer has real work.

## Order: contract first

1. The lead fixes the contract: the proc's parameters and result sets, the request in `BusinessLogic/Contracts/`, the response in `Domain/Models/`, and its mirror in `src/UI/src/app/interfaces/`.
2. Database, API and UI then work in parallel. Nobody needs the others running: API tests replace the repositories with mocks, UI tests replace HTTP.
3. The lead merges in the order database, API, UI, runs `./build-test.sh`, then tries the change once with `./run.sh`: the procs and repositories have no automated test.

## Worktrees

- `git worktree add ../customer-<task> -b <branch>`, then `npm ci` in its `src/UI/`. Tests and `./build-test.sh` are safe in every worktree, but this 8 GB Mac
  takes one build or test run at a time.
- Only one copy of the app can run at a time. The ports are fixed in `launchSettings.json`, `angular.json`, `environment.ts` and `Cors:AllowedOrigins`.
- `run.sh` publishes its own schema over the database. A branch that changes the schema gets its own database: `SQL_DATABASE=CustomerManagement_<task> ./run.sh`
  (letters, digits and `_` only).
- The SQL container holds the databases of three apps. Never run `docker compose down --volumes`, and never edit `compose.yaml` in one repo only.

## Report (max 15 lines)

Files changed · checks run with results · contract changes needed · shared files whose sibling copies are now behind · what still needs a real run · open questions.
