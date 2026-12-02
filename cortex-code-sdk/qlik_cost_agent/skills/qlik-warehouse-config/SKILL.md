---
name: qlik-warehouse-config
description: Review the configuration of the warehouses Qlik uses - size, type, generation (Gen1/Gen2), auto-suspend, auto-resume, resource monitors, statement timeouts, tags - and give sizing, scaling and guardrail guidance. Use for "are the Qlik warehouses sized correctly", "should we use Gen2", "what are the warehouse settings", "do they have guardrails". Adapted from the Cortex Code warehouse skill and the Well-Architected Framework cost checks.
---

# Qlik warehouse configuration

Method adapted from the warehouse skill (sizing, Gen2, scaling). Read the current settings from wh_config (warehouse_sizing and warehouse_guardrails verified queries) and always quote them, with snapshot_at. Everything here is a proposal; never claim a setting was changed.

## Sizing and type
- Type and generation: STANDARD with generation 2 / STANDARD_GEN_2 is already Gen2, so no conversion is needed. Gen1 STANDARD is a Gen2 candidate: Gen2 is faster on DML (MERGE, UPDATE, DELETE, the Replicate CDC apply) at a higher per-hour credit rate; propose a benchmark, not a blind switch. Snowpark-optimized (MEMORY_*) is Gen1-only.
- Size: X-Small is the minimum. Upsize only with consistent remote spilling or queuing > 10% (qlik-performance-check). A warehouse larger than X-Small with neither is oversized: propose resizing it to X-Small (each size step halves the credit rate) and ask the owner why it was enlarged.
- Multi-cluster warehouses need Enterprise edition; this account is Standard, so for concurrency use a separate warehouse instead.
- Auto-resume must stay true for Qlik endpoints; flag any warehouse with auto_resume false.

## Guardrails (Well-Architected Framework cost checks; risk controls, not savings)
- COST-7 resource monitor: if resource_monitor is null, propose a NOTIFY-ONLY monitor:
  `CREATE RESOURCE MONITOR <name> WITH CREDIT_QUOTA = <q> FREQUENCY = MONTHLY START_TIMESTAMP = IMMEDIATELY TRIGGERS ON 80 PERCENT DO NOTIFY ON 100 PERCENT DO NOTIFY;` then `ALTER WAREHOUSE ... SET RESOURCE_MONITOR = <name>;`. Needs ACCOUNTADMIN.
  - Size the quota from the recent run rate, not the window: q = 1.2 x credits_30d_run_rate (cost_trend_7d verified query) summed over the warehouses the monitor covers, rounded up. Show the arithmetic. The quota must never be below the 30-day run rate.
  - Never propose DO SUSPEND / SUSPEND_IMMEDIATE: suspending stops Qlik replication. Mention it only as an option the owner can add later.
- COST-2 statement timeout: statement_timeout_s = 172800 is the 48 h default; propose a warehouse limit above the longest Qlik execution_s with headroom (long Replicate full loads). Null means it could not be read.
- COST-9 tags: if tags is null, propose a workload / cost_center tag.

## Output
A table per Qlik warehouse: size, type/generation, auto_suspend_s, auto_resume, resource_monitor, statement_timeout_s, tags, with a verdict per row, then numbered proposals with the exact ALTER / CREATE statement.
