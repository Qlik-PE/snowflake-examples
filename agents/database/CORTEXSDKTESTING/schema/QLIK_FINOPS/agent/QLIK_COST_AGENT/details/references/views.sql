-- Qlik cost & usage attribution (v1)
-- Classifies Snowflake sessions by Qlik tool and attributes warehouse cost to them.
use role QLIK_DATA_INTEGRATION_ROLE;
create schema if not exists CORTEXSDKTESTING.QLIK_FINOPS;

-- USD per compute credit (effective rate from org usage, last 30 days; fallback 3.00)
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.CREDIT_PRICE as
select coalesce(
         (select sum(usage_in_currency) / nullif(sum(usage), 0)
          from snowflake.organization_usage.usage_in_currency_daily
          where usage_type in ('compute', 'overage-compute')
            and usage_date >= dateadd(day, -30, current_date())),
         3.00) as usd_per_credit;

-- One row per query (last 45 days) with the Qlik tool that ran it.
-- Classification is per session: if any statement in the session carries a tool signature,
-- every statement in that session belongs to that tool.
--   Qlik Replicate     : ODBC session using ATTREP_ stages / attrep_ tables or PUT from \Attunity\Replicate\
--                        (also the landing step of QTC pipelines, which runs on the Replicate engine)
--   Qlik Talend Cloud  : JDBC session running pipeline statements on *__internal schemas / ASSET_STATE__ / hdr__ columns
--   Qlik Analytics     : Qlik Sense Direct Query (query tag) or ODBC sessions of Qlik service users
-- Cortex Code sessions (query tag cortex_code_cli) are never classified as Qlik.
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES_V as
with q as (
    select * from snowflake.account_usage.query_history
    where start_time >= dateadd(day, -45, current_timestamp())
),
session_tool as (
    select q.session_id,
           case
             when any_value(s.client_application_id) ilike 'ODBC%'
              and count_if(q.query_text ilike '%ATTREP%' or contains(q.query_text, '\\Attunity\\Replicate\\')) > 0 then 'Qlik Replicate'
             when any_value(s.client_application_id) ilike 'JDBC%'
              and count_if(contains(q.query_text, '__internal"') or contains(q.query_text, 'ASSET_STATE__') or contains(q.query_text, '"hdr__')) > 0 then 'Qlik Talend Cloud'
             when count_if(q.query_tag ilike '%Qlik%') > 0
              or (any_value(s.client_application_id) ilike 'ODBC%' and any_value(q.user_name) ilike '%QLIK%') then 'Qlik Analytics'
           end as qlik_tool
    from q
    join snowflake.account_usage.sessions s on s.session_id = q.session_id
    where coalesce(q.query_tag, '') not ilike '%cortex_code%'
    group by q.session_id
)
select
    q.query_id,
    q.session_id,
    q.start_time,
    q.start_time::date                                   as usage_date,
    date_trunc('hour', q.start_time)                     as usage_hour,
    coalesce(st.qlik_tool, 'Other')                      as qlik_tool,
    iff(st.qlik_tool is not null, true, false)           as is_qlik,
    q.user_name,
    q.role_name,
    s.client_application_id,
    q.warehouse_name,
    q.warehouse_size,
    q.database_name,
    q.schema_name,
    q.query_type,
    case
      when q.query_type in ('COPY', 'PUT_FILES', 'REMOVE_FILES', 'INSERT')           then 'Load'
      when q.query_type in ('MERGE', 'UPDATE', 'DELETE')                              then 'Apply changes'
      when q.query_type in ('SHOW', 'DESCRIBE', 'USE', 'ALTER_SESSION', 'SET', 'COMMIT', 'BEGIN_TRANSACTION') then 'Metadata/session'
      when q.query_type ilike 'CREATE%' or q.query_type ilike 'ALTER%' or q.query_type ilike 'DROP%' then 'DDL'
      when q.query_type = 'SELECT'                                                    then 'Select'
      else 'Other'
    end                                                  as operation_category,
    q.execution_status,
    left(q.query_text, 500)                              as query_text_sample,
    q.query_parameterized_hash,
    q.total_elapsed_time / 1000                          as elapsed_s,
    q.execution_time / 1000                              as execution_s,
    q.compilation_time / 1000                            as compilation_s,
    (q.queued_overload_time + q.queued_provisioning_time + q.queued_repair_time) / 1000 as queued_s,
    q.queued_overload_time / 1000                        as queued_overload_s,
    q.queued_provisioning_time / 1000                    as queued_provisioning_s,
    q.bytes_scanned,
    q.bytes_spilled_to_local_storage + q.bytes_spilled_to_remote_storage as bytes_spilled,
    -- performance signals (workload-performance-analysis): spilling, pruning, cache
    q.bytes_spilled_to_local_storage                     as bytes_spilled_local,
    q.bytes_spilled_to_remote_storage                    as bytes_spilled_remote,
    q.partitions_scanned,
    q.partitions_total,
    q.percentage_scanned_from_cache,
    coalesce(a.credits_attributed_compute, 0) + coalesce(a.credits_used_query_acceleration, 0) as credits_attributed,
    (coalesce(a.credits_attributed_compute, 0) + coalesce(a.credits_used_query_acceleration, 0)) * p.usd_per_credit as cost_usd,
    q.credits_used_cloud_services                        as credits_cloud_services
