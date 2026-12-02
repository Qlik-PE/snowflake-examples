---
name: qlik-snowflake-cost-attribution
description: "Identify Snowflake queries run by Qlik tools (Qlik Replicate, Qlik Talend Cloud pipelines, Qlik Sense/Analytics), attribute warehouse cost to them, investigate Replicate/QTC task behaviour and failures, recommend optimizations, and build/maintain the QLIK_COST_AGENT Cortex Agent. Use when asked: Qlik Replicate cost or usage in Snowflake, which warehouses Qlik uses, Talend Cloud cost, Replicate failed queries, consolidate Qlik warehouses, are Qlik queries impacting the warehouse, build or extend a Qlik cost agent."
---

# Qlik workload cost attribution in Snowflake

Generic method to find Qlik-generated workload in a Snowflake account, cost it correctly (attributed + idle), explain task behaviour, and turn findings into concrete warehouse/task recommendations. The reference implementation is the Cortex Agent `CORTEXSDKTESTING.QLIK_FINOPS.QLIK_COST_AGENT` (definitions in `references/`); it is the focus of this effort, so extend it rather than building parallel objects.

## Inputs
- Connection/role with `SNOWFLAKE.ACCOUNT_USAGE` (ideally also `ORGANIZATION_USAGE`) access.
- Target `<DB>.<SCHEMA>` for views, semantic view and agent (reference: `CORTEXSDKTESTING.QLIK_FINOPS`).
- Analysis window (reference: 45 days).
- Optional focus: a Replicate user, target database or warehouse.

## Workflow

### 1. Profile who talks to Snowflake
Join 30 days of `ACCOUNT_USAGE.QUERY_HISTORY` to `ACCOUNT_USAGE.SESSIONS` (for `client_application_id`). Group by client, user and warehouse, and sample `query_text` / `query_tag`. Confirm the signatures below match this account before writing rules.

### 2. Classify per session, not per query
A signature on any statement labels the whole session. Always require the driver as well; otherwise analysis tools that merely mention these strings get misclassified.

| Tool | Driver (`client_application_id`) | Statement signature |
|---|---|---|
| Qlik Replicate (also the QTC landing step, which runs on the Replicate engine) | `ODBC%` | `ATTREP_` stages, `attrep_changes*`, `attrep_apply_exceptions`, PUT from `...\Attunity\Replicate\data\tasks\<task>\...` |
| Qlik Talend Cloud pipelines (storage, transform, data mart) | `JDBC%` | schemas ending `__internal"`, `ASSET_STATE__` tables, `"hdr__` columns |
| Qlik Analytics (Sense direct query, ODBC loads) | `ODBC%` | `query_tag` like `%Qlik%` (e.g. `Qlik Direct Query`) or Qlik service users |

Exclude your own CLI/agent sessions (e.g. `query_tag ilike '%cortex_code%'`).

### 3. Attribute cost
- **Per query:** `QUERY_ATTRIBUTION_HISTORY` (`credits_attributed_compute + credits_used_query_acceleration`). This excludes idle time and very short queries, so Replicate usually shows close to 0.
- **Per warehouse:** `WAREHOUSE_METERING_HISTORY.credits_used_compute`. Idle = metered − attributed.
- **USD rate:** `ORGANIZATION_USAGE.USAGE_IN_CURRENCY_DAILY` (usage types `compute`, `overage-compute`), with the contract rate as fallback.
- **Effective Qlik cost:** attributed cost plus the metered cost of hours where only Qlik ran on the warehouse (join hourly metering to hourly activity).
- **Load and contention:** `WAREHOUSE_LOAD_HISTORY` (avg_running, avg_queued_load), plus each query's `queued_*_time` and spilled bytes.

SQL: `references/views.sql`.

