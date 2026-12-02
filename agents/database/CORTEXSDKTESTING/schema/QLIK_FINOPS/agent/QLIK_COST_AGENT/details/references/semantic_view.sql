-- Semantic view over the Qlik cost & usage views (used by the agent's Cortex Analyst tool).
create or replace semantic view CORTEXSDKTESTING.QLIK_FINOPS.QLIK_COST_SV
  tables (
    queries as CORTEXSDKTESTING.QLIK_FINOPS.QLIK_QUERIES
      primary key (query_id)
      comment = 'One row per Snowflake query (last 45 days) with the Qlik tool that ran it and its attributed compute cost. Attributed cost excludes warehouse idle time.',
    wh_daily as CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_USAGE_DAILY
      primary key (warehouse_name, usage_date)
      comment = 'One row per warehouse per day: metered (billed) compute cost, cost attributed to each Qlik tool, idle cost, query counts, queuing and load. Use for total warehouse cost and efficiency.',
    wh_hourly as CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_HOURLY_ACTIVITY
      primary key (warehouse_name, usage_hour, qlik_tool)
      comment = 'One row per warehouse, hour and tool. Use to find which tools run on the same warehouse in the same hours (consolidation, contention).',
    wh_config as CORTEXSDKTESTING.QLIK_FINOPS.WAREHOUSE_CONFIG
      primary key (warehouse_name)
      comment = 'Current settings of each warehouse (size, type, auto-suspend), snapshotted at snapshot_at. Check before recommending size or auto-suspend changes.',
    cs_daily as CORTEXSDKTESTING.QLIK_FINOPS.CLOUD_SERVICES_DAILY
      primary key (usage_date)
      comment = 'Account-level cloud services per day. Only cloud services above 10% of daily compute is billed (adjustment column is negative).',
    tbl_usage as CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_USAGE
      primary key (table_fqn)
      comment = 'One row per business table ingested by Qlik Replicate or Qlik Talend Cloud (work tables excluded) with its downstream objects, reads in the last 45 days and usage_status. Use to answer whether the tables Qlik ingests are used.',
    tbl_downstream as CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_DOWNSTREAM
      primary key (table_fqn, object_fqn)
      comment = 'Objects (views, tables, ...) that depend on a Qlik-ingested table, from OBJECT_DEPENDENCIES, up to 3 levels. qlik_generated = created by the Qlik pipeline itself (QTC storage/transform/datamart views).',
    tbl_reads as CORTEXSDKTESTING.QLIK_FINOPS.QLIK_TABLE_READS
      primary key (table_fqn, object_fqn, reader_tool, user_name, role_name, warehouse_name, query_type)
      comment = 'Reads of a Qlik-ingested table or of its downstream objects by anyone other than the Replicate/Talend Cloud pipelines, last 45 days. Heuristic: matched on schema-qualified names in QUERY_HISTORY text (ACCESS_HISTORY is not available on this Standard edition account).',
    pipe_signals as CORTEXSDKTESTING.QLIK_FINOPS.QLIK_PIPELINE_SIGNALS
      primary key (qlik_tool, warehouse_name)
      comment = 'Qlik pipeline tuning signals per tool and warehouse: apply statement mix (MERGE vs separate INSERT/UPDATE/DELETE), file uploads (PUT) per COPY, and apply cadence over the last 7 days. Use with the qlik-pipeline-tuning skill.',
    net_change as CORTEXSDKTESTING.QLIK_FINOPS.QLIK_NET_CHANGE_TABLES
      primary key (table_fqn)
      comment = 'Replicate Net Changes tables (attrep_changes*) in the account. One per running task is normal; stale ones (no change for > 1 day) can be leftovers from recoverable errors that Replicate does not clean up.'
  )
  relationships (
    daily_to_config as wh_daily (warehouse_name) references wh_config (warehouse_name),
    downstream_to_usage as tbl_downstream (table_fqn) references tbl_usage (table_fqn),
    reads_to_usage as tbl_reads (table_fqn) references tbl_usage (table_fqn)
  )
  facts (
    queries.elapsed_s as elapsed_s comment = 'Total elapsed seconds',
    queries.execution_s as execution_s comment = 'Execution seconds',
    queries.compilation_s as compilation_s comment = 'Compilation seconds',
    queries.queued_s as queued_s comment = 'Seconds queued (overload + provisioning + repair)',
    queries.queued_overload_s as queued_overload_s comment = 'Seconds queued because the warehouse was overloaded',
    queries.bytes_scanned as bytes_scanned,
    queries.bytes_spilled as bytes_spilled comment = 'Bytes spilled to local + remote storage (sign of an undersized warehouse)',
    queries.credits_attributed as credits_attributed comment = 'Compute credits attributed to the query (excludes idle)',
    queries.cost_usd as cost_usd comment = 'Attributed cost in USD',
    queries.credits_cloud_services as credits_cloud_services comment = 'Cloud services credits used by the query (compilation, metadata). Not all is billed.',
    queries.queued_provisioning_s as queued_provisioning_s comment = 'Seconds waiting for the warehouse to resume/provision (cold start; rises when auto-suspend is lowered)',
    queries.bytes_spilled_local as bytes_spilled_local comment = 'Bytes spilled to local disk (mild memory pressure)',
    queries.bytes_spilled_remote as bytes_spilled_remote comment = 'Bytes spilled to remote storage (severe: warehouse too small for the query)',
    queries.partitions_scanned as partitions_scanned,
    queries.partitions_total as partitions_total,
    queries.percentage_scanned_from_cache as percentage_scanned_from_cache comment = 'Fraction (0-1) of scanned bytes read from the warehouse local cache (lost when the warehouse suspends)',
    wh_daily.credits_metered as credits_metered comment = 'Compute credits billed for the warehouse that day',
    wh_daily.cost_metered_usd as cost_metered_usd,
    wh_daily.credits_idle as credits_idle comment = 'Metered credits not attributed to any query (idle / auto-suspend wait)',
    wh_daily.cost_idle_usd as cost_idle_usd,
    wh_daily.credits_attributed_all as credits_attributed_all,
    wh_daily.credits_replicate as credits_replicate,
    wh_daily.credits_talend_cloud as credits_talend_cloud,
    wh_daily.credits_qlik_analytics as credits_qlik_analytics,
    wh_daily.cost_replicate_usd as cost_replicate_usd,
    wh_daily.cost_talend_cloud_usd as cost_talend_cloud_usd,
    wh_daily.cost_qlik_analytics_usd as cost_qlik_analytics_usd,
    wh_daily.queries_all as queries_all,
    wh_daily.queries_replicate as queries_replicate,
    wh_daily.queries_talend_cloud as queries_talend_cloud,
    wh_daily.queries_qlik_analytics as queries_qlik_analytics,
    wh_daily.execution_s_all as execution_s_all,
    wh_daily.execution_s_qlik as execution_s_qlik,
    wh_daily.queued_s_all as queued_s_all,
    wh_daily.queued_s_non_qlik as queued_s_non_qlik comment = 'Queued seconds of non-Qlik queries on the warehouse (possible impact of Qlik load)',
    wh_daily.bytes_spilled as bytes_spilled comment = 'Bytes spilled by all queries on the warehouse that day',
    wh_daily.avg_running as avg_running comment = 'Average running query load (WAREHOUSE_LOAD_HISTORY)',
    wh_daily.avg_queued_load as avg_queued_load,
    wh_daily.max_queued_load as max_queued_load,
    wh_daily.credits_qlik as credits_qlik comment = 'Credits attributed to all Qlik tools that day',
    wh_daily.qlik_share as qlik_share comment = 'Qlik share of the day''s attributed credits (allocation key for idle cost)',
    wh_daily.credits_idle_qlik as credits_idle_qlik comment = 'Idle credits allocated to Qlik: idle credits x Qlik share of attributed credits, per day',
    wh_daily.cost_idle_qlik_usd as cost_idle_qlik_usd,
    wh_daily.credits_cloud_services as credits_cloud_services comment = 'Cloud services credits used on the warehouse that day (before the 10% adjustment)',
    wh_daily.credits_cloud_services_qlik as credits_cloud_services_qlik,
    wh_daily.queries_metadata_qlik as queries_metadata_qlik comment = 'Qlik SHOW/USE/ALTER SESSION/COMMIT statements',
    wh_daily.bytes_spilled_local_qlik as bytes_spilled_local_qlik,
    wh_daily.bytes_spilled_remote_qlik as bytes_spilled_remote_qlik,
    wh_daily.queries_spilling_qlik as queries_spilling_qlik comment = 'Qlik queries that spilled to local or remote storage',
    wh_daily.bytes_scanned_qlik as bytes_scanned_qlik,
    wh_daily.bytes_scanned_from_cache_qlik as bytes_scanned_from_cache_qlik,
    wh_daily.partitions_scanned_qlik as partitions_scanned_qlik comment = 'Partitions scanned by Qlik queries (capped per query at the table total)',
    wh_daily.partitions_total_qlik as partitions_total_qlik,
    wh_daily.queued_provisioning_s_qlik as queued_provisioning_s_qlik,
    wh_daily.queued_s_qlik as queued_s_qlik,
    wh_daily.elapsed_s_qlik as elapsed_s_qlik,
    wh_daily.credits_saved_suspend_60 as credits_saved_suspend_60 comment = 'Credits the whole warehouse would have saved that day with AUTO_SUSPEND = 60 s, simulated from the real gaps between queries incl. the 60 s minimum billed per resume; capped at idle credits',
    wh_daily.cost_saved_suspend_60_usd as cost_saved_suspend_60_usd,
    wh_daily.cost_saved_suspend_60_qlik_usd as cost_saved_suspend_60_qlik_usd comment = 'Qlik part of the simulated saving (same allocation key as Qlik idle cost)',
    wh_daily.resumes_added_suspend_60 as resumes_added_suspend_60 comment = 'Extra warehouse resumes (cold starts) a 60 s auto-suspend would cause that day',
    wh_config.statement_timeout_s as statement_timeout_s comment = 'Current STATEMENT_TIMEOUT_IN_SECONDS (default 172800 = 48 h)',
    wh_config.statement_queued_timeout_s as statement_queued_timeout_s comment = 'Current STATEMENT_QUEUED_TIMEOUT_IN_SECONDS (0 = disabled)',
    tbl_usage.row_count as row_count,
    tbl_usage.bytes as bytes,
    tbl_usage.qlik_writes as qlik_writes comment = 'Qlik write statements on the table in the window',
    tbl_usage.downstream_objects as downstream_objects comment = 'All dependent objects (incl. ones generated by the Qlik pipeline)',
    tbl_usage.downstream_non_qlik as downstream_non_qlik comment = 'Dependent objects outside the Qlik pipeline',
    tbl_usage.read_queries as read_queries comment = 'Queries that read the table or one of its downstream objects',
    tbl_usage.read_queries_direct as read_queries_direct,
    tbl_usage.read_queries_via_downstream as read_queries_via_downstream,
    tbl_downstream.level as level comment = 'Dependency depth from the Qlik table (1 = direct)',
    tbl_reads.reads as read_queries,
    cs_daily.cs_credits_compute as credits_compute,
    cs_daily.cs_credits_cloud_services as credits_cloud_services,
    cs_daily.cs_credits_adjustment as credits_cloud_services_adjustment,
    cs_daily.cs_credits_billed as credits_cloud_services_billed,
    cs_daily.cs_cost_billed_usd as cost_cloud_services_billed_usd,
    wh_config.auto_suspend_s as auto_suspend_s comment = 'Current AUTO_SUSPEND in seconds',
    pipe_signals.merges as merges, pipe_signals.updates as updates, pipe_signals.inserts as inserts, pipe_signals.deletes as deletes,
    pipe_signals.copies as copies, pipe_signals.puts as puts comment = 'PUT_FILES statements (file uploads to the stage)',
    pipe_signals.removes as removes, pipe_signals.truncates as truncates,
    pipe_signals.puts_per_copy as puts_per_copy comment = 'File uploads per COPY load; many small files point to a low Max file size on the Replicate Snowflake endpoint',
    pipe_signals.applies_7d as applies_7d comment = 'Apply statements (COPY for Replicate, MERGE for Talend Cloud) in the last 7 days',
    pipe_signals.median_apply_gap_s_7d as median_apply_gap_s_7d comment = 'Median seconds between applies, last 7 days (Replicate default batching is 1-30 s)',
    pipe_signals.p90_apply_gap_s_7d as p90_apply_gap_s_7d,
    pipe_signals.apply_hours_7d as apply_hours_7d comment = 'Distinct hours with applies in the last 7 days (168 = continuous CDC; about 7 = one scheduled run a day)',
    pipe_signals.apply_bursts_7d as apply_bursts_7d comment = 'Separate apply bursts (more than 5 minutes apart) in the last 7 days',
    net_change.nc_row_count as row_count, net_change.nc_bytes as bytes,
    net_change.nc_days_since_change as days_since_change comment = 'Days since the net changes table last changed',
    wh_hourly.hourly_queries as queries,
    wh_hourly.hourly_execution_s as execution_s,
    wh_hourly.hourly_queued_s as queued_s,
    wh_hourly.hourly_credits as credits_attributed,
    wh_hourly.hourly_cost_usd as cost_usd
  )
  dimensions (
    queries.query_id as query_id,
    queries.start_time as start_time,
    queries.usage_date as usage_date comment = 'Day the query started',
    queries.qlik_tool as qlik_tool
      with synonyms = ('tool', 'application', 'source tool')
      comment = 'Tool that ran the query: Qlik Replicate, Qlik Talend Cloud, Qlik Analytics (Qlik Sense direct query / ODBC loads) or Other',
    queries.is_qlik as is_qlik comment = 'True when run by any Qlik tool',
    queries.user_name as user_name,
    queries.role_name as role_name,
    queries.client_application_id as client_application_id comment = 'Driver and version (ODBC = Replicate, JDBC = Talend Cloud pipelines)',
    queries.warehouse_name as warehouse_name with synonyms = ('warehouse', 'wh'),
    queries.warehouse_size as warehouse_size,
    queries.database_name as database_name,
    queries.schema_name as schema_name,
    queries.query_type as query_type,
    queries.operation_category as operation_category comment = 'Load, Apply changes, Metadata/session, DDL, Select, Other',
    queries.execution_status as execution_status,
    queries.query_text_sample as query_text_sample,
    queries.query_parameterized_hash as query_parameterized_hash comment = 'Groups repeated query patterns',
    wh_daily.d_warehouse_name as warehouse_name with synonyms = ('warehouse', 'wh'),
    wh_daily.d_usage_date as usage_date,
    wh_hourly.h_warehouse_name as warehouse_name,
    wh_hourly.usage_hour as usage_hour,
    wh_hourly.h_qlik_tool as qlik_tool,
    wh_hourly.h_warehouse_size as warehouse_size,
    wh_config.c_warehouse_name as warehouse_name,
    wh_config.current_warehouse_size as warehouse_size comment = 'Current size (X-Small, Small, ...)',
    wh_config.warehouse_type as warehouse_type,
    wh_config.auto_resume as auto_resume,
    wh_config.owner as owner,
    wh_config.snapshot_at as snapshot_at comment = 'When the settings were captured',
    wh_config.resource_monitor as resource_monitor comment = 'Resource monitor on the warehouse (null = none)',
    wh_config.statement_timeout_level as statement_timeout_level comment = 'Where the timeout is set (WAREHOUSE, ACCOUNT, or null = default)',
    wh_config.generation as generation comment = 'Warehouse generation (1 or 2)',
    wh_config.resource_constraint as resource_constraint comment = 'Resource constraint, e.g. STANDARD_GEN_2 (Gen2 standard) or MEMORY_16X (Snowpark-optimized)',
    wh_config.tags as tags comment = 'Object tags on the warehouse (null = untagged, no cost attribution by tag)',
    cs_daily.cs_usage_date as usage_date,
    tbl_usage.u_qlik_tool as qlik_tool comment = 'Qlik Replicate or Qlik Talend Cloud',
    tbl_usage.table_fqn as table_fqn with synonyms = ('ingested table', 'target table', 'replicated table') comment = 'DATABASE.SCHEMA.TABLE written by Qlik',
    tbl_usage.table_catalog as table_catalog,
    tbl_usage.table_schema as table_schema,
    tbl_usage.table_name as table_name,
    tbl_usage.table_exists as table_exists,
    tbl_usage.last_qlik_write as last_qlik_write,
    tbl_usage.last_read as last_read comment = 'Last read of the table or its downstream objects (null = never in the window)',
    tbl_usage.readers as readers comment = 'Users that read it',
    tbl_usage.reader_tools as reader_tools,
    tbl_usage.usage_status as usage_status comment = 'Used (read) | Referenced only (downstream objects, no reads) | Unused (no downstream objects outside the Qlik pipeline, no reads)',
    tbl_downstream.d_table_fqn as table_fqn,
    tbl_downstream.object_fqn as object_fqn comment = 'Dependent object DATABASE.SCHEMA.NAME',
    tbl_downstream.object_type as object_type,
    tbl_downstream.qlik_generated as qlik_generated,
    tbl_reads.r_table_fqn as table_fqn,
    tbl_reads.r_object_fqn as object_fqn comment = 'Object that was read (the table itself or a downstream object)',
    tbl_reads.via_downstream as via_downstream,
    tbl_reads.reader_tool as reader_tool comment = 'Qlik Analytics or Other',
    tbl_reads.user_name as user_name,
    tbl_reads.role_name as role_name,
    tbl_reads.r_warehouse_name as warehouse_name,
    tbl_reads.first_read as first_read,
    tbl_reads.r_last_read as last_read,
    pipe_signals.p_qlik_tool as qlik_tool,
    pipe_signals.p_warehouse_name as warehouse_name,
    pipe_signals.separate_dml_no_merge as separate_dml_no_merge comment = 'True when the tool runs separate INSERT/UPDATE/DELETE and no MERGE (Apply changes using SQL MERGE is off)',
    net_change.nc_table_fqn as table_fqn,
    net_change.nc_table_catalog as table_catalog, net_change.nc_table_schema as table_schema, net_change.nc_table_name as table_name,
    net_change.nc_created as created, net_change.nc_last_altered as last_altered,
    net_change.nc_is_stale as is_stale comment = 'No change for more than 1 day: possibly left over by Replicate after a recoverable error'
  )
  metrics (
    queries.query_count as count(queries.query_id),
    queries.total_cost_usd as sum(queries.cost_usd) comment = 'Attributed query cost in USD (excludes idle)',
    queries.total_credits as sum(queries.credits_attributed),
    queries.avg_execution_s as avg(queries.execution_s),
    queries.total_execution_hours as sum(queries.execution_s) / 3600,
    queries.total_queued_s as sum(queries.queued_s),
    queries.pct_queries_queued as count_if(queries.queued_s > 0) / nullif(count(queries.query_id), 0)
      comment = 'Share of queries that waited in queue',
    queries.total_gb_spilled as sum(queries.bytes_spilled) / power(1024, 3),
    queries.failed_queries as count_if(queries.execution_status <> 'SUCCESS'),
    queries.failed_query_pct as count_if(queries.execution_status <> 'SUCCESS') / nullif(count(queries.query_id), 0)
      comment = 'Share of queries that failed (WAF COST-3: failed queries still consume credits)',
    queries.total_cloud_services_credits as sum(queries.credits_cloud_services),
    queries.cache_hit_pct as sum(queries.bytes_scanned * coalesce(queries.percentage_scanned_from_cache, 0)) / nullif(sum(queries.bytes_scanned), 0)
      comment = 'Byte-weighted share of scanned data served from the warehouse cache',
    queries.partitions_scanned_pct as sum(least(queries.partitions_scanned, queries.partitions_total)) / nullif(sum(queries.partitions_total), 0)
      comment = 'Partitions scanned / total (high on large tables = poor pruning)',
    queries.spilling_queries as count_if(queries.bytes_spilled > 0),
    queries.remote_spill_gb as sum(queries.bytes_spilled_remote) / power(1024, 3),
    queries.total_queued_provisioning_s as sum(queries.queued_provisioning_s),
    wh_daily.warehouse_cost_usd as sum(wh_daily.cost_metered_usd) comment = 'Billed compute cost of the warehouse in USD',
    wh_daily.warehouse_credits as sum(wh_daily.credits_metered),
    wh_daily.idle_cost_usd as sum(wh_daily.cost_idle_usd),
    wh_daily.idle_pct as sum(wh_daily.credits_idle) / nullif(sum(wh_daily.credits_metered), 0)
      comment = 'Share of billed credits not used by any query (high = lower auto-suspend or consolidate)',
    wh_daily.replicate_cost_usd as sum(wh_daily.cost_replicate_usd),
    wh_daily.talend_cloud_cost_usd as sum(wh_daily.cost_talend_cloud_usd),
    wh_daily.qlik_analytics_cost_usd as sum(wh_daily.cost_qlik_analytics_usd),
    wh_daily.qlik_share_of_attributed as (sum(wh_daily.credits_replicate) + sum(wh_daily.credits_talend_cloud) + sum(wh_daily.credits_qlik_analytics)) / nullif(sum(wh_daily.credits_attributed_all), 0)
      comment = 'THE Qlik share of a warehouse: share of its attributed query credits driven by Qlik tools. Use this (not execution share) whenever a share of cost or idle is needed.',
    wh_daily.qlik_execution_share as sum(wh_daily.execution_s_qlik) / nullif(sum(wh_daily.execution_s_all), 0)
      comment = 'Share of execution time from Qlik. Use only for load/impact questions, never to allocate cost.',
    wh_daily.qlik_attributed_cost_usd as sum(wh_daily.cost_replicate_usd + wh_daily.cost_talend_cloud_usd + wh_daily.cost_qlik_analytics_usd),
    wh_daily.qlik_idle_cost_usd as sum(wh_daily.cost_idle_qlik_usd)
      comment = 'Idle cost allocated to Qlik (daily idle x daily Qlik share of attributed credits)',
    wh_daily.qlik_allocated_cost_usd as sum(wh_daily.cost_replicate_usd + wh_daily.cost_talend_cloud_usd + wh_daily.cost_qlik_analytics_usd + wh_daily.cost_idle_qlik_usd)
      comment = 'Qlik attributed cost + Qlik share of idle cost: the headline Qlik cost of a warehouse',
    wh_daily.qlik_active_days as count(distinct iff(wh_daily.credits_qlik > 0 or wh_daily.queries_replicate + wh_daily.queries_talend_cloud + wh_daily.queries_qlik_analytics > 0, wh_daily.d_usage_date, null))
      comment = 'Days with any Qlik activity on the warehouse',
    wh_daily.non_qlik_queued_s as sum(wh_daily.queued_s_non_qlik),
    wh_daily.avg_running_load as avg(wh_daily.avg_running),
    wh_daily.peak_queued_load as max(wh_daily.max_queued_load),
    wh_daily.active_days as count(distinct wh_daily.d_usage_date),
    wh_daily.qlik_cloud_services_credits as sum(wh_daily.credits_cloud_services_qlik)
      comment = 'Cloud services credits used by Qlik queries (before the account 10% adjustment)',
    wh_daily.qlik_cloud_services_pct_of_compute as sum(wh_daily.credits_cloud_services_qlik) / nullif(sum(wh_daily.credits_metered), 0)
      comment = 'Qlik cloud services credits as a share of the warehouse compute credits',
    wh_daily.qlik_metadata_queries as sum(wh_daily.queries_metadata_qlik),
    wh_daily.qlik_cache_hit_pct as sum(wh_daily.bytes_scanned_from_cache_qlik) / nullif(sum(wh_daily.bytes_scanned_qlik), 0)
      comment = 'Byte-weighted cache hit rate of Qlik queries. High = auto-suspend cuts would lose a useful cache',
    wh_daily.qlik_partitions_scanned_pct as sum(wh_daily.partitions_scanned_qlik) / nullif(sum(wh_daily.partitions_total_qlik), 0)
      comment = 'Partitions scanned / total for Qlik queries (pruning efficiency; lower is better)',
    wh_daily.qlik_spilling_queries as sum(wh_daily.queries_spilling_qlik),
    wh_daily.qlik_local_spill_gb as sum(wh_daily.bytes_spilled_local_qlik) / power(1024, 3),
    wh_daily.qlik_remote_spill_gb as sum(wh_daily.bytes_spilled_remote_qlik) / power(1024, 3)
      comment = 'Remote spilling by Qlik queries: any amount means a downsize would hurt; consider upsizing',
    wh_daily.qlik_queued_provisioning_s as sum(wh_daily.queued_provisioning_s_qlik)
      comment = 'Seconds Qlik queries waited for warehouse resume (cold starts)',
    wh_daily.suspend60_saved_credits as sum(wh_daily.credits_saved_suspend_60)
      comment = 'THE auto-suspend saving (whole warehouse) for AUTO_SUSPEND = 60 s: simulated from real query gaps incl. resume cost. Use this, never a percentage of idle cost',
    wh_daily.suspend60_saved_usd as sum(wh_daily.cost_saved_suspend_60_usd),
    wh_daily.suspend60_qlik_saved_usd as sum(wh_daily.cost_saved_suspend_60_qlik_usd)
      comment = 'Qlik part of the simulated auto-suspend saving',
    wh_daily.suspend60_resumes_added as sum(wh_daily.resumes_added_suspend_60),
    wh_daily.credits_last_7d as sum(iff(wh_daily.d_usage_date > current_date() - 7, wh_daily.credits_metered, 0))
      comment = 'Billed credits in the last 7 days (recent run rate)',
    wh_daily.credits_prev_7d as sum(iff(wh_daily.d_usage_date <= current_date() - 7 and wh_daily.d_usage_date > current_date() - 14, wh_daily.credits_metered, 0))
      comment = 'Billed credits in the 7 days before that',
    wh_daily.qlik_queued_pct_of_elapsed as sum(wh_daily.queued_s_qlik) / nullif(sum(wh_daily.elapsed_s_qlik), 0)
      comment = 'Share of Qlik elapsed time spent queued',
    cs_daily.account_cloud_services_pct as sum(cs_daily.cs_credits_cloud_services) / nullif(sum(cs_daily.cs_credits_compute), 0)
      comment = 'Account cloud services as a share of compute (WAF COST-4; above 10% is billed)',
    cs_daily.account_cloud_services_billed_credits as sum(cs_daily.cs_credits_billed),
    cs_daily.account_cloud_services_billed_usd as sum(cs_daily.cs_cost_billed_usd),
    tbl_usage.ingested_tables as count(tbl_usage.table_fqn),
    tbl_usage.used_tables as count_if(tbl_usage.read_queries > 0) comment = 'Tables read directly or through downstream objects',
    tbl_usage.unused_tables as count_if(tbl_usage.read_queries = 0 and tbl_usage.downstream_non_qlik = 0),
    tbl_usage.referenced_only_tables as count_if(tbl_usage.read_queries = 0 and tbl_usage.downstream_non_qlik > 0),
    tbl_usage.pct_tables_used as count_if(tbl_usage.read_queries > 0) / nullif(count(tbl_usage.table_fqn), 0),
    tbl_usage.total_table_reads as sum(tbl_usage.read_queries),
    tbl_usage.ingested_gb as sum(tbl_usage.bytes) / power(1024, 3),
    wh_hourly.hourly_total_cost_usd as sum(wh_hourly.hourly_cost_usd),
    wh_hourly.active_hours as count(distinct wh_hourly.usage_hour),
    wh_hourly.tools_active as count(distinct wh_hourly.h_qlik_tool)
  )
  comment = 'Qlik Replicate / Qlik Talend Cloud / Qlik Analytics query cost attribution and warehouse efficiency (Snowflake ACCOUNT_USAGE, last 45 days, up to ~3h latency).'
  ai_verified_queries (
    replicate_warehouses as (
      question 'What warehouses are being used by Qlik Replicate?'
      sql 'select warehouse_name, count(*) as queries, sum(cost_usd) as attributed_cost_usd, min(start_time) as first_seen, max(start_time) as last_seen from __queries where qlik_tool = ''Qlik Replicate'' group by warehouse_name order by queries desc'
    ),
    cost_by_tool as (
      question 'How much cost is each Qlik tool driving?'
      sql 'select qlik_tool, warehouse_name, count(*) as queries, sum(credits_attributed) as credits, sum(cost_usd) as attributed_cost_usd from __queries where is_qlik group by qlik_tool, warehouse_name order by attributed_cost_usd desc'
    ),
    warehouse_summary as (
      question 'Summarize usage across all warehouses'
      sql 'select d_warehouse_name as warehouse_name, sum(cost_metered_usd) as billed_cost_usd, sum(cost_idle_usd) as idle_cost_usd, sum(credits_idle) / nullif(sum(credits_metered), 0) as idle_pct, sum(cost_replicate_usd) as replicate_cost_usd, sum(cost_talend_cloud_usd) as talend_cloud_cost_usd, sum(cost_qlik_analytics_usd) as qlik_analytics_cost_usd, sum(credits_qlik) / nullif(sum(credits_attributed_all), 0) as qlik_share_of_attributed, sum(cost_idle_qlik_usd) as qlik_idle_cost_usd, sum(cost_replicate_usd + cost_talend_cloud_usd + cost_qlik_analytics_usd + cost_idle_qlik_usd) as qlik_allocated_cost_usd, sum(queries_all) as queries, sum(queued_s_all) as queued_s from __wh_daily group by d_warehouse_name order by billed_cost_usd desc'
    ),
    qlik_cost_allocated as (
      question 'How much does Qlik cost per warehouse including idle time?'
      sql 'select d_warehouse_name as warehouse_name, sum(credits_metered) as billed_credits, sum(cost_metered_usd) as billed_cost_usd, sum(credits_qlik) / nullif(sum(credits_attributed_all), 0) as qlik_share, sum(cost_replicate_usd + cost_talend_cloud_usd + cost_qlik_analytics_usd) as qlik_attributed_cost_usd, sum(cost_idle_qlik_usd) as qlik_idle_cost_usd, sum(cost_replicate_usd + cost_talend_cloud_usd + cost_qlik_analytics_usd + cost_idle_qlik_usd) as qlik_allocated_cost_usd from __wh_daily group by d_warehouse_name having sum(credits_qlik) > 0 order by qlik_allocated_cost_usd desc'
    ),
    qlik_observed_window as (
      question 'Over which dates is each Qlik tool active?'
      sql 'select qlik_tool, min(start_time) as first_seen, max(start_time) as last_seen, count(distinct usage_date) as active_days, count(*) as queries from __queries where is_qlik group by qlik_tool order by qlik_tool'
    ),
    qlik_roles as (
      question 'Which roles and users do the Qlik tools use on each warehouse?'
      sql 'select qlik_tool, warehouse_name, role_name, user_name, count(*) as queries from __queries where is_qlik group by qlik_tool, warehouse_name, role_name, user_name order by qlik_tool, queries desc'
    ),
    warehouse_settings as (
      question 'What are the current size and auto-suspend settings of the warehouses Qlik uses?'
      sql 'select c_warehouse_name as warehouse_name, current_warehouse_size as warehouse_size, auto_suspend_s, snapshot_at from __wh_config order by warehouse_name'
    ),
    warehouse_guardrails as (
      question 'Do the Qlik warehouses have cost guardrails (resource monitor, statement timeout, tags)?'
      sql 'select c.c_warehouse_name as warehouse_name, c.resource_monitor, c.statement_timeout_s, c.statement_timeout_level, c.statement_queued_timeout_s, c.tags, c.snapshot_at from __wh_config c where c.c_warehouse_name in (select d_warehouse_name from __wh_daily group by d_warehouse_name having sum(credits_qlik) > 0 or sum(queries_replicate + queries_talend_cloud + queries_qlik_analytics) > 0) order by warehouse_name'
    ),
    qlik_cloud_services as (
      question 'How much cloud services do Qlik metadata statements cost?'
      sql 'select d_warehouse_name as warehouse_name, sum(queries_metadata_qlik) as qlik_metadata_queries, sum(credits_cloud_services_qlik) as qlik_cloud_services_credits, sum(credits_cloud_services_qlik) / nullif(sum(credits_metered), 0) as qlik_cs_pct_of_compute from __wh_daily group by d_warehouse_name having sum(credits_cloud_services_qlik) > 0 order by qlik_cloud_services_credits desc'
    ),
    account_cloud_services as (
      question 'How much cloud services is billed on the account?'
      sql 'select sum(cs_credits_compute) as compute_credits, sum(cs_credits_cloud_services) as cloud_services_credits, sum(cs_credits_cloud_services) / nullif(sum(cs_credits_compute), 0) as cloud_services_pct, sum(cs_credits_billed) as billed_cloud_services_credits, sum(cs_cost_billed_usd) as billed_cloud_services_usd from __cs_daily'
    ),
    qlik_tables_used as (
      question 'Are the tables ingested by Qlik used?'
      sql 'select u_qlik_tool as qlik_tool, usage_status, count(*) as tables, sum(downstream_objects) as downstream_objects, sum(downstream_non_qlik) as downstream_non_qlik, sum(read_queries) as read_queries, sum(bytes) / power(1024, 3) as gb, max(last_read) as last_read from __tbl_usage group by u_qlik_tool, usage_status order by qlik_tool, usage_status'
    ),
    qlik_unused_tables as (
      question 'List the Qlik-ingested tables that are not used'
      sql 'select u_qlik_tool as qlik_tool, table_fqn, row_count, bytes, qlik_writes, last_qlik_write, downstream_objects, downstream_non_qlik from __tbl_usage where read_queries = 0 order by qlik_tool, table_fqn'
    ),
    qlik_tables_without_downstream as (
      question 'Which Qlik-ingested tables have no downstream objects?'
      sql 'select u_qlik_tool as qlik_tool, table_fqn, row_count, last_qlik_write from __tbl_usage where downstream_objects = 0 order by qlik_tool, table_fqn'
    ),
    qlik_table_downstream as (
      question 'What objects are downstream of the tables ingested by Qlik?'
      sql 'select d_table_fqn as table_fqn, object_fqn, object_type, level, qlik_generated from __tbl_downstream order by table_fqn, level, object_fqn'
    ),
    qlik_table_readers as (
      question 'Who reads the tables ingested by Qlik?'
      sql 'select r_table_fqn as table_fqn, r_object_fqn as object_fqn, via_downstream, reader_tool, user_name, role_name, sum(reads) as read_queries, max(r_last_read) as last_read from __tbl_reads group by r_table_fqn, r_object_fqn, via_downstream, reader_tool, user_name, role_name order by read_queries desc'
    ),
    qlik_impact as (
      question 'Are Qlik queries impacting the warehouses they run on?'
      sql 'select d_warehouse_name as warehouse_name, sum(execution_s_qlik) / nullif(sum(execution_s_all), 0) as qlik_execution_share, sum(queued_s_non_qlik) as non_qlik_queued_s, avg(avg_running) as avg_running_load, max(max_queued_load) as peak_queued_load, sum(bytes_spilled) / power(1024, 3) as gb_spilled from __wh_daily where queries_replicate + queries_talend_cloud + queries_qlik_analytics > 0 group by d_warehouse_name order by qlik_execution_share desc'
    ),
    auto_suspend_savings as (
      question 'How much would lowering auto-suspend to 60 seconds save on the Qlik warehouses?'
      sql 'select d.d_warehouse_name as warehouse_name, c.auto_suspend_s, sum(d.credits_metered) as billed_credits, sum(d.credits_saved_suspend_60) as saved_credits, sum(d.cost_saved_suspend_60_usd) as saved_usd, sum(d.cost_saved_suspend_60_qlik_usd) as qlik_saved_usd, sum(d.credits_saved_suspend_60) / nullif(sum(d.credits_metered), 0) as saved_pct_of_billed, sum(d.resumes_added_suspend_60) as resumes_added, sum(iff(d.d_usage_date > current_date() - 7, d.credits_saved_suspend_60, 0)) as saved_credits_last_7d from __wh_daily d join __wh_config c on c.c_warehouse_name = d.d_warehouse_name group by d.d_warehouse_name, c.auto_suspend_s having sum(d.credits_qlik) > 0 order by saved_usd desc'
    ),
    cost_trend_7d as (
      question 'How has the cost of the Qlik warehouses changed over the last week?'
      sql 'select d_warehouse_name as warehouse_name, sum(iff(d_usage_date > current_date() - 7, credits_metered, 0)) as credits_last_7d, sum(iff(d_usage_date <= current_date() - 7 and d_usage_date > current_date() - 14, credits_metered, 0)) as credits_prev_7d, sum(iff(d_usage_date > current_date() - 7, credits_metered, 0)) * 30 / 7 as credits_30d_run_rate, sum(iff(d_usage_date > current_date() - 7, queries_replicate, 0)) as replicate_queries_last_7d, sum(iff(d_usage_date > current_date() - 7, queries_talend_cloud, 0)) as talend_cloud_queries_last_7d from __wh_daily group by d_warehouse_name having sum(credits_qlik) > 0 order by credits_last_7d desc'
    ),
    qlik_pipeline_signals as (
      question 'Are Qlik Replicate and Talend Cloud tuned for Snowflake (apply batching, SQL MERGE, file size)?'
      sql 'select p_qlik_tool as qlik_tool, p_warehouse_name as warehouse_name, merges, updates, inserts, deletes, copies, puts, puts_per_copy, separate_dml_no_merge, applies_7d, apply_hours_7d, apply_bursts_7d, median_apply_gap_s_7d, p90_apply_gap_s_7d from __pipe_signals where merges + updates + inserts + deletes + copies >= 100 order by qlik_tool, applies_7d desc'
    ),
    qlik_net_change_tables as (
      question 'Are there leftover Replicate net changes (attrep_changes) tables?'
      sql 'select nc_table_catalog as table_catalog, nc_table_schema as table_schema, nc_table_name as table_name, nc_row_count as row_count, nc_bytes as bytes, nc_created as created, nc_last_altered as last_altered, nc_days_since_change as days_since_change, nc_is_stale as is_stale from __net_change order by is_stale desc, days_since_change desc'
    ),
    qlik_performance as (
      question 'How do Qlik queries perform on each warehouse (spilling, cache, pruning, queuing)?'
      sql 'select d_warehouse_name as warehouse_name, sum(queries_replicate + queries_talend_cloud + queries_qlik_analytics) as qlik_queries, sum(queries_spilling_qlik) as spilling_queries, sum(bytes_spilled_local_qlik) / power(1024, 3) as local_spill_gb, sum(bytes_spilled_remote_qlik) / power(1024, 3) as remote_spill_gb, sum(bytes_scanned_from_cache_qlik) / nullif(sum(bytes_scanned_qlik), 0) as cache_hit_pct, sum(partitions_scanned_qlik) / nullif(sum(partitions_total_qlik), 0) as partitions_scanned_pct, sum(queued_provisioning_s_qlik) as queued_provisioning_s, sum(queued_s_qlik) / nullif(sum(elapsed_s_qlik), 0) as queued_pct_of_elapsed, sum(elapsed_s_qlik) as elapsed_s from __wh_daily group by d_warehouse_name having sum(queries_replicate + queries_talend_cloud + queries_qlik_analytics) > 0 order by elapsed_s desc'
    ),
    qlik_recurring_patterns as (
      question 'What are the most expensive recurring Qlik query patterns?'
      sql 'select qlik_tool, warehouse_name, query_parameterized_hash, any_value(query_text_sample) as sample_text, count(*) as runs, sum(cost_usd) as attributed_cost_usd, avg(execution_s) as avg_execution_s, sum(bytes_spilled) / power(1024, 3) as gb_spilled, sum(bytes_scanned * coalesce(percentage_scanned_from_cache, 0)) / nullif(sum(bytes_scanned), 0) as cache_hit_pct, sum(least(partitions_scanned, partitions_total)) / nullif(sum(partitions_total), 0) as partitions_scanned_pct from __queries where is_qlik group by qlik_tool, warehouse_name, query_parameterized_hash order by attributed_cost_usd desc limit 15'
    ),
    warehouse_sizing as (
      question 'Are the Qlik warehouses sized correctly?'
      sql 'select c.c_warehouse_name as warehouse_name, c.current_warehouse_size as warehouse_size, c.warehouse_type, c.generation, c.resource_constraint, c.auto_suspend_s, sum(d.bytes_spilled_remote_qlik) / power(1024, 3) as qlik_remote_spill_gb, sum(d.queries_spilling_qlik) as qlik_spilling_queries, max(d.max_queued_load) as peak_queued_load, avg(d.avg_running) as avg_running_load, sum(d.credits_idle) / nullif(sum(d.credits_metered), 0) as idle_pct from __wh_config c join __wh_daily d on d.d_warehouse_name = c.c_warehouse_name group by c.c_warehouse_name, c.current_warehouse_size, c.warehouse_type, c.generation, c.resource_constraint, c.auto_suspend_s having sum(d.credits_qlik) > 0 order by warehouse_name'
    )
  );

-- CREATE OR REPLACE drops grants: re-apply the Qlik Automate role's read access
-- (automate/qlik-cost-agent-review; approved 2026-12-01).
grant select on semantic view CORTEXSDKTESTING.QLIK_FINOPS.QLIK_COST_SV to role QLIK_RCA_AGENT_ROLE;
grant select on table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_PIPELINE_SIGNALS to role QLIK_RCA_AGENT_ROLE;
grant select on table CORTEXSDKTESTING.QLIK_FINOPS.QLIK_NET_CHANGE_TABLES to role QLIK_RCA_AGENT_ROLE;
