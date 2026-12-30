# Index

Open only the rows that match the task.

| Read when... | File | Lines |
|---|---|---|
| New here, a term is unclear, or the task crosses UI, API and database | [architecture/overview](architecture/overview.md) | 58 |
| Endpoints, handlers, repositories, validation, 4xx/5xx errors, login and JWT, settings, logging | [backend/api](backend/api.md) | 134 |
| Tables, columns, stored procedures, seed data; lifecycle, purchase and stock rules | [backend/database](backend/database.md) | 96 |
| Pages, routes, services, data loading, forms, sign-in, SSR | [frontend/app](frontend/app.md) | 83 |
| The `/charts` page and chart components | [frontend/charts](frontend/charts.md) | 17 |
| Any template, CSS, message or name; files shared with the sibling apps | [frontend/ui-conventions](frontend/ui-conventions.md) | 67 |
| Adding or running tests, one test only, what no test covers | [testing/testing](testing/testing.md) | 38 |
| Build or start fails; Docker, TLS certificate, test login; release files | [workflows/build-and-run](workflows/build-and-run.md) | 100 |
| Several agents at once, worktrees | [workflows/multi-agent](workflows/multi-agent.md) | 36 |

## Feature map

In `src/API/CustomerManagementSystemApi/`, `Features/` is in `CustomerManagementSystem.BusinessLogic/` and `Tests/` is `CustomerManagementSystem.Tests/`. UI paths are under
`src/UI/src/app/`, procs under `src/DB/CustomerManagement/StoredProcedures/`. Specs sit beside their UI file. Every endpoint is also called in `Tests/Endpoints/`.

| Feature | Frontend | Backend | Tests |
|---|---|---|---|
| Login | `components/user-login/`, `services/auth*.ts` | `Features/Auth/`, `Merchant_*.sql` | `Tests/Features/Auth/`, `Tests/Security/` |
| Customer list, bulk actions, CSV | `components/customer-list/` | `Features/Customers/`, `Customer_List.sql` | `Tests/Features/Customers/` |
| Customer create, edit, details | `components/customer-form-fields/`, `customer-details/` | `Features/Customers/`, `Customer_*.sql` | `Tests/Features/Customers/`, `Tests/Validations/` |
| Products, stock | `components/products/`, `product-details/`, `create-product/` | `Features/Products/`, `Product_*.sql` | `Tests/Features/Products/` |
| Purchases | `services/purchase.service.ts`, `components/customer-details/` | `Features/Purchases/`, `CustomerPurchase_*.sql` | `Tests/Features/Purchases/` |
| Audit log | `components/global-audit-log/` | `Features/AuditLog/`, `CustomerAuditLog_*.sql` | `Tests/Features/AuditLog/` |
| Charts | `components/charts/` | `Features/Customers/GetCustomerInsightsHandler.cs`, `Report_GetCustomerInsights.sql` | `charts-data.spec.ts`, `Tests/Features/Customers/` |
| Test-data generator | `components/about/`, `utils/random-*.ts` | the normal create endpoints | `random-*.spec.ts` |

For people, not for tasks: `README.md`, `ARCHITECTURE_AND_DESIGN.md`, `Documentation/` (its diagrams are early sketches; the docs above win).