from q
left join session_tool st on st.session_id = q.session_id
left join snowflake.account_usage.sessions s on s.session_id = q.session_id
left join snowflake.account_usage.query_attribution_history a on a.query_id = q.query_id
cross join CORTEXSDKTESTING.QLIK_FINOPS.CREDIT_PRICE p
where coalesce(q.query_tag, '') not ilike '%cortex_code%';

create table if not exists CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG (
    warehouse_name varchar, warehouse_size varchar, warehouse_type varchar,
    auto_suspend_s number, auto_resume boolean, owner varchar, comment varchar, snapshot_at timestamp_ltz
);

-- Per warehouse per day: metered cost, cost attributed per tool, idle cost and load/queuing.
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_USAGE_DAILY_V as
with metering as (
    select warehouse_name, start_time::date as usage_date,
           sum(credits_used_compute) as credits_metered,
           sum(credits_used)         as credits_metered_total,
           sum(credits_used_cloud_services) as credits_cloud_services
    from snowflake.account_usage.warehouse_metering_history
    where start_time >= dateadd(day, -45, current_timestamp())
    group by 1, 2
),
load as (
    select warehouse_name, start_time::date as usage_date,
           avg(avg_running) as avg_running, avg(avg_queued_load) as avg_queued_load,
           max(avg_queued_load) as max_queued_load
    from snowflake.account_usage.warehouse_load_history
    where start_time >= dateadd(day, -45, current_timestamp())
    group by 1, 2
),
attr as (
    select warehouse_name, usage_date,
           sum(credits_attributed)                                                   as credits_attributed_all,
           sum(iff(qlik_tool = 'Qlik Replicate',    credits_attributed, 0))          as credits_replicate,
           sum(iff(qlik_tool = 'Qlik Talend Cloud', credits_attributed, 0))          as credits_talend_cloud,
           sum(iff(qlik_tool = 'Qlik Analytics',    credits_attributed, 0))          as credits_qlik_analytics,
           count(*)                                                                  as queries_all,
           count_if(qlik_tool = 'Qlik Replicate')                                    as queries_replicate,
           count_if(qlik_tool = 'Qlik Talend Cloud')                                 as queries_talend_cloud,
           count_if(qlik_tool = 'Qlik Analytics')                                    as queries_qlik_analytics,
           sum(execution_s)                                                          as execution_s_all,
           sum(iff(is_qlik, execution_s, 0))                                         as execution_s_qlik,
           sum(queued_s)                                                             as queued_s_all,
           sum(iff(not is_qlik, queued_s, 0))                                        as queued_s_non_qlik,
           sum(bytes_spilled)                                                        as bytes_spilled,
           sum(iff(is_qlik, bytes_spilled_local, 0))                                 as bytes_spilled_local_qlik,
           sum(iff(is_qlik, bytes_spilled_remote, 0))                                as bytes_spilled_remote_qlik,
           count_if(is_qlik and bytes_spilled > 0)                                   as queries_spilling_qlik,
           sum(iff(is_qlik, bytes_scanned, 0))                                       as bytes_scanned_qlik,
           -- bytes read from the warehouse cache, to derive a byte-weighted cache hit %
           sum(iff(is_qlik, bytes_scanned * coalesce(percentage_scanned_from_cache, 0), 0)) as bytes_scanned_from_cache_qlik,
           -- capped per query: joins/MERGE can scan the same partitions more than once
           sum(iff(is_qlik, least(partitions_scanned, partitions_total), 0))         as partitions_scanned_qlik,
           sum(iff(is_qlik, partitions_total, 0))                                    as partitions_total_qlik,
           sum(iff(is_qlik, queued_provisioning_s, 0))                               as queued_provisioning_s_qlik,
           sum(iff(is_qlik, queued_s, 0))                                            as queued_s_qlik,
           sum(iff(is_qlik, elapsed_s, 0))                                           as elapsed_s_qlik,
           sum(iff(is_qlik, credits_cloud_services, 0))                              as credits_cloud_services_qlik,
           count_if(is_qlik and operation_category = 'Metadata/session')             as queries_metadata_qlik
    from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES_V
    where warehouse_name is not null
    group by 1, 2
),
-- Auto-suspend simulation from the real gaps between queries (end of one to start of the next).
-- Billed per gap today: min(gap, S) + 60 s resume minimum when gap > S (S = current AUTO_SUSPEND).
-- Billed at 60 s: min(gap, 60) + 60 s resume minimum when gap > 60. Saving = difference x credit rate.
gaps as (
    select warehouse_name, start_time::date as usage_date, warehouse_size,
           datediff('millisecond', lag(end_time) over (partition by warehouse_name order by start_time), start_time) / 1000 as gap_s
    from snowflake.account_usage.query_history
    where start_time >= dateadd(day, -46, current_timestamp())
      and warehouse_name is not null and warehouse_size is not null
      -- dynamic-table refresh checks that scan nothing don't keep the warehouse running
      and not (query_type like 'REFRESH_DYNAMIC_TABLE%' and coalesce(bytes_scanned, 0) = 0)
),
suspend_sim as (
    select g.warehouse_name, g.usage_date,
           sum((least(g.gap_s, s.suspend_s) + iff(g.gap_s > s.suspend_s, 60, 0)
                - least(g.gap_s, 60) - iff(g.gap_s > 60, 60, 0)) / 3600
               -- credits/hour: Gen1 standard rate by size x 1.35 for Gen2 (observed 1.35 cr/h on X-Small Gen2 here)
               * decode(g.warehouse_size, 'X-Small', 1, 'Small', 2, 'Medium', 4, 'Large', 8, 'X-Large', 16,
                        '2X-Large', 32, '3X-Large', 64, '4X-Large', 128, 1) * 1.35)        as credits_saved_suspend_60,
           count_if(g.gap_s > 60) - count_if(g.gap_s > s.suspend_s)                         as resumes_added_suspend_60
    from gaps g
    join (select warehouse_name, coalesce(auto_suspend_s, 600) as suspend_s
          from CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG) s on s.warehouse_name = g.warehouse_name
    where g.gap_s > 0 and s.suspend_s > 60
    group by 1, 2
)
select
    m.warehouse_name,
    m.usage_date,
    m.credits_metered,
    m.credits_metered * p.usd_per_credit                                     as cost_metered_usd,
    coalesce(a.credits_attributed_all, 0)                                    as credits_attributed_all,
    greatest(m.credits_metered - coalesce(a.credits_attributed_all, 0), 0)   as credits_idle,
    greatest(m.credits_metered - coalesce(a.credits_attributed_all, 0), 0) * p.usd_per_credit as cost_idle_usd,
    coalesce(a.credits_replicate, 0)                                         as credits_replicate,
    coalesce(a.credits_talend_cloud, 0)                                      as credits_talend_cloud,
    coalesce(a.credits_qlik_analytics, 0)                                    as credits_qlik_analytics,
    coalesce(a.credits_replicate, 0) * p.usd_per_credit                      as cost_replicate_usd,
    coalesce(a.credits_talend_cloud, 0) * p.usd_per_credit                   as cost_talend_cloud_usd,
    coalesce(a.credits_qlik_analytics, 0) * p.usd_per_credit                 as cost_qlik_analytics_usd,
    -- Qlik share of the day's attributed credits: the single allocation key for idle cost
    coalesce(a.credits_replicate + a.credits_talend_cloud + a.credits_qlik_analytics, 0) as credits_qlik,
    coalesce(div0(a.credits_replicate + a.credits_talend_cloud + a.credits_qlik_analytics, a.credits_attributed_all), 0) as qlik_share,
    greatest(m.credits_metered - coalesce(a.credits_attributed_all, 0), 0)
      * coalesce(div0(a.credits_replicate + a.credits_talend_cloud + a.credits_qlik_analytics, a.credits_attributed_all), 0) as credits_idle_qlik,
    greatest(m.credits_metered - coalesce(a.credits_attributed_all, 0), 0)
      * coalesce(div0(a.credits_replicate + a.credits_talend_cloud + a.credits_qlik_analytics, a.credits_attributed_all), 0)
      * p.usd_per_credit                                                     as cost_idle_qlik_usd,
    coalesce(a.queries_all, 0)                                               as queries_all,
    coalesce(a.queries_replicate, 0)                                         as queries_replicate,
    coalesce(a.queries_talend_cloud, 0)                                      as queries_talend_cloud,
    coalesce(a.queries_qlik_analytics, 0)                                    as queries_qlik_analytics,
    coalesce(a.execution_s_all, 0)                                           as execution_s_all,
    coalesce(a.execution_s_qlik, 0)                                          as execution_s_qlik,
    coalesce(a.queued_s_all, 0)                                              as queued_s_all,
    coalesce(a.queued_s_non_qlik, 0)                                         as queued_s_non_qlik,
    coalesce(a.bytes_spilled, 0)                                             as bytes_spilled,
    coalesce(a.bytes_spilled_local_qlik, 0)                                  as bytes_spilled_local_qlik,
    coalesce(a.bytes_spilled_remote_qlik, 0)                                 as bytes_spilled_remote_qlik,
    coalesce(a.queries_spilling_qlik, 0)                                     as queries_spilling_qlik,
    coalesce(a.bytes_scanned_qlik, 0)                                        as bytes_scanned_qlik,
    coalesce(a.bytes_scanned_from_cache_qlik, 0)                             as bytes_scanned_from_cache_qlik,
    coalesce(a.partitions_scanned_qlik, 0)                                   as partitions_scanned_qlik,
    coalesce(a.partitions_total_qlik, 0)                                     as partitions_total_qlik,
    coalesce(a.queued_provisioning_s_qlik, 0)                                as queued_provisioning_s_qlik,
    coalesce(a.queued_s_qlik, 0)                                             as queued_s_qlik,
    coalesce(a.elapsed_s_qlik, 0)                                            as elapsed_s_qlik,
    m.credits_cloud_services,
    coalesce(a.credits_cloud_services_qlik, 0)                               as credits_cloud_services_qlik,
    coalesce(a.queries_metadata_qlik, 0)                                     as queries_metadata_qlik,
    l.avg_running,
    l.avg_queued_load,
    l.max_queued_load,
    -- whole-warehouse saving if AUTO_SUSPEND were 60 s, capped at the day's idle credits (suspend only cuts idle);
    -- Qlik part uses the same allocation key as idle cost
    least(coalesce(ss.credits_saved_suspend_60, 0), greatest(m.credits_metered - coalesce(a.credits_attributed_all, 0), 0))                                 as credits_saved_suspend_60,
    least(coalesce(ss.credits_saved_suspend_60, 0), greatest(m.credits_metered - coalesce(a.credits_attributed_all, 0), 0)) * p.usd_per_credit              as cost_saved_suspend_60_usd,
    least(coalesce(ss.credits_saved_suspend_60, 0), greatest(m.credits_metered - coalesce(a.credits_attributed_all, 0), 0))
      * coalesce(div0(a.credits_replicate + a.credits_talend_cloud + a.credits_qlik_analytics, a.credits_attributed_all), 0)
      * p.usd_per_credit                                                     as cost_saved_suspend_60_qlik_usd,
    coalesce(ss.resumes_added_suspend_60, 0)                                 as resumes_added_suspend_60
