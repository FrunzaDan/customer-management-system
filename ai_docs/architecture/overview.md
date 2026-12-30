# Architecture

Read when: you are new to this repo, a term is unclear, or the task crosses UI, API and database.
Last verified: 2026-12-26, 708c0121

A learning full-stack CRUD app: a merchant logs in and manages customer records, products and purchases.

| Layer | Folder | Tech |
|---|---|---|
| UI | `src/UI/` | Angular 22 (zoneless, signals, Signal Forms, SSR) |
| API | `src/API/CustomerManagementSystemApi/` | .NET 10 ASP.NET Core Web API, 4 projects + tests |
| DB | `src/DB/CustomerManagement/` | SQL Server, SSDT `.sqlproj` deployed with `sqlpackage` |

- `build.sh` — build everything; starts nothing. `test.sh` — every check and test. `build-test.sh` — both.
- `publish.sh` — make the release files (API, dacpac, UI) in `output/`; deploys nothing.
- `run.sh` — start the Docker database, deploy the schema, then start the API and UI.
- `src/API/Postman/` — Postman collection for manual API calls.
- `Documentation/Diagrams/` — early sketches; the docs below win where they disagree.

## Architecture

```
Browser ──► Angular dev server :4204 (SSR via Express in Node)
              │  JSON over HTTPS, Authorization: Bearer <jwt>
              ▼
           ASP.NET Core API :7145
             WebAPI (controllers, ApiControllerBase.Reply, GlobalExceptionHandler)
               → BusinessLogic (Features/*: one handler per action; Contracts; validation; JWT)
               → I*Repository (declared in BusinessLogic, implemented by DataAccess/Repositories:
                 StoredProcedureExecutor, ADO.NET, typed SqlParameters)
             Domain (read models, enums, field lengths) is shared by all three
              │  stored procedures only
              ▼
           SQL Server (Azure SQL Database container "azure-sql-dev" :1433, database CustomerManagement)
```

- **Result convention:** every mutating proc returns a `(Result, Message)` row. `Result = 0` means success; anything else is the HTTP status. The API wraps successes in `ResponseModel<T>` and turns every failure into RFC 9457 Problem Details.
- **Auth:** login returns a 15-minute JWT, kept in `sessionStorage`. The UI's `authGuard` verifies it before each protected route; an interceptor attaches it to every API call.

## A request end to end (editing a customer)

1. `update-customer` submits its Signal Form → `CustomerService.updateCustomer()` → `PATCH api/customer/update`.
2. `CustomerController` → `UpdateCustomerHandler` validates the fields (400 per field) → `ICustomerRepository` calls `Customer_Update`.
3. The proc's `(Result, Message)` row becomes a `ResponseModel`; `Reply()` returns it, or Problem Details for a non-success.
4. `CustomerAuditLogger` writes an `Edited` row (best-effort). The UI toasts, and the edit is written straight into the loaded list.

## Sibling apps

`employee-management-system` and `imalo-education-webapp` are kept aligned on purpose: names, data types, error handling, logging, the database connection,
and a set of [identical UI files](../frontend/ui-conventions.md#files-shared-with-the-sibling-apps). All three share the `azure-sql-dev` container.

## Glossary

- **Merchant** — the logged-in user (table `Merchant`). **Customer** — the managed record.
- **StatusCode** — `1901` active, `1903` deactivated, `1904` test.
- **RoleCode** — `1801`, the only role.
- **Depot** — the UI name for a product's warehouse (`Product.Warehouse`).
- **Sold / inventory / left** — `sold = InitialQuantity - QuantityOnHand`.
