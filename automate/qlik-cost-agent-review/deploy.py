"""Create or update the "QLIK_COST_AGENT optimization review" Qlik Automate automation.

Env vars (inject from the CoCo secret store, never hard-code):
  QLIK_HOST      e.g. https://partner-engineering-saas.us.qlikcloud.com
  QLIK_API_KEY   Qlik Cloud API key of the automation owner
  SNOWFLAKE_PAT  optional. Without it, the Snowflake Authorization header is copied from the Call URL
                 block of the automation AUTH_SOURCE_AUTOMATION_ID (default: "RCA Agent"), so the
                 token stays inside Qlik. Its user's default role must be able to use QLIK_COST_AGENT.
"""
import copy
import json
import os
import pathlib
import sys
import urllib.error
import urllib.request

NAME = "QLIK_COST_AGENT optimization review"
DESCRIPTION = ("Weekly: asks the Snowflake Cortex Agent CORTEXSDKTESTING.QLIK_FINOPS.QLIK_COST_AGENT "
               "for optimization recommendations on the warehouses Qlik uses. Results are in the run history.")
# Monday 08:00 New York, weekly. Same shape the tenant returns for scheduled automations:
# interval -2 means "use the RRULE recurrence".
SCHEDULE = {"startAt": "2026-12-07 08:00:00", "stopAt": None, "interval": -2,
            "timezone": "America/New_York",
            "recurrence": "RRULE:FREQ=WEEKLY;INTERVAL=1;BYDAY=MO;BYHOUR=08;BYMINUTE=00;BYSECOND=00"}

host = os.environ["QLIK_HOST"].rstrip("/")
key = os.environ["QLIK_API_KEY"]
pat = os.environ.get("SNOWFLAKE_PAT")
AUTH_SOURCE = os.environ.get("AUTH_SOURCE_AUTOMATION_ID", "ca64eecd-90ab-4f18-a700-006c0964b947")


def api(method, path, body=None):
    req = urllib.request.Request(host + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Authorization": "Bearer " + key, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path} -> {e.code} {e.read().decode()[:500]}")


def call_url_auth(automation_id):
    """Authorization header value of the first Call URL block of another automation."""
    for block in api("GET", f"/api/v1/automations/{automation_id}")["workspace"]["blocks"]:
        if block["type"] == "CallUrlBlock":
            headers = next(i["value"] for i in block["inputs"] if i["id"] == "headers")
            items = headers.items() if isinstance(headers, dict) else ((h["key"], h["value"]) for h in headers)
            for k, v in items:
                if k.lower() == "authorization" and v:
                    return v
    sys.exit(f"no Authorization header in a Call URL block of automation {automation_id}")


auth = "Bearer " + pat if pat else call_url_auth(AUTH_SOURCE)
workspace = json.loads((pathlib.Path(__file__).parent / "qlik-cost-agent-review.workspace.json").read_text())
deployed = copy.deepcopy(workspace)
for block in deployed["blocks"]:
    for inp in block["inputs"]:
        if block["type"] == "CallUrlBlock" and inp["id"] == "headers":
            for h in inp["value"]:
                if h["key"] == "Authorization":
                    h["value"] = auth

existing = [a for a in api("GET", "/api/v1/automations?limit=100")["data"] if a["name"] == NAME]
body = {"name": NAME, "description": DESCRIPTION, "workspace": deployed, "state": "available",
        "runMode": "scheduled", "schedules": [SCHEDULE]}
if existing:
    aid = existing[0]["id"]
    api("PUT", f"/api/v1/automations/{aid}", body)
    print("updated", aid)
else:
    aid = api("POST", "/api/v1/automations", body)["id"]
    print("created", aid)
print(f"{host}/automations/{aid}/editor")