from metering m
left join attr a on a.warehouse_name = m.warehouse_name and a.usage_date = m.usage_date
left join load l on l.warehouse_name = m.warehouse_name and l.usage_date = m.usage_date
left join suspend_sim ss on ss.warehouse_name = m.warehouse_name and ss.usage_date = m.usage_date
cross join CORTEXSDKTESTING.QLIK_FINOPS.CREDIT_PRICE p;

-- Account cloud services per day (WAF COST-4): only the part above 10% of daily compute is billed.
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.CLOUD_SERVICES_DAILY_V as
select
    usage_date,
    sum(credits_used_compute)                                            as credits_compute,
    sum(credits_used_cloud_services)                                     as credits_cloud_services,
    sum(credits_adjustment_cloud_services)                               as credits_cloud_services_adjustment,
    sum(credits_used_cloud_services) + sum(credits_adjustment_cloud_services) as credits_cloud_services_billed,
    (sum(credits_used_cloud_services) + sum(credits_adjustment_cloud_services)) * any_value(p.usd_per_credit) as cost_cloud_services_billed_usd
from snowflake.account_usage.metering_daily_history
cross join CORTEXSDKTESTING.QLIK_FINOPS.CREDIT_PRICE p
where usage_date >= dateadd(day, -45, current_date())
group by usage_date;

