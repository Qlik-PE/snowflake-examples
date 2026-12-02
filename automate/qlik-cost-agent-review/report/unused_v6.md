QLIK_COST_AGENT unused ingested tables - 2026-12-02 17:32 UTC

**Mostly no: of the 95 business tables Qlik Replicate and Qlik Talend Cloud ingest, 5 are used (all Talend Cloud), none are referenced only, and 90 are unused.**

| Tool | Used (read) | Referenced only | Unused | Total |
|---|---|---|---|---|
| Qlik Replicate | 0 | 0 | 49 | 49 |
| Qlik Talend Cloud | 5 | 0 | 41 | 46 |
| **Overall** | **5** | **0** | **90** | **95** |

These counts come straight from the qlik_tables_used verified query. That query returns no "Referenced only" rows, so those cells are 0.

- **Replicate:** none of the 49 tables has a downstream object or a read.
- **Talend Cloud:** the 41 unused tables have 130 downstream objects between them. All of them are Talend Cloud's own pipeline views; none are outside the Qlik pipeline. The 5 used tables had 32 read queries, and the last read was on 2026-11-11.
- **Size:** about 0.0008 GB for Replicate and about 0.0005 GB for Talend Cloud, so storage savings would be negligible. The real gain is less work for the pipeline (fewer loads, change applies and MERGE statements).

**Unused tables by tool and database.schema**

| Tool | database.schema | Tables | Table names | Rows | Size (MB) | Last Qlik write |
|---|---|---|---|---|---|---|
| Qlik Replicate | CORTEXSDKTESTING.CORTEX1 | 7 | COUNTRIES, DEPARTMENTS, EMPLOYEES, JOBS, JOB_HISTORY, LOCATIONS, REGIONS | 216 | 0.01 | 2026-12-02 |
| Qlik Replicate | CORTEXSDKTESTING.CORTEX2 | 7 | COUNTRIES, DEPARTMENTS, EMPLOYEES, JOBS, JOB_HISTORY, LOCATIONS, REGIONS | 216 | 0.01 | 2026-12-02 |
| Qlik Replicate | CORTEXSDKTESTING.HR | 7 | COUNTRIES, DEPARTMENTS, EMPLOYEES, JOBS, JOB_HISTORY, LOCATIONS, REGIONS | 516 | 0.02 | 2026-11-24 |
| Qlik Replicate | CORTEXSDKTESTING.dbo | 13 | Categories, CustomerCustomerDemo, CustomerDemographics, Customers, EmployeeTerritories, Employees, Order Details, Orders, Products, Region, Shippers, Suppliers, Territories | 3,308 | 0.16 | 2026-12-02 |
| Qlik Replicate | CORTEXSDKTESTING.public | 15 | actor, address, category, city, country, customer, film, film_actor, film_category, inventory, language, payment, rental, staff, store | 44,822 | 0.58 | 2026-12-02 |
| Qlik Talend Cloud | WORKSHOPDB.datamart__internal | 5 | DimCustomers__t, DimEmployees__t, DimProducts__t, DimSuppliers__t, FactOrders__t | 2,542 | 0.13 | 2026-12-02 |
| Qlik Talend Cloud | WORKSHOPDB.storage__internal | 18 | Categories__ct, Categories__current, Categories__prior, Customers__ct, Customers__current, Customers__prior, Employees__ct, Employees__current, Employees__prior, Orders__ct, Orders__current, Orders__prior, Products__ct, Products__current, Products__prior, Suppliers__ct, Suppliers__current, Suppliers__prior | 2,542 | 0.12 | 2026-12-02 |
| Qlik Talend Cloud | WORKSHOPDB_SHARED.storage__internal | 18 | Same 18 tables as WORKSHOPDB.storage__internal | 2,542 | 0.12 | 2026-12-02 |

**Used tables and who reads them**
All 5 are Talend Cloud tables in WORKSHOPDB_SHARED.datamart__internal: DimCustomers__t, DimSuppliers__t, DimProducts__t, DimEmployees__t and FactOrders__t. They are read only through their data mart views in WORKSHOPDB_SHARED.datamart, by the user PRESALES_DEMO with role PUBLIC (reader tool "Other", not Qlik Analytics):

| View read | Read queries |
|---|---|
| DimCustomers | 9 |
| DimSuppliers | 6 |
| DimProducts | 6 |
| DimEmployees | 6 |
| FactOrders | 5 |

All reads are from 2026-11-11. The same five data mart tables in WORKSHOPDB (not _SHARED) have no reads at all.

**Recommendations (proposals only; confirm with each table's owner first, and do not use DROP TABLE)**
1. **Replicate, CORTEXSDKTESTING.CORTEX1, CORTEX2 and HR (21 tables).** Today these three schemas get the same 7 HR tables, and CORTEX1 and CORTEX2 were still being written on 2026-12-02. Change: once the owner confirms, remove these tables from the Replicate task's Table Selection, or stop the task if the whole target is unused. Estimated saving: fewer full loads and change applies on those tables. I didn't size it in credits, and the data volume is tiny.
2. **Replicate, CORTEXSDKTESTING.dbo (13 tables) and public (15 tables).** Today they are written daily with no reads. Change: once the owner confirms, remove them from the task's Table Selection. Estimated saving: less change-apply work in proportion to these tables, not sized.
3. **Talend Cloud, WORKSHOPDB storage and data mart (23 tables).** This copy of the pipeline is a duplicate of WORKSHOPDB_SHARED, and only the _SHARED data mart is read. Change: once the owner confirms, remove the WORKSHOPDB storage and data mart tasks from the Talend Cloud project, or pause their schedules. Estimated saving: about half of this project's MERGE activity, assuming both copies do similar work.
4. **Talend Cloud, WORKSHOPDB_SHARED.storage__internal (18 tables).** Keep these. Their reads show up as 0 because the data mart tasks read them inside the pipeline, which doesn't count, and the used data mart tables depend on them.

The data covers 2026-10-18 to 2026-12-02 (45 days, refreshed on 2026-12-02; source usage data can lag by up to about 3 hours). Reads are detected by finding schema-qualified table names in query text. That means dynamic SQL, extracts held outside Snowflake and data shares are not detected. "Unused" means no evidence of use in 45 days, not proof that nobody needs the table.