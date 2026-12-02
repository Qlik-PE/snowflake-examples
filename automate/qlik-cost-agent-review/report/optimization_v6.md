QLIK_COST_AGENT optimization review - 2026-12-02 17:31 UTC

Combined, the four auto-suspend changes would have saved an estimated **68.40 credits ($179.42)** over the 45-day window, before the cost of extra resumes. To get that saving on the Replicate warehouses, you'll also need to batch Replicate's applies. Cost is rising fast: since Qlik Replicate first appeared on 2026-11-23, LOAD_WH billed 44.56 credits in the last 7 days against 21.05 the week before (+112%).

**Baseline for the warehouses Qlik uses (45-day window)**

| Warehouse | Size / suspend | Billed (credits / USD) | Idle % | Qlik share of attributed | Qlik allocated USD | Last 7d vs prev 7d (credits) |
|---|---|---|---|---|---|---|
| LOAD_WH | Small / 300 s | 71.75 / $188.22 | 85.7% | 99.9% | $187.86 | 44.56 vs 21.05 |
| COMPUTE | X-Small / 300 s | 59.56 / $156.24 | 95.0% | 83.6% | $103.04 | 26.93 vs 21.63 |
| AGENTS_WH | X-Small / 300 s | 52.11 / $136.69 | 94.0% | 80.7% | $101.16 | 25.63 vs 20.86 |
| DEMO_WH | X-Small / 300 s | 12.76 / $33.47 | 96.3% | 9.6% | $2.93 | — |

- **Who runs what:**
  - Qlik Replicate runs as the user SERVICE_CANJOS with the role QLIK_DATA_INTEGRATION_ROLE. It started on 2026-11-23 and has only **6 active days**, so the data is too short for monthly figures on anything that depends on Replicate.
  - Qlik Talend Cloud runs as PRESALES_DEMO with SYSADMIN on LOAD_WH and was active on all 45 days.
  - Qlik Analytics runs as SVC_QLIK_DOVETAIL on DEMO_WH.

**Recommendations (largest saving first; these are proposals only, nothing has been changed)**

1. **Lower auto-suspend on LOAD_WH**
   - **Current → proposed:** 300 s → 60 s.
   - **SQL:** `ALTER WAREHOUSE LOAD_WH SET AUTO_SUSPEND = 60;`
   - **Estimated saving:** 21.06 credits ($55.25) over the window, of which $54.97 is Qlik's part. This is simulated from the real gaps between queries.
   - **Assumption:** the saving only happens if Replicate's applies are batched (#5). Today the median gap between applies is 8 s.
   - **Risk:** 516 extra resumes. The cache hit rate is 58.2%, so some of that cache would be lost.

2. **Lower auto-suspend on COMPUTE**
   - **Current → proposed:** 300 s → 60 s.
   - **SQL:** `ALTER WAREHOUSE COMPUTE SET AUTO_SUSPEND = 60;`
   - **Estimated saving:** 21.03 credits ($55.17), of which $30.45 is Qlik's part.
   - **Risk:** 532 extra resumes. This one is the riskiest of the four: Qlik's cache hit rate here is 98.9%, and repeated reads would get slower after each resume.

3. **Lower auto-suspend on AGENTS_WH and DEMO_WH**
   - **Current → proposed:** 300 s → 60 s on both.
   - **SQL:** `ALTER WAREHOUSE AGENTS_WH SET AUTO_SUSPEND = 60;` and `ALTER WAREHOUSE DEMO_WH SET AUTO_SUSPEND = 60;`
   - **Estimated saving:** AGENTS_WH 17.14 credits ($44.96, Qlik part $29.80). DEMO_WH 9.17 credits ($24.04, Qlik part $2.16).
   - **Risk:** 515 and 21 extra resumes. AGENTS_WH has a 98.9% Qlik cache hit rate, so the same cache risk as COMPUTE applies.