-- Current warehouse settings (SHOW WAREHOUSES cannot be used in a view, so it is snapshotted).
-- Refresh with: call CORTEXSDKTESTING.QLIK_FINOPS.REFRESH_WAREHOUSE_CONFIG();
-- Runs as caller: an owner's-rights procedure ignores secondary roles and sees fewer warehouses.
create table if not exists CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG (
    warehouse_name varchar, warehouse_size varchar, warehouse_type varchar,
    auto_suspend_s number, auto_resume boolean, owner varchar, comment varchar, snapshot_at timestamp_ltz
);
-- Guardrails (WAF COST-2 statement timeout, COST-7 resource monitor, COST-9 tagging)
alter table CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG add column if not exists resource_monitor varchar;
alter table CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG add column if not exists statement_timeout_s number;
alter table CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG add column if not exists statement_timeout_level varchar;
alter table CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG add column if not exists statement_queued_timeout_s number;
alter table CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG add column if not exists tags varchar;
-- Sizing context (warehouse skill): generation and resource constraint, e.g. STANDARD_GEN_2
alter table CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG add column if not exists generation varchar;
alter table CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG add column if not exists resource_constraint varchar;

create or replace procedure CORTEXSDKTESTING.QLIK_FINOPS.REFRESH_WAREHOUSE_CONFIG()
returns varchar
language sql
execute as caller
as
$$
declare
    n integer;
    c cursor for select warehouse_name from CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG;
begin
    show warehouses;
    let qid varchar := sqlid;
    delete from CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG;
    insert into CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG
        (warehouse_name, warehouse_size, warehouse_type, auto_suspend_s, auto_resume, owner, comment, snapshot_at, resource_monitor, generation, resource_constraint)
    select "name", "size", "type", "auto_suspend", "auto_resume"::boolean, "owner", "comment", current_timestamp(),
           nullif("resource_monitor", 'null'), "generation", "resource_constraint"
    from table(result_scan(:qid));
    n := sqlrowcount;
    for rec in c do
        let wh varchar := rec.warehouse_name;
        -- SHOW PARAMETERS IN WAREHOUSE needs USAGE; with MONITOR only, leave the timeout columns null
        begin
            execute immediate 'show parameters like ''STATEMENT%TIMEOUT_IN_SECONDS'' in warehouse "' || replace(wh, '"', '""') || '"';
            let pid varchar := sqlid;
            update CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG t
               set statement_timeout_s        = (select max(iff("key" = 'STATEMENT_TIMEOUT_IN_SECONDS', "value"::number, null)) from table(result_scan(:pid))),
                   statement_timeout_level    = (select max(iff("key" = 'STATEMENT_TIMEOUT_IN_SECONDS', nullif("level", ''), null)) from table(result_scan(:pid))),
                   statement_queued_timeout_s = (select max(iff("key" = 'STATEMENT_QUEUED_TIMEOUT_IN_SECONDS', "value"::number, null)) from table(result_scan(:pid)))
             where t.warehouse_name = :wh;
        exception
            when statement_error then
                null;
        end;
    end for;
    update CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG t
       set tags = g.tags
      from (select object_name, listagg(tag_name || '=' || tag_value, ', ') within group (order by tag_name) as tags
            from snowflake.account_usage.tag_references
            where domain = 'WAREHOUSE' and object_deleted is null
            group by object_name) g
     where g.object_name = t.warehouse_name;
    return 'refreshed ' || n || ' warehouses';
