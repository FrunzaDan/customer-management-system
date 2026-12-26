# Customer Management System — Angular UI

Angular 22 frontend for the Customer Management System: zoneless change detection (no `zone.js`), signals for all component state, standalone components, and SSR via `@angular/ssr` (Express server, hydrated client-side).

This isn't usually run standalone in dev — use `./run.sh` from the repo root, which starts the DB, API, and this app together (and wires up TLS trust for SSR's Node-side `fetch()` calls). See the repo root `README.md` and `ai_docs/workflows/build-and-run.md` for the full flow.

## Development server

`npm start` (equivalent to `ng serve`) runs this app alone against the `apiUrl` set in `src/environments/environment.ts` (`https://localhost:7145` by default) — the API must already be running separately. Navigate to `http://localhost:4204/`.

## Code scaffolding

`ng generate component component-name` (or `directive|service|guard|interface`). New components should be standalone and use `inject()` + signals, matching the rest of the app — see `ai_docs/frontend/app.md` in the repo root.

## Build

`ng build` (or `npm run build`, used by the repo root `build.sh`). Output goes to `dist/` (browser bundle plus the Express SSR server, which `npm run serve:ssr:customer-management-system` starts).

## Formatting and linting

`npm run format:check` (Prettier) and `npm run lint` (angular-eslint); `npm run format` rewrites files in place. The repo root `build-test.sh` runs the format check and lint after building.

## Running unit tests

`ng test` runs the unit tests via **Vitest** (`@angular/build:unit-test`), not Karma — this project was scaffolded straight onto Vitest, so there's nothing to migrate away from. `describe`/`it`/`expect`/`vi` are globally available, no imports needed. Add `--watch=false` for a single non-interactive run.

## Running end-to-end tests

No e2e test runner is currently configured.

## Further help

`ng help` or the [Angular CLI reference](https://angular.dev/cli). For how this specific app is wired (routing, auth guard, zoneless state, services), see `ai_docs/` in the repo root.
