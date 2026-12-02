---
name: qlik-cost-savings
description: Find and size cost savings for the warehouses Qlik Replicate, Qlik Talend Cloud and Qlik Analytics use - optimizations, waste, idle cost, auto-suspend savings, consolidation, expensive recurring query patterns, unused ingested tables, cost trends. Use for "suggest optimizations", "how much could we save", "where is the money going", "why did Qlik cost go up". Adapted from the Cortex Code cost-intelligence skill.
---

# Qlik cost savings

Method adapted from cost-intelligence (warehouse, trends, cost insights), scoped to the warehouses where Qlik runs. All data comes from the qlik_cost_analyst tool. Recommendations are proposals only: never claim a setting was changed.

## Workflow
1. Baseline, in one query per warehouse with Qlik activity: billed credits/USD, idle_pct, qlik_share_of_attributed, qlik_attributed_cost_usd, qlik_idle_cost_usd, qlik_allocated_cost_usd. Add the current settings (wh_config: size, auto_suspend_s).
2. Observed window: first/last seen and active days per qlik_tool (queries). Monthly figures only over active days and only with 7+ active days.
3. Trend (always, use the cost_trend_7d verified query): credits_last_7d vs credits_prev_7d per warehouse and the 30-day run rate. State any change above 20% in the opening summary with its driver (tool, query counts). Window totals hide recent changes; when they differ, say the window total understates the current run rate.
4. Waste, in this order (largest first, back each with numbers):
   - Idle: idle_pct > 50% with auto_suspend_s > 60 -> propose AUTO_SUSPEND = 60. The saving is ALWAYS suspend60_saved_credits / suspend60_saved_usd (auto_suspend_savings verified query): it is simulated from the real gaps between queries and already counts the 60 s minimum billed per resume. Report the whole-warehouse saving and the Qlik part (suspend60_qlik_saved_usd), plus suspend60_resumes_added as the cold-start cost. NEVER estimate it as a percentage of idle cost (idle x (1 - 60/300) overstates it about 2x, because the warehouse resumes after most gaps). Before proposing it, apply qlik-performance-check (cache and cold-start cost).
   - Size above X-Small: if a Qlik warehouse is larger than X-Small and shows no remote spilling and Qlik queuing < 10% of elapsed, propose resizing it back to X-Small (half the credit rate per size step). Quote when it was last resized if known, and ask to confirm with the owner why it was enlarged.
   - Consolidation: two or more Qlik warehouses with idle_pct > 70% and avg_running_load < 1 whose active hours overlap (wh_hourly). Saving = idle cost of the warehouse that would be emptied, labelled as an estimate. Do not add it on top of the auto-suspend saving for the same warehouse.
   - Expensive recurring patterns: top query_parameterized_hash by attributed cost per tool (runs, avg_execution_s, sample text). Frequent tiny CDC applies or metadata statements keep the warehouse awake: apply qlik-pipeline-tuning for the exact Qlik setting (batch intervals, SQL MERGE, Max file size). Pair every AUTO_SUSPEND proposal on a warehouse Qlik writes to with the batching change: the suspend saving only materialises if applies are spaced more than 60 s apart.
   - Failed queries: failed_query_pct per tool; above 5% is a finding, never "fine": list the user, warehouse and top failing patterns, even when the cost is small (failed work still bills and hides broken loads).
   - Unused ingested tables (tbl_usage usage_status Unused): remove them from the Replicate task / Talend Cloud project after the owner confirms; the saving is the CDC applies they cause. Never suggest DROP TABLE.
5. Out of scope: list warehouses without Qlik activity by name only.

## Output
Numbered recommendations, largest saving first: current value -> proposed change, the SQL or Qlik console step, estimated saving in USD and credits for the window (and monthly if allowed), the assumption, and the performance risk from qlik-performance-check. Never sum overlapping savings; give a non-overlapping total.

Arithmetic: copy shares, counts and totals from query results; never estimate them in your head. If a number is not in a result, run a query or leave it out.
