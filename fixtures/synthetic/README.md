# Synthetic fixtures

These files are invented for local development and tests. They describe no real business, store,
customer, employee or transaction. Do not replace them with copied business records.

## `sales-export-s01-v1.csv` hand-calculated expectations

Source format `sales_export.v1`, location `S01`, declared coverage `2026-11-02` to `2026-11-07`
(exclusive), with full sales coverage and all returns declared.

| Row | Line | Classification | Reason |
| ---: | --- | --- | --- |
| 2 | D1001/L1 sale USD 1000 | accepted | |
| 3 | D1001/L2 sale USD 2500 | accepted | |
| 4 | R2001/L1 return USD -200 of D1001/L1 | accepted | original is in the same file |
| 5 | D1002/L1 sale USD 1999 | accepted | |
| 6 | D1003/L1 sale CAD 4200 | accepted | second currency, reported separately |
| 7 | D1004/L1 sale USD 750 | accepted | |
| 8 | D1001/L1 repeated, identical | duplicate | |
| 9 | D1005/L1 `gross_inc_tax` | rejected | `incompatible_basis` |
| 10 | R2002/L1 return of unknown D9999/L1 | rejected | `unmapped_original` |

| Business date | USD net (minor) | USD lines | CAD net (minor) | CAD lines | Coverage |
| --- | ---: | ---: | ---: | ---: | --- |
| 2026-11-02 | 3500 | 2 | 0 | 0 | complete |
| 2026-11-03 | 1799 | 2 | 0 | 0 | complete |
| 2026-11-04 | 0 | 0 | 0 | 0 | complete (verified zero) |
| 2026-11-05 | 750 | 1 | 4200 | 1 | complete |
| 2026-11-06 | unknown | 0 | unknown | 0 | missing (two rejected rows) |
| **Accepted facts total** | **6049** | **5** | **4200** | **1** | |

Querying `2026-11-02` through `2026-11-05` yields the exact per-currency totals above. Include November 6
and the period totals are withheld. The November 1–7 query also has unknown values on November 1 and 7.
