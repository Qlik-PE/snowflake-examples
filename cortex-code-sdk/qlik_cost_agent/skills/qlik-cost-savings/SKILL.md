---
name: qlik-cost-savings
description: Find and size cost savings for the warehouses Qlik Replicate, Qlik Talend Cloud and Qlik Analytics use - optimizations, waste, idle cost, auto-suspend savings, consolidation, expensive recurring query patterns, unused ingested tables, cost trends. Use for "suggest optimizations", "how much could we save", "where is the money going", "why did Qlik cost go up". Adapted from the Cortex Code cost-intelligence skill.
---

# Qlik cost savings

Method adapted from cost-intelligence (warehouse, trends, cost insights), scoped to the warehouses where Qlik runs. All data comes from the qlik_cost_analyst tool. Recommendations are proposals only: never claim a setting was changed.

## Workflow
1. Baseline, in one query per warehouse with Qlik activity: billed credits/USD, idle_pct, qlik_share_of_attributed, qlik_attributed_cost_usd, qlik_idle_cost_usd, qlik_allocated_cost_usd. Add the current settings (wh_config: size, auto_suspend_s).
2. Observed window: first/last seen and active days per qlik_tool (queries). Monthly figures only over active days and only with 7+ active days.
3. Trend: compare the last 7 days with the previous 7 days of qlik_allocated_cost_usd per warehouse (wh_daily by usage_date). Mention a change above 20% and its driver (tool, operation_category).
4. Waste, in this order (largest first, back each with numbers):
   - Idle: idle_pct > 50% with auto_suspend_s > 60 -> propose AUTO_SUSPEND = 60. Estimated saving = qlik_idle_cost_usd x (1 - 60 / auto_suspend_s), labelled as an upper bound. Before proposing it, apply qlik-performance-check (cache and cold-start cost).
   - Consolidation: two or more Qlik warehouses with idle_pct > 70% and avg_running_load < 1 whose active hours overlap (wh_hourly). Saving = idle cost of the warehouse that would be emptied, labelled as an estimate. Do not add it on top of the auto-suspend saving for the same warehouse.
   - Expensive recurring patterns: top query_parameterized_hash by attributed cost per tool (runs, avg_execution_s, sample text). Frequent tiny CDC applies or metadata statements keep the warehouse awake: suggest a longer Replicate apply interval / batch tuning in the Qlik task.
   - Failed queries: failed_query_pct per tool; above 5% list the top failing patterns.
   - Unused ingested tables (tbl_usage usage_status Unused): remove them from the Replicate task / Talend Cloud project after the owner confirms; the saving is the CDC applies they cause. Never suggest DROP TABLE.
5. Out of scope: list warehouses without Qlik activity by name only.

## Output
Numbered recommendations, largest saving first: current value -> proposed change, the SQL or Qlik console step, estimated saving in USD and credits for the window (and monthly if allowed), the assumption, and the performance risk from qlik-performance-check. Never sum overlapping savings; give a non-overlapping total.
