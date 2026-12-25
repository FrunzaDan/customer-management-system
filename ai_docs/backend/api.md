# API

Read when: adding or changing an endpoint, handler, repository, validation, error response, login or setting.
Last verified: 2026-12-25, 2b1d2281

The ASP.NET Core Web API (.NET 10) under `src/API/CustomerManagementSystemApi/`. Tests: [testing](../testing/testing.md).

## Where things go

- Project references (Clean Architecture): `Domain` ← `BusinessLogic` ← `DataAccess`; `WebAPI` → `BusinessLogic` + `DataAccess` (composition root only).
  BusinessLogic references no ASP.NET or SQL package.
- `WebAPI/`: `Program.cs` (options, pipeline, JwtBearer, CORS, rate limiter), `Controllers/` (all derive from `ApiControllerBase`),
  `ErrorHandling/GlobalExceptionHandler.cs` (the one place unhandled exceptions are logged).
- `BusinessLogic/Features/<Area>/`: one `<Action>Handler` per endpoint; areas are `Customers`, `Purchases`, `Products`, `AuditLog`, `Auth`. Also here:
  `CustomerListQuery` (sort and search checks shared by list and export), `CustomerCsvExporter`, `CustomerAuditLogger`, `JwtCreation` (also the password and role check), `PasswordHasher`.
- `BusinessLogic/Contracts/` (requests, `ResponseModel<T>`, `PagedResponse<T>`), `Abstractions/` (the repository interfaces), `Validations/` (email, phone number and address rules),
  `Constants/` (`RegexConstants`; `PagingConstants`, max page size 100), `Configuration/AuthOptions`.
- `DataAccess/Repositories/`: one class per interface; each owns its parameter builders and row mappers. `DataAccess/DBConnection/`: `SqlConnectionFactory`,
  `StoredProcedureExecutor` (one procedure per call), `StoredProcedureResults` (shared `(Result, Message)` readers), `SqlExtensions`.
- `Domain/`: `Models/` (read models and enums only), `Constants/FieldLengthConstants.cs`.
- `Directory.Build.props`, `Directory.Packages.props`: shared settings and central package versions.

## Pipeline (`Program.cs`, in order)

1. `UseHttpLogging`
2. `UseExceptionHandler`
3. `UseStatusCodePages`
4. `Cache-Control: no-store`
5. CORS
6. HTTPS redirection
7. `UseRateLimiter`
8. authentication
9. authorization
10. `/health`
11. controllers

Other settings:

- **HSTS:** sent outside Development only.
- **CORS:** only `Cors:AllowedOrigins`, which is the UI on port 4204.
- **OpenAPI and Swagger UI:** at `/openapi/v1.json` and `/swagger`, Development only.
- **Rate limit:** the `"login"` policy allows 5 requests per minute per IP, and is applied only to `POST /access-token`.

## Configuration (options pattern)

- Two sections are bound, each with `AddOptions<T>().BindConfiguration(...).ValidateDataAnnotations().ValidateOnStart()`:
  - `Auth` → `AuthOptions`, with keys `SecureJwtKey` (32+ characters), `JwtIssuer`, `JwtAudience` and `AccessTokenTimeoutMinutes` (1–1440).
  - `ConnectionStrings` → `DatabaseOptions`, with keys `Docker` (required) and `LocalSqlServer` (optional).
- A bad value stops startup with an `OptionsValidationException` naming the key.
- Consumers take `IOptions<T>`.
- Per-machine overrides go in user-secrets or environment variables (`Auth__…`, `ConnectionStrings__…`).

## Database connection

- `SqlConnectionFactory` picks a connection string once per process, on first use:
  - **macOS/Linux:** always `ConnectionStrings:Docker`, the Azure SQL Database container. SQL Server has no macOS build.
  - **Windows:** it tries Docker with a 3-second probe, then falls back to `ConnectionStrings:LocalSqlServer` (Windows auth).
- The choice is logged as event 3 (Docker) or event 4 (the local fallback, a warning).
- `run.sh` passes `ConnectionStrings__Docker` for the container it started.
- Each call opens its own connection and disposes it. SqlClient pools the physical connections.

## Errors (RFC 9457 Problem Details)

- **Successes** use the `ResponseModel<T>` envelope. **Every error** is Problem Details.
- **`400`:**
  - binding failures come from `[ApiController]`;
  - business-rule failures come from the handlers, and `Reply()` turns them into Problem Details.
- **`401`/`403`:** bad credentials or role, or a missing or expired token.
- **`404`/`409`:** from the proc's `(Result, Message)` row.
- **`429`:** the login rate limit.
- **`500`:** anything thrown, handled by `GlobalExceptionHandler`. `detail` is included in Development only. If the client has already aborted the request (a cancelled navigation or a superseded search), the handler logs at Debug and ends with `499` instead.
- There's no try/catch in controllers, handlers or repositories. The exceptions are the best-effort audit write and the connection probe in `SqlConnectionFactory`.