### 4. Investigate Replicate tasks
- **One task = one stage** named `ATTREP_IS_<DB>_<guid>`. PUT paths also carry the task name (`\tasks\<name>\`).
- **Target schemas:** parse `CREATE TABLE "<schema>"."<table>"`. Check whether several tasks replicate the same source.
- **Batch cadence:** take the distinct minutes with Load/Apply statements and compute the `lag()` gap per warehouse. A CDC batch is: PUT → COPY into `attrep_changes*` → INSERT/UPDATE/DELETE on the target → TRUNCATE the changes table.
- **Cost per wake** ≈ (batch duration + AUTO_SUSPEND) × the size's credit rate. Take AUTO_SUSPEND from `SHOW WAREHOUSES`. Tasks that batch in the same minute on different warehouses pay this once each.
- **Default warehouse:** session setup (`ALTER SESSION`, `USE`, `SET CLIENT_METADATA_REQUEST_USE_CONNECTION_CTX`) runs on the user's default warehouse before switching, and can wake an extra warehouse.
- **Recent hours:** use `INFORMATION_SCHEMA.QUERY_HISTORY_BY_USER`, which has no lag and covers 7 days.

### 5. Investigate failures
Join `QUERY_HISTORY.error_code` and `error_message`.
- **The common case:** error `002003` on a `DESCRIBE_QUERY` of `SELECT * FROM "<schema>"."<table>" WHERE 1=0`. This is Replicate probing for a target table before creating it on the first full load. It's expected, fails at compile time and costs 0 credits.
- **How to confirm:** look for a successful `CREATE TABLE` for the same table in the same session within a few minutes.
- **Misleading wording:** the "or not authorized / your role" text is the generic message, not a missing grant.
- **Report the rest separately:** anything else, such as apply errors or rows in `attrep_apply_exceptions`, is a real failure.

### 6. Recommend, backing each item with numbers
1. Remove duplicate tasks that replicate the same source; these are often tests.
2. Move tasks and tools that batch in the same minutes onto one dedicated ingestion warehouse, so one wake serves all of them.
3. Set AUTO_SUSPEND = 60 on ingestion warehouses; a batch is about 1 minute of work.
4. If the latency is acceptable, lengthen the CDC apply interval in the task's change-processing tuning, so the warehouse wakes less often.
5. Set the Replicate user's DEFAULT_WAREHOUSE to its ingestion warehouse, but only if that user runs nothing but Qlik work; otherwise recommend a dedicated Qlik service user.
6. Keep the warehouse X-Small unless queries spill or queue. Only isolate Qlik on its own warehouse if non-Qlik queries queue on a shared one.
7. Mention metadata chatter (SHOW, USE), which mostly costs cloud services, but don't overstate it.

Express savings per day and per month, and label them as estimates. Never run ALTER WAREHOUSE or ALTER USER, or stop tasks, without the user's confirmation. Replicate-side changes are steps in the Replicate console.

### 7. Build or extend the agent
1. **Views:** `QLIK_QUERIES`, `WAREHOUSE_USAGE_DAILY` (includes `qlik_share` and Qlik-allocated idle: daily idle x Qlik share of attributed credits), `WAREHOUSE_HOURLY_ACTIVITY` and `CREDIT_PRICE`; table `WAREHOUSE_CONFIG` (SHOW WAREHOUSES snapshot, refreshed by `call REFRESH_WAREHOUSE_CONFIG()`, caller's rights because owner's rights sees fewer warehouses). Also `CLOUD_SERVICES_DAILY` (account cloud services vs the 10% adjustment, WAF COST-4) and guardrail columns in `WAREHOUSE_CONFIG`: `resource_monitor` (COST-7), `statement_timeout_s`/`statement_queued_timeout_s` (COST-2, from SHOW PARAMETERS IN WAREHOUSE), `tags` (COST-9, from ACCOUNT_USAGE.TAG_REFERENCES). Table usage ("are the tables ingested by Qlik used?", adapted from Snowflake-Labs/ai-ready-data `access_audit_coverage` + `lineage_completeness`): `QLIK_INGESTED_TABLES` (targets parsed from Qlik write statements; `is_work_table` flags attrep_/ASSET_STATE__/__ct__tmp), `QLIK_TABLE_DOWNSTREAM` (OBJECT_DEPENDENCIES, 3 levels, `qlik_generated` = QTC's own views), `QLIK_TABLE_READS` (QUERY_HISTORY text match on schema-qualified names, excludes Replicate/QTC pipelines, attrep_ applies, introspection, writes into the object), `QLIK_TABLE_USAGE` (one row per table with `usage_status`). Standard edition has no ACCESS_HISTORY/GET_LINEAGE; on Enterprise+ swap reads to ACCESS_HISTORY.base_objects_accessed. All `*_V` views are materialized into same-name tables by `REFRESH_QLIK_FINOPS()` (views alone took ~45 s per query and blew the agent's 300 s budget). Guardrail checks adapted from the WAF assessment skill in Snowflake-Labs/coco-skills (`well-architected-framework-assessment/references/controls/cost_optimization.yaml`). Source: `references/views.sql`.
2. **Semantic view:** metrics for attributed, billed and idle cost, idle %, cost per tool, Qlik share (`qlik_share_of_attributed` is the only cost allocation key; `qlik_execution_share` is for load questions), `qlik_idle_cost_usd`, `qlik_allocated_cost_usd`, current warehouse settings, queuing and spilling, plus verified queries (incl. observed window per tool and roles/users per warehouse). Performance (from workload-performance-analysis): byte-weighted `qlik_cache_hit_pct`, `qlik_partitions_scanned_pct` (scanned capped per query at the total, since joins/MERGE rescan), local/remote spill, `qlik_queued_provisioning_s` (cold starts), `qlik_queued_pct_of_elapsed`; `wh_config.generation`/`resource_constraint`; verified queries `qlik_performance`, `qlik_recurring_patterns`, `warehouse_sizing`. Source: `references/semantic_view.sql`.
3. **Agent:** a single `cortex_analyst_text_to_sql` tool. The orchestration instructions hold the classification rules, the cost model, the always-on recommendation rules and the table-usage rules. Source: `references/QLIK_COST_AGENT.agent.yaml`.
   **Agent skills** (spec `skills:` section, stage `@CORTEXSDKTESTING.QLIK_FINOPS.AGENT_SKILLS/skills/<name>`, sources in `references/skills/`): `qlik-cost-savings` (from the CoCo bundled skill cost-intelligence), `qlik-performance-check` (from workload-performance-analysis, thresholds: cache < 50% low, queuing > 10% of elapsed, failures > 5%, any remote spill blocks a downsize) and `qlik-warehouse-config` (from warehouse, plus the WAF COST-7/2/9 guardrails). The bundled CoCo skills can't be attached directly: they are CoCo-only (CLI, Desktop, Snowsight), they are nested routers (an agent skill reads only the root `SKILL.md` of its folder) and they assume a free SQL tool. The agent loads a skill with a `server_skill` call; the following `system_execute_sql` calls carry `skill_used`. Upload: `put file://.../SKILL.md @...AGENT_SKILLS/skills/<name>/ auto_compress = false overwrite = true` (no agent redeploy needed for content changes to an existing skill).
   **qlik-pipeline-tuning** (2026-12-02, from help.qlik.com Change Processing Tuning, the Snowflake target pages and the Qlik Support article on Snowflake cloud services): maps `QLIK_PIPELINE_SIGNALS` (apply cadence, active hours and bursts, MERGE vs separate DML, PUTs per COPY) and `QLIK_NET_CHANGE_TABLES` (attrep_changes*, stale > 1 day) to Qlik console settings: Longer than / But less than, Apply changes using SQL MERGE, Max file size, concurrent tables, Talend Cloud schedules/warehouse, Snowpipe Streaming. A short median gap with few active hours is a scheduled run, not frequent CDC.
   **Auto-suspend saving** is simulated in `WAREHOUSE_USAGE_DAILY_V` (`credits_saved_suspend_60`): real gaps between queries, 60 s billed per resume, zero-scan dynamic-table refreshes excluded, capped at the day's idle credits. Never estimate it as a share of idle cost (overstates ~2x).
   **Grants:** `create or replace semantic view` drops grants; `semantic_view.sql` ends with the `QLIK_RCA_AGENT_ROLE` grants (Qlik Automate), tables keep them via COPY GRANTS.
4. **Deploy:** run `references/views.sql` and `references/semantic_view.sql`; for the agent either `alter agent <FQN> modify live version set specification = $$<yaml>$$` (done 2026-11-30) or `cortex agent-studio agent-write --yaml-content "$(cat <spec>)" --source-object <FQN>`, then `cortex agent-studio agent-deploy --file-path <NAME>.agent.yaml`.
5. **Test:** `cortex agents run <FQN> "<question>"`, or from SQL when the CLI hangs: `select snowflake.cortex.data_agent_run('<FQN>', $${"messages":[{"role":"user","content":[{"type":"text","text":"<question>"}]}]}$$)`. Use the core questions: which warehouses Replicate uses, what cost it drives, suggested optimizations, impact on warehouses, Replicate task improvements.
6. **Keep in sync:** update `references/` whenever the deployed objects change.

Next improvements for the agent:
- Expose `error_code` / `error_message` and flag Replicate table-existence probes as expected.
- Add a task dimension (stage GUID, task name, target schema) and batch cadence metrics.
- Add an hourly "Qlik-only hours" cost metric.
- Make `REFRESH_QLIK_FINOPS()` atomic (build staging tables, then swap) so the agent never sees a half-refreshed set.

## Pitfalls
- **LIKE escaping:** Snowflake `LIKE` has no default escape character, so `'\\_'` does not escape `_`. Use `CONTAINS()` for literal `__` or backslashes, or `LIKE ... ESCAPE '\\'`.
- **ACCOUNT_USAGE latency:** query history lags by about 45 minutes and attribution by hours, so today's runs show close to 0 credits. Say so.
- **Parallel runs:** don't run DDL and its validation queries at the same time; the validation may read the old view.
- **TIME_SLICE** rejects TIMESTAMP_LTZ; use `date_trunc` instead.
- **Semantic view DDL:** `WITH SYNONYMS` must come before `COMMENT`, and every fact a verified query uses must exist on that logical table.
- **Redacted text:** query text can be `<redacted>` for other users, so pattern matches will miss those rows.
- **Reserved word:** `sample` can't be used as a column alias.

## Stopping points
- After profiling, confirm the signature rules match the account's actual users and drivers.
- Before creating or replacing objects (schema, views, semantic view, agent).
- Before any ALTER WAREHOUSE, ALTER USER or task change.

## Output
- **Usage table** per tool and per warehouse: queries, operation mix, failures, and attributed, billed and idle credits and USD.
- **Task map:** warehouse ↔ stage ↔ target schema ↔ batch cadence ↔ billed hours.
- **Recommendations:** a numbered list with the estimated saving and the SQL or console change for each.
