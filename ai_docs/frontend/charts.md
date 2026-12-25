# Charts page

Read when: changing `/charts`, a chart component, or the insights endpoint's use in the UI.
Last verified: 2026-12-25, 2b1d2281

Everything is in `src/UI/src/app/components/charts/`. The chart components and `utils/chart-*.ts` are [shared with the sibling apps](ui-conventions.md#files-shared-with-the-sibling-apps), except `stock-health-chart`.

- The charts are hand-built inline SVG/HTML, with no chart library. The pure transforms live in `charts/charts-data.ts` and the shared `utils/chart-stats.ts`, both with specs.
- **Data:** `CustomerInsightsService` loads `GET /insights` (one anonymous row per customer plus monthly sales) and the page does all grouping client-side. `loadInsights()` reloads on every visit, so newly generated test data shows up.
- **Layout:** a gradient "At a glance" band of `kpi-tile`s (numbers count up; the customers and revenue tiles have sparklines), then "Customer base" and "Sales and catalogue". Several cards end in a `.chart-insight` pill that states the takeaway (busiest year, largest age group, share of 6+ year customers, share of repeat buyers).
- **Customer base:** customers enrolled (monthly/yearly toggle, defaults to yearly), base growth (cumulative, doesn't subtract deleted customers), status and gender donuts, age groups, loyalty (years since `enrollmentDate`), top 8 counties, purchases per customer.
- **Sales and catalogue:** revenue over time (valued at each product's **current** price, since the price paid isn't stored), then the catalogue charts from `ProductService.products`: revenue by category and units sold by category (top 7 categories plus "Other"), the 10 best-selling products, and stock health, which flags categories ≥85% sold.
- **Series:** monthly and yearly series fill empty periods with 0, so the axis keeps real spacing. Whole-number data gets whole-number gridlines.
- **Components**: `time-series-chart` (bars or a smooth area line; hover or arrow keys show a tooltip, announced through an `aria-live` region; `viewWidth` is 900 by default and 480 in half-width cards so text stays readable), `donut-chart` (hover a slice or legend row to read it in the centre), `kpi-tile`, `ranked-bar-chart` (`color` input), `stock-health-chart`.
- **Axis and labels:** the axis math comes from the shared `utils/chart-scale.ts`. Money labels are whole RON through the `ron` pipe (`ron.transform(value, '1.0-0')`), as in the Imalo charts.
- **Colour:** series use `--chartColor1..8` from `styles.css`; `--dangerColor1` marks flags. Donut legends always print the label, value and percentage, so colour is never the only cue. Don't give Bootstrap class names (`.tooltip`, `.popover`) to SVG parts: Bootstrap styles them globally (its `.tooltip` is `opacity: 0`), which is why the chart tooltip is `.chart-tooltip`.
- **Motion:** bars rise, lines draw, arcs sweep and numbers count up once on load; the hero background drifts slowly. All of it is CSS or `requestAnimationFrame`, and it is switched off under `prefers-reduced-motion`.
