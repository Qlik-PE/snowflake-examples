---
name: qlik-pipeline-tuning
description: Tune Qlik Replicate and Qlik Talend Cloud for Snowflake cost using Qlik's documented best practices - change-apply batching (Change Processing Tuning "Longer than" / "But less than"), Apply changes using SQL MERGE, Max file size on the Snowflake endpoint, applying batches to multiple tables concurrently, Snowpipe Streaming, storage/data mart task schedules, task warehouse, and leftover attrep_changes net-change tables. Use for "is Replicate tuned for Snowflake", "why does the warehouse never suspend", "Replicate / Talend Cloud settings", "how do we batch the applies", "attrep_changes tables", and whenever recommending an auto-suspend change for a warehouse Qlik writes to.
---

# Qlik pipeline tuning (Replicate and Talend Cloud on Snowflake)

Maps what Snowflake shows about each Qlik pipeline to the Qlik setting that changes it. Settings live in the Qlik consoles, not in Snowflake: never claim a setting was read or changed. Data comes from the qlik_pipeline_signals and qlik_net_change_tables verified queries (tables pipe_signals and net_change), plus wh_daily for cost.

## Signals and the matching Qlik setting

| Signal (pipe_signals) | Flag when | Qlik setting (where) | Trade-off |
|---|---|---|---|
| median_apply_gap_s_7d (Replicate COPY, Talend Cloud MERGE) | < 60 s AND apply_hours_7d >= 24 (continuous CDC). With fewer active hours it is a scheduled run: the small gaps are statements inside one burst, so do NOT call it frequent; report the schedule instead (apply_bursts_7d runs in apply_hours_7d hours) | Batch tuning, Apply batched changes in intervals: raise **Longer than** (default 1 s) and **But less than** (default 30 s). Replicate: Task Settings > Change Processing > Change Processing Tuning. Talend Cloud: replication task Settings > Change processing tuning. A Qlik engineer suggests 3 / 5 minutes as a starting point (Qlik Support article), not a default. | Changes reach Snowflake later, up to "But less than". |
| separate_dml_no_merge = true with updates + inserts + deletes >= 100 | true | **Apply changes using SQL MERGE** (Change Processing Tuning > Miscellaneous; Snowflake is supported): one statement per table instead of three. Optionally **Optimize inserts**. | With Optimize inserts, insert-only batches can create duplicates; error handling becomes table-level. |
| puts_per_copy | > 2 | **Max file size (MB)** on the Snowflake target endpoint, Advanced tab (default 100 MB; the Qlik engineer suggests 1000 MB or more for CDC). File size isn't visible in Snowflake: say "check the setting". | Bigger files mean larger, less frequent loads. |
| several tables applied per batch | – | **Apply batched changes to multiple tables concurrently** (recommended by Qlik for Snowflake with Batch optimized apply). Not visible in Snowflake: advice only. | Changes error-handling defaults. |
| Talend Cloud MERGE / UPDATE on the same warehouse as other tools | – | Storage, transform and data mart tasks: **schedule** them less often instead of on every landing (task Settings > Scheduling), and set the task or project **Warehouse** (project Settings > Storage task defaults, or task Settings > Warehouse). | Fresher data costs more. |
| Talend Cloud replication with Store changes only | – | **Snowpipe Streaming** loading method: no warehouse is used for the load. Only with Store changes (no Apply changes) and key-pair authentication. | Insert-only; limits listed in Qlik's Snowflake target docs. |
| net_change.is_stale = true | any | Replicate leaves extra **attrep_changes** (Net Changes) tables after recoverable errors in Batch optimized apply; its cleanup doesn't remove them. One per running task (recently changed) is normal. | Report them by database for the task owner to review with the Qlik task stopped. Never propose DROP TABLE or any SQL to remove them. |

## How to use it
1. Run qlik_pipeline_signals. Ignore rows with fewer than 100 apply statements (merges + updates + inserts + deletes + copies) - they are noise.
2. For each flagged signal, give: the measured value, the Qlik setting and its console path, the documented default, the proposed value labelled as a starting point, and the trade-off.
3. Link it to cost: frequent applies are what keep a warehouse running. When proposing AUTO_SUSPEND = 60 (qlik-cost-savings), say that the suspend60_* saving only materialises if applies are spaced further apart than 60 s, so pair it with the batching change. Do not invent a dollar figure for Qlik settings; the simulated auto-suspend saving is the measurable part.
4. Run qlik_net_change_tables and list stale tables grouped by database, with days_since_change and row_count.
5. Copy every count and value from the query results.

## Sources (cite in answers when relevant)
- Qlik Replicate Help, Change Processing Tuning (Batch tuning, SQL MERGE, concurrent tables, Net Changes tables).
- Qlik Replicate Help, Using Snowflake as a target; Snowflake endpoint advanced properties (Max file size).
- Qlik Cloud Help, Replication settings and Snowflake target (Talend Cloud loading method, Snowpipe Streaming limits, default warehouse).
- Qlik Support article "Qlik Replicate Best Practices for Snowflake Cloud Services" (larger batches cut cloud services and warehouse use at the cost of latency).
