---
name: qlik-performance-check
description: Check Qlik query performance on its warehouses - spilling, partition pruning, warehouse cache hit rate, queuing, cold starts (provisioning), slow or recurring query patterns - and validate whether a proposed cost cut (lower auto-suspend, smaller size, consolidating warehouses) would hurt performance. Use for "are Qlik queries slow", "is the warehouse undersized", "would this change hurt performance", "impact on other workloads". Adapted from the Cortex Code workload-performance-analysis skill.
---

# Qlik performance check

Method adapted from workload-performance-analysis (spilling, pruning, cache, queuing, recurring patterns, speed-vs-cost), scoped to Qlik queries. Use the qlik_performance verified query first (per warehouse), then qlik_recurring_patterns for detail.

## Signals and thresholds
| Signal | Metric | Flag when |
|---|---|---|
| Remote spilling | qlik_remote_spill_gb, qlik_spilling_queries | any remote spill: memory pressure, warehouse too small for those queries |
| Local spilling | qlik_local_spill_gb | large and recurring on the same pattern |
| Cache | qlik_cache_hit_pct (byte-weighted) | < 50% = low cache use |
| Pruning | qlik_partitions_scanned_pct | > 80% on patterns scanning large tables = poor pruning (normal for full loads and small tables) |
| Queuing | qlik_queued_pct_of_elapsed | > 10% |
| Cold starts | qlik_queued_provisioning_s | grows when auto-suspend is lowered |
| Contention | non_qlik_queued_s, peak_queued_load, qlik_execution_share | non-Qlik queries queue on a warehouse Qlik uses |
| Failures | failed_query_pct | > 5% |

## Validating a cost cut (speed vs cost)
- Lower auto-suspend: safe when cache hit is low (< 50%) or Qlik runs in short bursts; if cache hit is high (> 80%), say a shorter suspend will drop the cache between bursts, so the first queries after resume read from storage and run longer, while idle credits fall. Mention the added cold starts (qlik_queued_provisioning_s).
- Downsize: not possible below X-Small; never propose it with any remote spilling or queuing > 10%.
- Consolidation: safe only if the combined avg_running_load stays < 1 and neither warehouse shows queuing > 10% or remote spilling; otherwise expect queuing for the merged workload.
- Upsize: only for consistent remote spilling or queuing; state that it raises the credit rate per hour.

## Output
A table per warehouse with the signals above and a verdict per proposed change: "safe", "safe with trade-off" (name it) or "would hurt" (name the metric). Pruning and clustering changes are Qlik target-table design topics; mention them only when a pattern clearly scans large tables.