4. **Downsize LOAD_WH**
   - **Current → proposed:** Small → X-Small. Please confirm with the owner why it was made Small first.
   - **SQL:** `ALTER WAREHOUSE LOAD_WH SET WAREHOUSE_SIZE = 'XSMALL';`
   - **Estimated saving:** about half the credit rate. It overlaps with #1, so don't add the two together.
   - **Evidence:** Qlik queries spilled 0 GB to remote storage and spent 0.8% of their elapsed time queued.
   - **Risk:** full loads may take longer, so watch local spilling.

5. **Tune Replicate's applies (Qlik console, Snowflake target endpoint/task settings)**
   - **Current → proposed:**
     - Batching: the median gap between applies is 8 s on LOAD_WH and 31 s on AGENTS_WH and COMPUTE. In Change Processing Tuning, set "Longer than" to at least 60–120 s and "But less than" to about 300 s, so the warehouses can actually suspend.
     - SQL MERGE: Replicate runs separate INSERT/UPDATE/DELETE statements and no MERGE on all three warehouses (LOAD_WH: 2,349 updates, 1,318 inserts, 318 deletes). Turn on "Apply changes using SQL MERGE".
     - File size: Replicate uploads 10.96 files per COPY on LOAD_WH. Raise "Max file size" on the Snowflake endpoint.
   - **Estimated saving:** this is what makes the savings in #1–#3 possible; it saves little on its own.
   - **Risk:** changes reach Snowflake up to the new batch interval later.

6. **Consolidate Replicate onto one warehouse**
   - **Current → proposed:** the same Replicate user (SERVICE_CANJOS) runs the same apply pattern on both AGENTS_WH and COMPUTE (1,307 applies each in the last 7 days). That may be a duplicate task, so please confirm. Change the warehouse in the Replicate endpoint so this work moves to LOAD_WH.
   - **Estimated saving:** up to AGENTS_WH's Qlik idle cost of $94.55. This replaces #3 for AGENTS_WH; don't count both.
   - **Risk:** more load on LOAD_WH, where Qlik queries currently spend 0.8% of their elapsed time queued.

7. **Fix failing Qlik Analytics queries**
   - **Current:** 154 of 1,922 queries failed (8.0%) for SVC_QLIK_DOVETAIL on DEMO_WH.
   - **Proposed:** review the failing loads in the Qlik Sense app.
   - **Estimated saving:** small. Failed queries still use credits, and the failures may mean broken loads.

8. **Add guardrails (no direct saving)**
   - **Current:** none of these warehouses has a resource monitor or tags, and the statement timeout is the default 172,800 s (48 h).
   - **Proposed:** a notify-only resource monitor sized at 1.2 × the 30-day run rate. For LOAD_WH that is 1.2 × 190.96 credits:
     ```sql
     CREATE RESOURCE MONITOR LOAD_WH_RM WITH CREDIT_QUOTA = 230 TRIGGERS ON 80 PERCENT DO NOTIFY ON 100 PERCENT DO NOTIFY;
     ALTER WAREHOUSE LOAD_WH SET RESOURCE_MONITOR = LOAD_WH_RM;
     ALTER WAREHOUSE LOAD_WH SET STATEMENT_TIMEOUT_IN_SECONDS = 7200;
     ```
   - **Risk:** a 2 h timeout could stop a long Replicate full load. Adjust it to fit your longest load.

**Out of scope (no Qlik cost):** OUADIE_WH, BEAVERBENCH, LAB_DEV_WH, SNOWTESTMD, CORTEX_ANALYST_WH. CORTEX runs 380 Replicate metadata statements but has $0 Qlik cost.

**Data window:** 2026-10-18 to 2026-12-02, with settings captured on 2026-12-02. ACCOUNT_USAGE data can lag by up to about 3 h. Replicate has only 6 days of history, so its savings are totals for the window, not monthly figures. The 45-day totals also understate the current cost: the last week's rate is 190.96 credits per 30 days on LOAD_WH alone.