end;
$$;

call CORTEXSDKTESTING.QLIK_FINOPS.REFRESH_WAREHOUSE_CONFIG();

-- Per warehouse per hour: which tools were active together (consolidation / contention analysis).
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_HOURLY_ACTIVITY_V as
select
    warehouse_name,
    usage_hour,
    qlik_tool,
    any_value(warehouse_size)  as warehouse_size,
    count(*)                   as queries,
    sum(execution_s)           as execution_s,
    sum(queued_s)              as queued_s,
    sum(credits_attributed)    as credits_attributed,
    sum(cost_usd)              as cost_usd
from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES_V
where warehouse_name is not null
group by 1, 2, 3;

-- ---------------------------------------------------------------------------
-- Are the tables ingested by Qlik used? (adapted from Snowflake-Labs/ai-ready-data
-- requirements access_audit_coverage + lineage_completeness)
-- This account is Standard edition: ACCESS_HISTORY and GET_LINEAGE are unavailable, so
--   * targets   = parsed from Qlik write statements (INSERT/MERGE/UPDATE/DELETE/COPY/TRUNCATE/CREATE TABLE)
--   * downstream = ACCOUNT_USAGE.OBJECT_DEPENDENCIES (views etc. referencing the table), 3 levels
--   * reads     = QUERY_HISTORY text matched on schema-qualified names (heuristic, see QLIK_TABLE_READS_V)
-- On Enterprise+, replace reads with ACCESS_HISTORY.base_objects_accessed and downstream with GET_LINEAGE.
-- ---------------------------------------------------------------------------
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.QLIK_INGESTED_TABLES_V as
with w as (
    select q.qlik_tool, q.start_time, h.database_name as ctx_db, h.schema_name as ctx_schema,
           regexp_substr(h.query_text,
             '^\\s*(INSERT\\s+INTO|MERGE\\s+INTO|UPDATE|DELETE\\s+FROM|COPY\\s+INTO|TRUNCATE\\s+TABLE|CREATE\\s+(OR\\s+REPLACE\\s+)?(TRANSIENT\\s+)?TABLE(\\s+IF\\s+NOT\\s+EXISTS)?)\\s+((("[^"]+"|[A-Za-z0-9_$]+)\\.){0,2}("[^"]+"|[A-Za-z0-9_$]+))',
             1, 1, 'is', 5) as tgt
    from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES q
    join snowflake.account_usage.query_history h
      on h.query_id = q.query_id and h.start_time >= dateadd(day, -46, current_timestamp())
    where q.qlik_tool in ('Qlik Replicate', 'Qlik Talend Cloud')
      and q.query_type in ('INSERT', 'MERGE', 'UPDATE', 'DELETE', 'COPY', 'TRUNCATE_TABLE', 'CREATE_TABLE', 'CREATE_TABLE_AS_SELECT')
),
p as (
    select qlik_tool, start_time, ctx_db, ctx_schema, regexp_substr_all(tgt, '"[^"]+"|[A-Za-z0-9_$]+') as parts
    from w where tgt is not null
),
n as (
    select qlik_tool, start_time,
           iff(array_size(parts) = 3, parts[0]::string, '"' || ctx_db || '"')                         as p_db,
           iff(array_size(parts) >= 2, parts[array_size(parts) - 2]::string, '"' || ctx_schema || '"') as p_schema,
           parts[array_size(parts) - 1]::string                                                       as p_name
    from p
),
f as (
    -- quoted identifiers keep their case, unquoted ones are upper-cased
    select qlik_tool, start_time,
           iff(left(p_db, 1) = '"', trim(p_db, '"'), upper(p_db))             as table_catalog,
           iff(left(p_schema, 1) = '"', trim(p_schema, '"'), upper(p_schema)) as table_schema,
           iff(left(p_name, 1) = '"', trim(p_name, '"'), upper(p_name))       as table_name
    from n
)
select
    f.qlik_tool,
    f.table_catalog, f.table_schema, f.table_name,
    f.table_catalog || '.' || f.table_schema || '.' || f.table_name           as table_fqn,
    -- Replicate change tables (attrep_*), QTC state and change-tracking temp tables
    regexp_like(f.table_name, '^(attrep_.*|ASSET_STATE__.*|.*__ct__tmp|.*__tmp)$', 'i') as is_work_table,
    count(*)                                                                  as qlik_writes,
    min(f.start_time)                                                         as first_qlik_write,
    max(f.start_time)                                                         as last_qlik_write,
    any_value(t.table_type)                                                   as table_type,
    any_value(t.row_count)                                                    as row_count,
    any_value(t.bytes)                                                        as bytes,
    any_value(t.created)                                                      as created,
    any_value(t.table_owner)                                                  as table_owner,
    max(t.table_id) is not null                                               as table_exists
from f
left join snowflake.account_usage.tables t
  on t.deleted is null and t.table_catalog = f.table_catalog and t.table_schema = f.table_schema and t.table_name = f.table_name
-- Replicate CDC change tables are transient staging, never business data: drop them from the analysis entirely
where not regexp_like(f.table_name, '^attrep_changes.*', 'i')
group by 1, 2, 3, 4, 5, 6;

