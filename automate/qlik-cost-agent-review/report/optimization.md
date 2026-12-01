QLIK_COST_AGENT optimization review - 2026-12-01 20:08 UTC

I found about **$194.00 (72.49 credits)** of possible savings over the 45-day window, nearly all of it idle time on four warehouses. Every warehouse Qlik uses is set to suspend after 300 s, while 95–98% of what they bill is spent idle.

**Baseline (window totals)**

| Warehouse | Size / Gen | Auto-suspend | Billed | Idle % | Qlik share of attributed | Qlik allocated cost | Qlik idle cost | Qlik cache hit |
|---|---|---|---|---|---|---|---|---|
| LOAD_WH | Small / Gen2 | 300 s | $122.44 (45.75 cr) | 95.0% | 99.4% | $122.07 | $116.01 (43.35 cr) | 88.8% |
| COMPUTE | X-Small / Gen2 | 300 s | $126.09 (47.12 cr) | 98.3% | 39.4% | $62.45 | $61.62 (23.02 cr) | 99.2% |
| AGENTS_WH | X-Small / Gen2 | 300 s | $106.15 (39.66 cr) | 97.8% | 37.9% | $62.89 | $62.00 (23.17 cr) | 98.5% |
| DEMO_WH | X-Small / Gen2 | 300 s | $34.75 (12.98 cr) | 96.3% | 9.5% | $2.99 | $2.87 (1.07 cr) | 28.4% |

- **Performance:** no Qlik queries spilled to remote storage and none queued for lack of capacity. Average running load is under 0.5 on every warehouse.
- **Qlik Replicate** ran on only 5 days, so I haven't given monthly figures for any saving that depends on it.

**Recommendations**

1. **Shorten auto-suspend on LOAD_WH, COMPUTE, AGENTS_WH and DEMO_WH**
   - **Current → proposed:** 300 s → 60 s.
   - **SQL:** `ALTER WAREHOUSE LOAD_WH SET AUTO_SUSPEND = 60;` and the same for COMPUTE, AGENTS_WH and DEMO_WH.
   - **Estimated saving (upper bound):** Qlik idle cost × 80%.
     - LOAD_WH: $92.81 (34.68 cr)
     - COMPUTE: $49.29 (18.42 cr)
     - AGENTS_WH: $49.60 (18.53 cr)
     - DEMO_WH: $2.30 (0.86 cr)
     - Total: **$194.00 (72.49 cr)**
   - **Assumption:** idle time shrinks in proportion to the suspend setting. Non-Qlik idle time on COMPUTE and AGENTS_WH would also drop, but isn't counted here.
   - **Performance risk:** safe for DEMO_WH. For the other three, the trade-off is losing the cache. Qlik reads 89–99% of its data from cache there, so the first queries after each resume will read from storage and run longer. You'd also get more resume waits, which today total only 12–358 s per warehouse.
   - **Lower-risk alternative:** set 120 s on COMPUTE and AGENTS_WH. That saves about 60% instead of 80% (about $74.17 combined).

2. **Run Qlik Replicate on one warehouse (alternative to #1 for COMPUTE and AGENTS_WH, not in addition)**
   - **Current:** service user SERVICE_CANJOS, with role QLIK_DATA_INTEGRATION_ROLE, runs Replicate on AGENTS_WH, COMPUTE, CORTEX and LOAD_WH.
   - **Proposed:** in the Qlik Replicate console, set the warehouse to LOAD_WH in the Snowflake target endpoint (*Endpoint → Advanced/Warehouse*).
   - **Estimated saving:** up to the Qlik idle cost of COMPUTE and AGENTS_WH, **$123.61 (46.19 cr)**. This overlaps with #1, so don't add the two. It's an upper bound because both warehouses also run other workloads (about 61% of their attributed credits) and will keep some idle time.
   - **Performance risk:** safe. Combined load stays well under 1 and none of the warehouses has queuing or remote spilling.

3. **Fix failing Qlik Analytics queries**
   - **Current:** 7.9% of 1,950 queries fail, above the 5% threshold. They come from SVC_QLIK_DOVETAIL and PRESALES_DEMO on DEMO_WH and LOAD_WH.
   - **Proposed:** in the Qlik Sense data connections and apps, review the failing loads.
   - **Saving:** small, since Qlik Analytics costs $0.13 (0.05 cr) in total. The point is to stop credits being spent on failed work.
   - **Performance risk:** none.

4. **Add guardrails (no direct saving; caps future overspend)**
   - **Current:** none of these warehouses has a resource monitor or tags. AGENTS_WH has no statement timeout set, so the 48 h default applies.
   - **Proposed SQL:**
     - `CREATE RESOURCE MONITOR QLIK_RM WITH CREDIT_QUOTA = 60 FREQUENCY = MONTHLY START_TIMESTAMP = IMMEDIATELY TRIGGERS ON 80 PERCENT DO NOTIFY ON 100 PERCENT DO SUSPEND;`
     - `ALTER WAREHOUSE LOAD_WH SET RESOURCE_MONITOR = QLIK_RM;`
     - `ALTER WAREHOUSE AGENTS_WH SET STATEMENT_TIMEOUT_IN_SECONDS = 3600;`
     - Tag the warehouses (for example `cost_center = 'qlik'`) so costs can be traced to Qlik.
   - **Assumption:** the quota assumes LOAD_WH's current rate of about 30 credits a month.
   - **Performance risk:** a quota that's too low would suspend Qlik loads. Set it to notify first.

**Not worth changing**
- **Warehouse size:** no Qlik queries spill to remote storage, there's no queuing, and all are already X-Small or Small Gen2.
- **Cloud services:** the account uses 1.0% of compute, against a 10% free allowance, and only $2.53 (0.94 cr) was billed. Qlik metadata statements (5,009 on LOAD_WH, 0.95 cr) aren't worth tuning.
- **Out of scope:** LAB_DEV_WH has no Qlik activity. CORTEX had Replicate queries but no Qlik credits.

**Data window:** 2026-10-17 to 2026-12-01 (45 days). Active days per tool: Talend Cloud 45, Qlik Analytics 15, Replicate 5. All savings are window totals and estimates, not observed results. I haven't projected them to a month because Replicate's 5 days are too short. No settings have been changed.