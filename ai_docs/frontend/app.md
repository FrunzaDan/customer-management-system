# Frontend app

Read when: adding a page, route, service or form, or changing sign-in, data loading or SSR.
Last verified: 2026-12-26, 708c0121

The Angular 22 app under `src/UI/`: zoneless, standalone components, signals, SSR. Naming, feedback and styles: [ui-conventions](ui-conventions.md). Charts: [charts](charts.md).

## Where things go

- `src/environments/environment.ts` — `apiUrl` (`https://localhost:7145`) plus the email, phone number and username regexes.
- `src/app/app.config.ts`, `app.routes.ts`, `app.ts` (the shell).
- `src/app/services/`: one service per API area, the auth pieces, and the shared helpers. `src/app/components/`: one folder per page or widget.
- `src/app/interfaces/`: mirrors of the API's JSON, written by hand. `GenericResponse<T>` is the API's `ResponseModel<T>`.
- `src/app/utils/random-customer.ts`, `random-purchases.ts`: the About page's test data.

## Config

- **Zoneless:** there's no `zone.js` and no zoneless provider; zoneless change detection is the Angular default.
- `app.config.ts` sets up:
  - `provideBrowserGlobalErrorListeners()`;
  - the router, with component input binding, in-memory scrolling (scroll to top, anchors), `canceledNavigationResolution: 'computed'` and view transitions (initial one skipped);
  - `AppTitleStrategy` as the `TitleStrategy`;
  - hydration with event replay and no incremental hydration;
  - `provideHttpClient(withFetch(), withInterceptors([apiLoggerInterceptor, authTokenInterceptor, authErrorInterceptor]))`.
- **Render modes** (`app.routes.server.ts`): `/login` is prerendered; every other route renders only in the browser (`RenderMode.Client`). Keep guarded routes that way: the session is in `sessionStorage`, which the server can't read, so `authGuard` there always redirects to `/login`, and that page clears the session. `app.routes.server.spec.ts` checks it. Unknown addresses show the app's not-found page with status 200.
- Every route is lazy (`loadComponent`) and has a `title`. `AppTitleStrategy` appends " · Customer Management System".

## Auth

- **Login:** `POST /access-token`. The token goes into `sessionStorage`, and the app navigates to `/customers`.
- **Adding the token:** `authTokenInterceptor` adds the bearer token only to requests whose URL starts with `apiUrl`.
- **Route guard:** `authGuard` calls `GET /verify-token` before every protected route. Only a `401`, or having no token, clears the session and goes to `/login?sessionExpired=true`. Any other failure (network, `5xx`) says nothing about the token, so the page opens and shows its own load error.
- **Mid-page 401s:** `authErrorInterceptor` handles a `401` from any other call the same way. The guard and the interceptor are kept separate on purpose.
- **Logout:** clears the session explicitly before navigating.

## Routes

| Route | Component |
|---|---|
| `/login` | `user-login` |
| `/customers` (`/` redirects here) | `home` → `customer-list` |
| `/customers/:customerId` | `customer-details` (record, purchases, audit trail — latest 10, then "…" to show the rest) |
| `/create-customer`, `/customers/update/:customerId` | `create-customer`, `update-customer` |
| `/products`, `/products/:productId`, `/create-product` | `products`, `product-details`, `create-product` |
| `/charts` | `charts` |
| `/audit-log` | `global-audit-log` |
| `/about` | `about` (API-logging toggle, test-customer generator; `enrollmentDate` is random between 2005-01-01 and 2025-12-01) |
| `**` | `page-not-found` |

- Route params bind to signal inputs (`customerId = input<string>()`).

## Data loading

- **Every read is a resource:** `httpResource` in services, and `rxResource` where a page combines several Observables. `subscribe()` is only for one-off actions such as create, update, delete and export.
- **`CustomerService`:**
  - **List:** `loadCustomers(params)` sets a params signal, and `customersResource` refetches on each change. A newer request cancels the older one.
  - **While loading:** a `linkedSignal` keeps the last page on screen during a load and after a failed one.
  - **One customer:** `getCustomer(id)` returns an Observable. `customer-details` and `update-customer` each key an `rxResource` on the route id; the details page reloads it after a deactivate or reactivate.
  - **After a change:** an update, status change or delete is written straight into the loaded list, with no refetch.
- `GlobalAuditLogService`, `AuditLogService`, `PurchaseService` and `CustomerInsightsService` follow the same pattern.
- **`ProductService`** is shaped like the employee app's `OfficeService`: `loadProducts()` feeds an `httpResource`, while `fetchProducts()` and `getProductDetails(id)` are one-off Observables. `product-details` keys an `rxResource` on the route id.
- **Retries:** deactivate and reactivate retry only on status 0 or ≥500, with backoff. After a reactivate, the list re-reads that row from the server, because the restored status may be Test rather than Active.
- **Customer list:**
  - search (debounced 300 ms), sort and paging all happen on the server;
  - page size is 50;
  - bulk actions deactivate the active customers and delete the rest, one call each.
- **CSV export:** uses the list's current search and sort, requests a `blob` and downloads it client-side.
- **Health banner:** `HealthService` polls `/health` every 15 s, in the browser only. `App` shows an "API is not running" card when it fails.

## Forms (Signal Forms)

- `form()`, `[formField]` and `[formRoot]` with `submission: { action, onInvalid }`. There's no `FormGroup` or `ngModel`.
- `customer-form-fields/customer-form.ts` holds the model, the schema and the mappers.
- `update-customer`'s model is a `linkedSignal` from the customer its `rxResource` loads.
- **Unsaved changes:** `unsavedChangesGuard` plus `beforeunload`. "Dirty" means the values differ from the baseline.
- **Birth date:** `<input type="date">`, whose value is `YYYY-MM-DD` both ways.

## Gotchas

- The app is zoneless, so any state the template reads must be a signal.
- `linkedSignal` is lazy: it only remembers a page that something has read.
- `value()` throws while a resource is in error. Guard reads with `hasValue()`.
- A route rendered on the server would call the API through Node's `fetch`, which has its own TLS trust. None does now. See [build-and-run](../workflows/build-and-run.md).
