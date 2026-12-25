# Testing

Read when: adding or running tests, or deciding what a change still needs checked by hand.
Last verified: 2026-12-25, 2b1d2281

## Commands

| What | Command |
|---|---|
| All API tests (repo root) | `dotnet test --solution src/API/CustomerManagementSystemApi/CustomerManagementSystem.slnx` |
| One API test class | the same, plus `--filter-class '*PasswordHasherTests'` |
| All UI tests (in `src/UI/`) | `npm test -- --watch=false` |
| One UI spec | the same, plus `--include='src/app/utils/chart-scale.spec.ts'` |

Run `dotnet test` from inside the repo, so the root `global.json` selects Microsoft Testing Platform.

There are no browser (e2e) tests and no CI workflow, whatever comments in `build.sh` suggest: `./build.sh` is the full check.

## API tests

- **Setup:**
  - `xunit.v3.mtp-v2` on Microsoft Testing Platform, selected by the repo-root `global.json`.
  - `Moq` for mocks and `FakeLogger` for log assertions.
  - `dotnet test --coverage` for coverage.
- **Covered:** validations, every handler (`Tests/Features/<Area>/<Handler>Tests.cs`, mirroring BusinessLogic), `JwtCreation`, `PasswordHasher` and `SqlConnectionFactory` (with a faked probe).
- **In-memory pipeline tests** (`WebApplicationFactory`):
  - `ErrorResponseTests` and `GlobalExceptionHandlerTests`;
  - `StartupValidationTests`;
  - `Security/EndpointAuthorizationTests`: every `api/` route in the live route table must answer 401 without a token (only the login is allow-listed), and `DELETE audit-log/all` needs role `1801`. Tokens are minted in the test with the same signing key. Use an `https://localhost` client, because following the HTTPS redirect drops the `Authorization` header.
  - `Endpoints/CustomerEndpointTests`, `ProductEndpointTests` and `AuthenticationEndpointTests`: every endpoint called the way the UI calls it (URL, method, query/body), through the real controller and handler, with only the five repositories replaced by Moqs (`Endpoints/ApiHost`: `Customers`, `Purchases`, `Products`, `AuditLog`, `Merchants`). Each test checks the call that reaches the repository, the response (the `ResponseModel` envelope or a Problem Details error) and the audit entry with the signed-in user.
- **Architecture:** `Architecture/LayerDependencyTests` (NetArchTest): Domain references no other layer, ASP.NET Core or SqlClient; BusinessLogic references neither DataAccess, WebAPI, ASP.NET Core nor SqlClient; DataAccess references neither WebAPI nor ASP.NET Core; controllers reference neither DataAccess nor SqlClient.
- No test needs a database, so the stored procedures and the repositories (parameters and reader mapping) are not covered by any test.

## UI tests

- Vitest through `@angular/build:unit-test`, using the default `ng new` setup.
- **HTTP:** `HttpTestingController`. Resource specs call `TestBed.tick()` to send the request, then `await ApplicationRef.whenStable()` after `flush()`.
- **Components:** use `fixture.componentRef.setInput(...)`. Logic-only specs use `TestBed.runInInjectionContext`; list and details pages also render rows and click the real buttons (sort, paging, row actions), so a miswired template fails a test.