-- placeholder so the next view compiles on first deploy; filled by REFRESH_QLIK_FINOPS()
create table if not exists CORTEXSDKTESTING.QLIK_FINOPS.QLIK_INGESTED_TABLES as select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_INGESTED_TABLES_V where false;

-- Objects that depend on a Qlik-ingested table (up to 3 levels).
-- qlik_generated = the object sits in a schema Qlik writes to, or in its public counterpart
-- (QTC writes <x>__internal and publishes views in <x>), so it is part of the Qlik pipeline itself.
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_DOWNSTREAM_V as
with recursive roots as (
    select qlik_tool, table_catalog, table_schema, table_name
    from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_INGESTED_TABLES where not is_work_table
),
d (qlik_tool, root_catalog, root_schema, root_name, obj_catalog, obj_schema, obj_name, obj_domain, lvl) as (
    select r.qlik_tool, r.table_catalog, r.table_schema, r.table_name,
           od.referencing_database, od.referencing_schema, od.referencing_object_name, od.referencing_object_domain, 1
    from roots r
    join snowflake.account_usage.object_dependencies od
      on od.referenced_database = r.table_catalog and od.referenced_schema = r.table_schema and od.referenced_object_name = r.table_name
    union all
    select d.qlik_tool, d.root_catalog, d.root_schema, d.root_name,
           od.referencing_database, od.referencing_schema, od.referencing_object_name, od.referencing_object_domain, d.lvl + 1
    from d
    join snowflake.account_usage.object_dependencies od
      on od.referenced_database = d.obj_catalog and od.referenced_schema = d.obj_schema and od.referenced_object_name = d.obj_name
    where d.lvl < 3
),
qlik_schemas as (
    select distinct table_catalog, upper(table_schema) as sch from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_INGESTED_TABLES
    union
    select distinct table_catalog, upper(regexp_replace(table_schema, '__internal$', '', 1, 1, 'i'))
    from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_INGESTED_TABLES
)
select
    d.qlik_tool,
    d.root_catalog || '.' || d.root_schema || '.' || d.root_name as table_fqn,
    d.obj_catalog || '.' || d.obj_schema || '.' || d.obj_name    as object_fqn,
    d.obj_catalog, d.obj_schema, d.obj_name,
    d.obj_domain                                                 as object_type,
    min(d.lvl)                                                   as level,
    max(s.sch is not null)                                       as qlik_generated
from d
left join qlik_schemas s on s.table_catalog = d.obj_catalog and s.sch = upper(d.obj_schema)
group by 1, 2, 3, 4, 5, 6, 7;

-- placeholder so the next view compiles on first deploy; filled by REFRESH_QLIK_FINOPS()
create table if not exists CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_DOWNSTREAM as select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_DOWNSTREAM_V where false;

-- Reads of Qlik-ingested tables and of their downstream objects by anything other than the
-- Replicate / Talend Cloud pipelines (Qlik Analytics reads count as use).
-- Heuristic (no ACCESS_HISTORY on Standard edition): a successful query references the object
-- as db.schema.name, as schema.name in the same database, or as name in the same db+schema.
-- Excluded: Replicate apply statements (attrep_), metadata/introspection, Cortex Code sessions,
-- writes into the object itself.
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_READS_V as
with objs as (
    select qlik_tool, table_fqn, table_catalog as o_db, table_schema as o_sch, table_name as o_nm,
           'TABLE' as object_type, false as via_downstream
    from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_INGESTED_TABLES where not is_work_table
    union
    select qlik_tool, table_fqn, obj_catalog, obj_schema, obj_name, object_type, true
    from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_DOWNSTREAM
),
pat as (
    select o.*,
      '("' || regexp_replace(o_db,  '([.*+?^${}()|\\[\\]\\\\])', '\\\\\\1') || '"' || iff(regexp_like(o_db,  '^[A-Za-z_][A-Za-z0-9_$]*$'), '|' || o_db,  '') || ')' as p_db,
      '("' || regexp_replace(o_sch, '([.*+?^${}()|\\[\\]\\\\])', '\\\\\\1') || '"' || iff(regexp_like(o_sch, '^[A-Za-z_][A-Za-z0-9_$]*$'), '|' || o_sch, '') || ')' as p_sch,
      '("' || regexp_replace(o_nm,  '([.*+?^${}()|\\[\\]\\\\])', '\\\\\\1') || '"' || iff(regexp_like(o_nm,  '^[A-Za-z_][A-Za-z0-9_$]*$'), '|' || o_nm,  '') || ')' as p_nm
    from objs o
),
qh as (
    select h.query_id, h.start_time, h.user_name, h.role_name, h.warehouse_name, h.database_name, h.schema_name,
           h.query_text, h.query_type, coalesce(q.qlik_tool, 'Other') as reader_tool
    from snowflake.account_usage.query_history h
    left join CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES q on q.query_id = h.query_id
    where h.start_time >= dateadd(day, -45, current_timestamp())
      and h.query_type in ('SELECT', 'CREATE_TABLE_AS_SELECT', 'INSERT', 'MERGE', 'CREATE_VIEW', 'UNLOAD', 'UPDATE', 'DELETE')
      and h.execution_status = 'SUCCESS'
      and coalesce(q.qlik_tool, 'Other') not in ('Qlik Replicate', 'Qlik Talend Cloud')
      and coalesce(h.query_tag, '') not ilike '%cortex_code%'
      and not contains(lower(h.query_text), 'attrep_')
      and not regexp_like(h.query_text, '.*(account_usage|information_schema|system\\$write_semantic_model_yaml).*', 'is')
)
select o.qlik_tool, o.table_fqn, o.o_db || '.' || o.o_sch || '.' || o.o_nm as object_fqn, o.object_type, o.via_downstream,
       qh.reader_tool, qh.user_name, qh.role_name, qh.warehouse_name, qh.query_type,
       count(*) as read_queries, min(qh.start_time) as first_read, max(qh.start_time) as last_read
