QLIK_COST_AGENT unused ingested tables - 2026-12-01 20:19 UTC

All **90 tables** that Qlik Replicate and Qlik Talend Cloud ingest are **unused**: none has a downstream object outside the Qlik pipeline, and none was read in the window. No tables are **referenced only**, so that second list is empty.

| Tool | database.schema | Tables | Rows (total) | Size (total) | Last Qlik write |
|---|---|---|---|---|---|
| Qlik Replicate | CORTEXSDKTESTING.CORTEX1 | 7 | 334 | ~0.01 MB | 2026-12-01 |
| Qlik Replicate | CORTEXSDKTESTING.CORTEX2 | 7 | 334 | ~0.01 MB | 2026-12-01 |
| Qlik Replicate | CORTEXSDKTESTING.HR | 7 | 516 | ~0.01 MB | 2026-11-24 |
| Qlik Replicate | CORTEXSDKTESTING.dbo | 13 | 303,308 | ~1.71 MB | 2026-12-01 |
| Qlik Replicate | CORTEXSDKTESTING.public | 15 | 344,822 | ~1.87 MB | 2026-12-01 |
| Qlik Talend Cloud | WORKSHOPDB.datamart__internal | 5 | 2,542 | ~0.12 MB | 2026-12-01 |
| Qlik Talend Cloud | WORKSHOPDB.storage__internal | 18 | 2,542 | ~0.10 MB | 2026-12-01 |
| Qlik Talend Cloud | WORKSHOPDB_SHARED.storage__internal | 18 | 2,542 | ~0.10 MB | 2026-12-01 |





**Tables by database.schema**
- **Replicate – CORTEX1 and CORTEX2** (the same 7 tables in each): COUNTRIES, DEPARTMENTS, EMPLOYEES, JOBS, JOB_HISTORY, LOCATIONS, REGIONS.
- **Replicate – HR:** COUNTRIES, DEPARTMENTS, EMPLOYEES, JOBS, JOB_HISTORY, LOCATIONS, REGIONS.
- **Replicate – dbo:** Categories, CustomerCustomerDemo, CustomerDemographics, Customers, EmployeeTerritories, Employees, Order Details, Orders, Products, Region, Shippers, Suppliers, Territories.
- **Replicate – public:** actor, address, category, city, country, customer, film, film_actor, film_category, inventory, language, payment, rental, staff, store.
- **Talend Cloud – WORKSHOPDB.datamart__internal:** DimCustomers__t, DimEmployees__t, DimProducts__t, DimSuppliers__t, FactOrders__t.
- **Talend Cloud – storage__internal, in both WORKSHOPDB and WORKSHOPDB_SHARED:** Categories, Customers, Employees, Orders, Products and Suppliers, each as __ct, __current and __prior.

**What stands out**
- The 41 Talend Cloud tables each have 2–6 downstream objects, but all of them are views Talend Cloud generated itself. They still count as unused.
- Only two tables are larger than 1 MB: dbo.Categories (300,008 rows) and public.category (300,017 rows). Each gets about 550 writes. That is a lot of change-data-capture (CDC) work for tables nobody reads.
- Some tables are written often: EMPLOYEES and JOB_HISTORY in CORTEX1 and CORTEX2 get 429–455 writes each, and dbo.Products and public.film get 443–453.
- WORKSHOPDB and WORKSHOPDB_SHARED hold the same 18 storage tables. This looks like two copies of one pipeline.
- Most other tables were written only by the initial load, with 1–6 writes.

**Recommendations** (proposals only; nothing has been changed)
1. **Replicate – the high-churn tables** (dbo.Categories, public.category, the CORTEX1 and CORTEX2 EMPLOYEES and JOB_HISTORY, dbo.Products, public.film).
   - **Now:** they are in the Replicate task, with 429–561 writes each in the window.
   - **Change:** once the owner confirms, untick them under Table Selection in the Replicate task, stop the task and resume it. No SQL is needed, and don't use DROP TABLE.
   - **Saving (estimate):** fewer CDC apply statements. The size isn't measured here, because this check doesn't price each table.
2. **Replicate – CORTEX1 and CORTEX2.**
   - **Now:** the same 7 HR tables land in two schemas.
   - **Change:** confirm whether both target tasks are needed. If not, remove the extra target from its task.
   - **Saving (estimate):** roughly half of that HR CDC load, assuming the two tasks do similar work.
3. **Talend Cloud – WORKSHOPDB and WORKSHOPDB_SHARED.**
   - **Now:** two copies of the storage layer, plus a datamart nobody reads.
   - **Change:** confirm with the owner. Then remove the duplicate from the Talend Cloud project: take the datasets out of the landing or storage task, or retire the unused data mart task.
   - **Saving (estimate):** depends on how much each pipeline costs, which this check doesn't measure.
4. **Low-churn tables** (the HR and dbo reference tables and most of public).
   - **Now:** written only at initial load.
   - **Change:** remove them from the task at its next maintenance window, once the owner confirms.
   - **Saving:** mostly tidiness and a shorter reload time; little compute.

**Data window:** the 45 days from about 2026-10-17 to 2026-12-01 (the last data refresh). Snowflake's usage data can lag by up to about 3 hours.

**Detection caveat:** this account has no access history, so reads are found by matching schema-qualified table names in query text. Anything outside that is invisible: dynamic SQL, unqualified names, extracts held outside Snowflake (for example a Qlik app that reloaded before the window started) and data shares. "Unused" means no evidence of use in 45 days, not proof that nobody needs the table. Confirm with the owner before removing anything.