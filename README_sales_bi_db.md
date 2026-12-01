# Multi-Branch Sales & Business Intelligence

An advanced-level MySQL **analytical database** for a company with branches in several regions. It captures sales transactions, returns, salesperson targets and tiered commissions, and answers business questions with window functions, recursive CTEs, rolling totals and year-over-year comparisons. It also shows basic **query optimization and indexing**.

The whole database is created by **one SQL script** (`sales_bi_db_project.sql`).

![MySQL](https://img.shields.io/badge/MySQL-8.0%2B-blue) ![Tool](https://img.shields.io/badge/Tool-MySQL%20Workbench-orange) ![Level](https://img.shields.io/badge/Level-Advanced-red)

---

## Business goal

Create an analytical database for branch, product, customer, salesperson and regional sales performance.

## Core modules

| Module | What it does |
|---|---|
| Branch and territory management | Country > zone > state hierarchy, six branches (Ahmedabad opened in June 2025) |
| Product and category dimensions | Categories with sub-categories, 16 products with price and cost |
| Customer segments | Retail, Corporate, Wholesale |
| Sales transaction capture | A sale and its lines saved in one transaction, with automatic totals |
| Targets and commission rules | Monthly target per salesperson, four commission tiers |
| Returns and adjustments | Product returns and price adjustments with strict limits |
| Business KPI reporting | Branch KPIs, ranking, growth, segments, profitability |

## Database design

**15 tables** · **4 views** · **12 stored procedures** · **12 triggers**

```mermaid
erDiagram
    REGIONS ||--o{ REGIONS : "parent of"
    REGIONS ||--o{ BRANCHES : "contains"
    REGIONS ||--o{ CUSTOMERS : "located in"
    BRANCHES ||--o{ EMPLOYEES : "employs"
    EMPLOYEES ||--o{ EMPLOYEES : "manages"
    PRODUCT_CATEGORIES ||--o{ PRODUCT_CATEGORIES : "parent of"
    PRODUCT_CATEGORIES ||--o{ PRODUCTS : "groups"
    BRANCHES ||--o{ SALES : "records"
    EMPLOYEES ||--o{ SALES : "sells"
    CUSTOMERS ||--o{ SALES : "buys"
    SALES ||--|{ SALES_ITEMS : "contains"
    PRODUCTS ||--o{ SALES_ITEMS : "sold as"
    SALES_ITEMS ||--o{ RETURNS : "returned or adjusted"
    EMPLOYEES ||--o{ TARGETS : "has"
    EMPLOYEES ||--o{ COMMISSIONS : "earns"
    BRANCHES ||--o{ MONTHLY_BRANCH_SUMMARY : "summarised in"
```

Supporting tables: `commission_rules` (tiers), `invoice_sequence` (invoice numbering), `audit_log` (trigger-filled).

### Two hierarchies for recursive CTEs

- **Organisation:** Sales Director > Regional Managers > Branch Managers > Sales Executives (21 employees)
- **Geography and products:** Country > Zone > State, and Category > Sub-category

### Commission tiers

| Achievement of target | Commission on net sales |
|---|---|
| Below 80% | 0.5% |
| 80% to below 100% | 1.0% |
| 100% to below 120% | 1.5% |
| 120% and above | 2.0% |

## Advanced SQL topics demonstrated

| Topic | Where it appears |
|---|---|
| Window functions and ranking | `RANK`, `DENSE_RANK`, `NTILE`, `ROW_NUMBER` in the ranking and profitability reports |
| Recursive CTEs | Org chart view, category path view, team sales rollup, region rollup, and a trigger that blocks reporting loops |
| Rolling totals | 3-month and 12-month rolling sums and averages with `ROWS BETWEEN` |
| Year-over-year comparison | `LAG(..., 12)`, self join on `month_start - 1 YEAR`, YTD versus last-year YTD |
| Views | Sales fact view, employee monthly net sales, hierarchy views |
| Stored procedures | Sale capture, returns, targets, commissions, summary refresh, KPI reports |
| Query optimization | Section 8: `EXPLAIN` before and after indexes, a covering index, a summary table |
| Indexing | Composite indexes on branch, employee and customer with date |
| Triggers | Automatic sale totals, immutable sale lines, return limits, hierarchy guard, audit |

## Business rules enforced

- A sale is saved with all its lines in one transaction. Any error rolls back the whole sale.
- The salesperson must be an active Sales Executive of the same branch, hired before the sale date.
- A sale cannot be dated before its branch opened.
- Discount is limited to 30% per line.
- Sale lines can never be edited or deleted. Mistakes are corrected with a return or a price adjustment.
- A return cannot exceed the quantity sold, and total refunds cannot exceed the line amount.
- A sale with returns cannot be cancelled, and a cancelled sale cannot be reopened.
- Invoice numbers come from a locked sequence, so they never repeat.
- Nobody can be set as their own manager, directly or through the chain.

## Sample data

Jan 2025 to Nov 2026, so every month has a previous-year comparison (except Ahmedabad, which opened in June 2025).

| Item | Volume |
|---|---|
| Branches / employees | 6 / 21 |
| Products / categories | 16 / 10 |
| Customers | 40 (20 Retail, 12 Corporate, 8 Wholesale) |
| Sales | About 875, of which 19 cancelled |
| Sale lines | About 1,750 |
| Returns and adjustments | 133 |
| Monthly targets and commissions | 266 each |

The data is generated by deterministic SQL, so it is identical on every run. October and November are busier (festive season) and 2026 is higher than 2025.

## Reports

| Report | How to run |
|---|---|
| Branch KPI report (YTD vs last year) | `CALL sp_branch_kpi(2026, 11);` |
| Target versus achievement per salesperson | `CALL sp_target_vs_actual(2026, 10);` |
| Branch target vs achievement by month with YTD | Query in section 7 (report 2b) |
| Salesperson ranking | `CALL sp_salesperson_ranking(2026, 11);` |
| Monthly growth: MoM, YoY, rolling, YTD | Query in section 7 (report 4) |
| Customer segment analysis | Segment summary, top 3 customers per segment, quarterly pivot |
| Product profitability with ABC class | Query in section 7 (report 6) |
| Org chart, team rollup, region rollup, category rollup | Recursive CTE reports (7a to 7d) |
| Year-over-year by branch and by category | Reports 8a and 8b |
| Commission summary | Report 9 |

KPIs reported per branch: net sales, orders, average order value, units, gross margin %, return rate %, target achievement %, last-year net sales, YoY growth % and rank.

## Getting started

### Requirements
- MySQL Server 8.0 or newer (8.0.19+ recommended)
- MySQL Workbench

### Run it
1. Start the MySQL service and connect in Workbench (for example `Local instance MySQL80`).
2. Open the script in the **connected** tab: **File > Open SQL Script** > `sales_bi_db_project.sql`.
3. Press **Ctrl+Shift+Enter**. Loading the sample data takes a few seconds.
4. Check the **Output** panel for green ticks. Reports appear as result tabs.

The script turns off Workbench's *Safe Updates* setting for the session (`SET SQL_SAFE_UPDATES = 0`) because it uses set-based `UPDATE` statements.

### Check that it worked
```sql
USE sales_bi_db;
SHOW TABLES;
SELECT COUNT(*) AS sales FROM sales;
SELECT * FROM monthly_branch_summary ORDER BY month_start DESC LIMIT 6;
```

## Record a sale

```sql
CALL sp_record_sale(
    1, 10, 5, '2026-11-28',     -- branch, salesperson, customer, date
    1, 2, 0,                    -- product 1, quantity 2, discount 0%
    5, 3, 5,                    -- product 5, quantity 3, discount 5%
    NULL, NULL, NULL,           -- third line not used
    @sale_id, @msg);
SELECT @sale_id, @msg;
```

After recording sales, refresh the summary table so KPIs include them:

```sql
CALL sp_refresh_summary('2026-11-01', '2026-11-30', @msg);
```

## Demo walkthrough

| Action | Expected result |
|---|---|
| Valid sale | `SUCCESS: sale ... recorded, total = ...` |
| Salesperson from another branch | `FAILED: Salesperson does not work at this branch` |
| Discount above 30% | `FAILED: Check constraint 'chk_item_discount' is violated.` |
| Unknown product | `FAILED: Product not found` |
| Sale before the branch opened | `FAILED: Sale date is before the branch opened` |
| Return of too many units | `FAILED: Return quantity exceeds the quantity sold` |
| Refund larger than the line | `FAILED: Total refund exceeds the line amount` |
| Cancelling a sale that has returns | `FAILED: Sale has returns and cannot be cancelled` |
| Making the Sales Director report to a salesperson | `FAILED: Invalid manager: this would create a reporting loop` |

## Query optimization section

Section 8 runs `EXPLAIN` so you can compare plans:

1. `WHERE YEAR(sale_date) = 2026` (cannot use an index) versus a date range (can).
2. The same range query before and after `CREATE INDEX idx_sales_date`.
3. A **covering index** where MySQL answers from the index alone (`Using index`).
4. The **summary table** `monthly_branch_summary`, which answers branch KPIs by reading a few rows instead of thousands.

Things to look at in each plan: `type` (ALL means a full scan), `key` (index used), `rows` (estimate) and `Extra`.

## Project structure

```
sales-bi-db/
├── sales_bi_db_project.sql   # schema, triggers, procedures, views, data, demo, reports, EXPLAIN
├── README.md
└── docs/
    └── er_diagram.png        # optional: Workbench > Database > Reverse Engineer
```

## Troubleshooting

| Problem | Fix |
|---|---|
| Run buttons are grey | The tab is not connected. Open the connected tab first |
| `Can't connect to MySQL server` | Start the MySQL80 service |
| `Access denied` | Wrong root password |
| Errors on `WITH RECURSIVE` or `CHECK` | Upgrade to MySQL 8.0.19 or newer |
| Reports show old numbers after new sales | Run `sp_refresh_summary` for that month |

## Possible extensions

- Add a date dimension table and rewrite the reports as a star schema.
- Add product-level targets and regional budgets.
- Connect Power BI or Tableau to `vw_sales_fact` and `monthly_branch_summary`.

## Author

*Your name* · *your contact or portfolio link*