from pat o
join qh
  on contains(upper(qh.query_text), upper(o.o_nm))
 and (
      regexp_like(qh.query_text, '.*(^|[^A-Za-z0-9_$"])' || o.p_db || '\\s*\\.\\s*' || o.p_sch || '\\s*\\.\\s*' || o.p_nm || '([^A-Za-z0-9_$"]|$).*', 'is')
   or (qh.database_name = o.o_db and regexp_like(qh.query_text, '.*(^|[^A-Za-z0-9_$".])' || o.p_sch || '\\s*\\.\\s*' || o.p_nm || '([^A-Za-z0-9_$"]|$).*', 'is'))
   or (qh.database_name = o.o_db and qh.schema_name = o.o_sch and regexp_like(qh.query_text, '.*(^|[^A-Za-z0-9_$".])' || o.p_nm || '([^A-Za-z0-9_$".]|$).*', 'is'))
 )
 and not regexp_like(qh.query_text, '^\\s*(INSERT\\s+(OVERWRITE\\s+)?INTO|MERGE\\s+INTO|UPDATE|DELETE\\s+FROM)\\s+((' || o.p_db || '\\s*\\.\\s*)?' || o.p_sch || '\\s*\\.\\s*)?' || o.p_nm || '([^A-Za-z0-9_$"]|$).*', 'is')
group by 1, 2, 3, 4, 5, 6, 7, 8, 9, 10;

-- placeholder so the next view compiles on first deploy; filled by REFRESH_QLIK_FINOPS()
create table if not exists CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_READS as select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_READS_V where false;

-- One row per Qlik-ingested business table: is it used?
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_USAGE_V as
select
    t.qlik_tool, t.table_fqn, t.table_catalog, t.table_schema, t.table_name, t.table_exists, t.row_count, t.bytes,
    t.qlik_writes, t.last_qlik_write,
    coalesce(d.downstream_objects, 0)              as downstream_objects,
    coalesce(d.downstream_non_qlik, 0)             as downstream_non_qlik,
    coalesce(r.read_queries, 0)                    as read_queries,
    coalesce(r.read_queries_direct, 0)             as read_queries_direct,
    coalesce(r.read_queries_via_downstream, 0)     as read_queries_via_downstream,
    r.readers, r.reader_tools, r.last_read,
    case
      when coalesce(r.read_queries, 0) > 0                                     then 'Used (read)'
      when coalesce(d.downstream_non_qlik, 0) > 0                              then 'Referenced only (downstream objects, no reads)'
      else 'Unused (no downstream objects outside the Qlik pipeline, no reads)'
    end                                            as usage_status
from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_INGESTED_TABLES t
left join (
    select table_fqn, count(distinct object_fqn) as downstream_objects, count(distinct iff(not qlik_generated, object_fqn, null)) as downstream_non_qlik
    from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_DOWNSTREAM group by 1
) d on d.table_fqn = t.table_fqn
left join (
    select table_fqn, sum(read_queries) as read_queries,
           sum(iff(not via_downstream, read_queries, 0)) as read_queries_direct,
           sum(iff(via_downstream, read_queries, 0))     as read_queries_via_downstream,
           listagg(distinct user_name, ', ')   as readers,
           listagg(distinct reader_tool, ', ') as reader_tools,
           max(last_read) as last_read
    from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_READS group by 1
) r on r.table_fqn = t.table_fqn
where not t.is_work_table;

-- Qlik pipeline tuning signals (help.qlik.com Change Processing Tuning; Qlik Replicate best practices for Snowflake):
-- apply cadence, apply statement style (SQL MERGE vs separate INSERT/UPDATE/DELETE) and file uploads per load.
-- Reads the materialized QLIK_QUERIES, so it is refreshed after it.
create table if not exists CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES as
    select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES_V where false;
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.QLIK_PIPELINE_SIGNALS_V as
with q as (
    select qlik_tool, warehouse_name, start_time, query_type,
           -- the statement that applies a batch: COPY for Replicate (bulk load of the net changes), MERGE for Talend Cloud
           iff((qlik_tool = 'Qlik Replicate' and query_type = 'COPY') or (qlik_tool = 'Qlik Talend Cloud' and query_type = 'MERGE'), true, false) as is_apply
    from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES
    where qlik_tool in ('Qlik Replicate', 'Qlik Talend Cloud') and warehouse_name is not null
),
gaps as (
    select qlik_tool, warehouse_name, start_time,
           datediff('second', lag(start_time) over (partition by qlik_tool, warehouse_name order by start_time), start_time) as gap_s
    from q where is_apply and start_time >= dateadd(day, -7, current_timestamp())
)
select m.qlik_tool, m.warehouse_name,
       m.merges, m.updates, m.inserts, m.deletes, m.copies, m.puts, m.removes, m.truncates,
       -- separate INSERT/UPDATE/DELETE and no MERGE = "Apply changes using SQL MERGE" is off
       (m.updates + m.inserts + m.deletes) > 0 and m.merges = 0                as separate_dml_no_merge,
       div0(m.puts, m.copies)                                                  as puts_per_copy,
       coalesce(g.applies_7d, 0)                                               as applies_7d,
       g.median_apply_gap_s_7d, g.p90_apply_gap_s_7d,
       -- separates continuous CDC (applies in most hours) from a scheduled run (a burst once a day)
       coalesce(g.apply_hours_7d, 0)                                           as apply_hours_7d,
       coalesce(g.apply_bursts_7d, 0)                                          as apply_bursts_7d
