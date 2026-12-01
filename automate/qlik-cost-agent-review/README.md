# Qlik Automate: QLIK_COST_AGENT reviews

Two scheduled Qlik Automate automations that ask the Snowflake Cortex Agent
`CORTEXSDKTESTING.QLIK_FINOPS.QLIK_COST_AGENT` a fixed question every week. The answers are kept in
each automation's run history.

| Automation | Asks for | Schedule (America/New_York) |
|---|---|---|
| QLIK_COST_AGENT optimization review | Optimization recommendations with savings and performance risk for the warehouses Qlik uses | Monday 08:00 |
| QLIK_COST_AGENT unused ingested tables | Tables ingested by Qlik Replicate / Talend Cloud with no downstream objects outside the Qlik pipeline and no reads, by tool and schema; referenced-only tables; removal steps in the Qlik task (never DROP TABLE) | Monday 08:15 |

Both use the same flow:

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
| `qlik-cost-agent-review.workspace.json` | Optimization review workspace. The `Authorization` header is blank on purpose. |
| `qlik-unused-tables.workspace.json` | Unused ingested tables workspace (same blocks, different question). |
| `deploy.py` | Creates or updates either automation (`python3 deploy.py [optimization-review|unused-tables]`) and fills the header. |

## Deployed

- On `partner-engineering-saas.us.qlikcloud.com`, editor at `/automations/<id>/editor`:
  - optimization review `ce6302c8-623f-4020-9a12-bb3924aab536`: first run 2026-12-07 08:00, test run 2026-12-01 finished in 52 s.
  - unused ingested tables `83c796b2-eae0-47e3-95e3-0355bd1c6cc4`: first run 2026-12-07 08:15, test run 2026-12-01 finished in 36 s.
    Same question asked directly on 2026-12-01: all 90 Qlik-ingested business tables unused, none referenced only.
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
