# Qlik Automate: QLIK_COST_AGENT optimization review

A scheduled Qlik Automate automation that asks the Snowflake Cortex Agent
`CORTEXSDKTESTING.QLIK_FINOPS.QLIK_COST_AGENT` for optimization recommendations on the
warehouses Qlik uses. The recommendations are kept in the automation's run history.

```
Start (weekly, Monday 08:00 America/New_York)
  -> Output: run header
  -> Call URL: POST /api/v2/databases/CORTEXSDKTESTING/schemas/QLIK_FINOPS/agents/QLIK_COST_AGENT:run
       (stream=false, PAT auth)
  -> Filter List: keep only the text parts of the response
       -> Output: recommendations
```

The agent's data is refreshed every 6 hours by `REFRESH_QLIK_FINOPS_TASK`, so Monday's run uses
data at most 6 hours old. The agent uses its `qlik-cost-savings` and `qlik-performance-check`
skills. Every recommendation is a proposal only: the automation changes nothing in Snowflake.

## Files

| File | Description |
|---|---|
| `qlik-cost-agent-review.workspace.json` | Importable workspace. The `Authorization` header is blank on purpose. |
| `deploy.py` | Creates or updates the automation through the Qlik REST API and fills the header from `SNOWFLAKE_PAT`. |

## Deployed

- Automation `ce6302c8-623f-4020-9a12-bb3924aab536` on `partner-engineering-saas.us.qlikcloud.com`
  (editor: `/automations/ce6302c8-623f-4020-9a12-bb3924aab536/editor`). First scheduled run 2026-12-07
  08:00 America/New_York. Test run 2026-12-01: finished in 52 s.
- Auth: the Call URL block reuses the Authorization header of the **RCA Agent** automation
  (`ca64eecd-...`), a PAT of `QLIK_RCA_SVC` with role `QLIK_RCA_AGENT_ROLE`. `deploy.py` copies it
  inside Qlik, so the token never touches this repo. Both automations share that token: when it is
  rotated, update RCA Agent first, then re-run `deploy.py`.
- Grants to `QLIK_RCA_AGENT_ROLE` (by `QLIK_DATA_INTEGRATION_ROLE`, 2026-12-01): USAGE on database
  `CORTEXSDKTESTING`, schema `QLIK_FINOPS`, agent `QLIK_COST_AGENT`, warehouse `COMPUTE`; SELECT on
  semantic view `QLIK_COST_SV` and its 8 tables; READ on stage `AGENT_SKILLS`.
  `REFRESH_QLIK_FINOPS()` rebuilds the tables with `COPY GRANTS`, so the grants survive the refresh.

## Prerequisites (for a fresh deploy)

- A valid Qlik Cloud API key for the automation owner.
- A Snowflake PAT whose role can use the agent, either the one in the RCA Agent automation (default)
  or a dedicated one passed as `SNOWFLAKE_PAT`. A PAT can't create PATs for its own user, so create a
  dedicated one from Snowsight:
  ```sql
  ALTER USER SERVICE_CANJOS ADD PROGRAMMATIC ACCESS TOKEN QLIK_COST_AGENT_AUTOMATION
    ROLE_RESTRICTION = 'QLIK_DATA_INTEGRATION_ROLE' DAYS_TO_EXPIRY = 90;
  ```

## Deploy

```bash
QLIK_HOST=https://partner-engineering-saas.us.qlikcloud.com QLIK_API_KEY=... python3 deploy.py
```
Inject `QLIK_API_KEY` (and optionally `SNOWFLAKE_PAT`) from a secret store. Re-running updates the
automation of the same name.

## Verify

Run the automation once from the editor (scheduled automations can't be started with
`actions/execute`; use `POST /api/v1/automations/{id}/runs` with `{"context": "editor"}`) and open the run history. The output should show the header line
and the agent's numbered recommendations. A 401 from Snowflake means the PAT expired or lacks the
role. An empty output means the agent returned no text; check the Call URL block's raw response.

## Notes

- The agent run takes about 2-4 minutes; the Call URL timeout is 300 s.
- `automations_censor_data` is on for the Call URL block to limit what the run logs keep. The PAT
  is still stored in the automation itself, so anyone who can edit the automation can read it.