from (
    select qlik_tool, warehouse_name,
           count_if(query_type = 'MERGE') as merges, count_if(query_type = 'UPDATE') as updates,
           count_if(query_type = 'INSERT') as inserts, count_if(query_type = 'DELETE') as deletes,
           count_if(query_type = 'COPY') as copies, count_if(query_type = 'PUT_FILES') as puts,
           count_if(query_type = 'REMOVE_FILES') as removes, count_if(query_type = 'TRUNCATE_TABLE') as truncates
    from q group by 1, 2
) m
left join (
    select qlik_tool, warehouse_name, count(*) as applies_7d,
           median(gap_s) as median_apply_gap_s_7d,  -- median/percentile ignore the null first gap
           percentile_cont(0.9) within group (order by gap_s) as p90_apply_gap_s_7d,
           count(distinct date_trunc('hour', start_time)) as apply_hours_7d,
           -- a new burst starts after more than 5 minutes without an apply
           count_if(gap_s is null or gap_s > 300) as apply_bursts_7d
    from gaps group by 1, 2
) g on g.qlik_tool = m.qlik_tool and g.warehouse_name = m.warehouse_name;

-- Replicate Net Changes tables (attrep_changes*) across the account. One per running task is normal; after a
-- recoverable error Replicate can leave extra ones that its cleanup never removes (Change Processing Tuning docs).
create or replace view CORTEXSDKTESTING.QLIK_FINOPS.QLIK_NET_CHANGE_TABLES_V as
select table_catalog || '.' || table_schema || '.' || table_name   as table_fqn,
       table_catalog, table_schema, table_name, row_count, bytes,
       created, last_altered,
       datediff('day', last_altered, current_timestamp())            as days_since_change,
       last_altered < dateadd(day, -1, current_timestamp())          as is_stale
from snowflake.account_usage.tables
where deleted is null and regexp_like(table_name, '^attrep_changes.*', 'i');

-- Materialized copies queried by the semantic view. The *_V views rebuild attribution from ACCOUNT_USAGE
-- (~45 s per query), which exhausts the agent's 300 s budget after a few tool calls.
-- Refresh with: call CORTEXSDKTESTING.QLIK_FINOPS.REFRESH_QLIK_FINOPS();
create or replace procedure CORTEXSDKTESTING.QLIK_FINOPS.REFRESH_QLIK_FINOPS()
returns varchar
language sql
execute as caller
as
$$
begin
    create or replace table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES copy grants as select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES_V;
    create or replace table CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_USAGE_DAILY copy grants as
        select d.* from CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_USAGE_DAILY_V d;
    create or replace table CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_HOURLY_ACTIVITY copy grants as select * from CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_HOURLY_ACTIVITY_V;
    create or replace table CORTEXSDKTESTING.QLIK_FINOPS.CLOUD_SERVICES_DAILY copy grants as select * from CORTEXSDKTESTING.QLIK_FINOPS.CLOUD_SERVICES_DAILY_V;
    -- usage of Qlik-ingested tables (order matters: each step reads the previous table)
    create or replace table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_INGESTED_TABLES copy grants as select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_INGESTED_TABLES_V;
    create or replace table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_DOWNSTREAM copy grants as select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_DOWNSTREAM_V;
    create or replace table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_READS copy grants as select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_READS_V;
    create or replace table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_USAGE copy grants as select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_USAGE_V;
    -- Qlik pipeline tuning signals (read QLIK_QUERIES, so after it)
    create or replace table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_PIPELINE_SIGNALS copy grants as select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_PIPELINE_SIGNALS_V;
    create or replace table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_NET_CHANGE_TABLES copy grants as select * from CORTEXSDKTESTING.QLIK_FINOPS.QLIK_NET_CHANGE_TABLES_V;
    call CORTEXSDKTESTING.QLIK_FINOPS.REFRESH_WAREHOUSE_CONFIG();
    return 'refreshed at ' || current_timestamp()::varchar;
end;
$$;

call CORTEXSDKTESTING.QLIK_FINOPS.REFRESH_QLIK_FINOPS();

-- Read access for the Qlik Automate role (automate/qlik-cost-agent-review); COPY GRANTS keeps it across refreshes.
grant select on table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_PIPELINE_SIGNALS to role QLIK_RCA_AGENT_ROLE;
grant select on table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_NET_CHANGE_TABLES to role QLIK_RCA_AGENT_ROLE;