## Logging

- Built-in `Microsoft.Extensions.Logging`.
- Console format: JSON in `appsettings.json`; `simple` in Development.
- Access log: one line per request with method, path, status and duration. No headers or bodies, and `/health` is excluded.
- App logs are `[LoggerMessage]` methods with shared event ids across the three APIs:
  - 1 = unhandled exception;
  - 2 = audit write failed;
  - 3/4 = which database was chosen;
  - 5 = the client aborted the request (Debug).

## Endpoints

- **`/api/authentication`:**
  - `POST /access-token`, which is rate-limited;
  - `GET /verify-token`, which requires `[Authorize]`.
- **`/api/customer`** (every endpoint requires `[Authorize]`):
  - Customers: `POST /create`, `GET /get?searchTerm=`, `GET /all` (paged, search, sort), `GET /export` (CSV), `PATCH /update`, `PATCH /deactivate`, `PATCH /reactivate`, `DELETE /delete`.
  - Audit log: `GET /audit-log?customerId=`, `GET /audit-log/all`, `DELETE /audit-log/all` (role `1801`).
  - Purchases: `GET /purchases`, `POST /purchase` (optional `purchasedAt` backdates a test customer's purchase; a future date is `400`).
  - Charts: `GET /insights` (one anonymous row per customer: status, gender, birth date, enrollment date, county, purchase count; plus purchases and revenue per month).
- **`/api/product`** (every endpoint requires `[Authorize]`): `GET /all`, `GET /get?productId=` (the product and its buyers), `POST /create`, `POST /reset-stock` (demo: every product back to its initial stock).
- **`GET /health`:** liveness only, no auth.
- **Creates:** `POST /api/customer/create` and `POST /api/product/create` return the new GUID as `data`. Other mutations return no `data`.

## Naming

- Every async method ends in `Async`, in the handlers and the data layer. Controller actions are the exception, since their routes are explicit.
- **Handlers:** one class per endpoint, named `<Action>Handler` (`CreateCustomerHandler`, `GetCustomersHandler`, `ResetProductStockHandler`, …), with a single `HandleAsync`. Its constructor takes only the repository it uses (and `ICustomerAuditLogger` for audited writes). Controllers take the handler as an action parameter with `[FromServices]`; register new handlers in `BusinessLogicDependencyInjection`.
- **Repositories:** one interface per area in `BusinessLogic/Abstractions`, one method per stored procedure, implemented in `DataAccess/Repositories`.
- Collections are returned as `IReadOnlyList<T>`.

## Validation and data types

- **Requests and responses are separate models.**
  - Requests are all-nullable, and the handlers return a `400` per field.
  - Responses are `sealed record`s with `required` members.
- **Types:** IDs are `Guid`, dates are `DateOnly`, and timestamps are UTC `DateTime` (serialized with a trailing `Z`).
- **Codes are enums:**
  - `Gender`, `CustomerStatus` and `MerchantRole` serialize as numbers.
  - `AuditAction` serializes by name.
- **Lengths:** `FieldLengthConstants` mirrors the column lengths.
- **SQL parameters are typed** (`AddVarChar`, `AddGuid`, …). `AddWithValue` is never used.
- **JSON:** System.Text.Json, camelCase, nulls written as `null`.

## Auth

- **Login:** `IMerchantRepository.GetMerchantAuthDataAsync` reads the hash, salt and role (`Merchant_GetAuthData`); `JwtCreation` verifies PBKDF2-SHA256 with `PasswordHasher`: 100k iterations, a 16-byte salt, and `FixedTimeEquals`. An unknown username is hashed against a dummy salt, so it takes as long as a wrong password. Only a successful login updates `LastInteractionAt` (`Merchant_RecordLogin`).
- **Token:** `JwtCreation` signs an HMAC-SHA256 JWT with these claims: `sub` and `unique_name` (both the username), `role`, `amr` (`pwd`), `jti` and `iat`. The expiry comes from `AccessTokenTimeoutMinutes`.
- **Validation:** only `AddJwtBearer`, which checks the signature, issuer, audience and lifetime with `ClockSkew = 0`.

## Gotchas

- A regex exists twice, in C# `Validations/` and in Angular `environment.ts`. Change both.
- When changing a column, also change the proc parameter, `FieldLengthConstants` and the typed `SqlParameter`.
- Every new timestamp read goes through `GetUtcDateTime`.
- Known and accepted limitations:
  - the committed JWT key is a placeholder;
  - there is no token revocation;
  - there is a single role;
  - the `403` message shows the role code.
