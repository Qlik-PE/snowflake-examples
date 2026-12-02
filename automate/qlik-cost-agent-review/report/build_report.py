"""Build the PDF proposal (Cortex Code / Cortex Agents integration) for the Qlik Replicate / QTC PM.

Inputs: the Output-block text of the two Qlik Automate runs, as markdown files
(optimization.md, unused.md), pulled from GET /api/v1/automations/{id}/runs/{runId}/logs?type=debug.

  uv run --with reportlab python3 build_report.py <dir-with-md-files> <output.pdf>
"""
import re
import sys
from pathlib import Path

from reportlab.graphics.shapes import Drawing, Line, Polygon, Rect, String
from reportlab.lib import colors
from reportlab.lib.enums import TA_LEFT
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle, getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.platypus import (KeepTogether, PageBreak, Paragraph, Preformatted, SimpleDocTemplate,
                                Spacer, Table, TableStyle)

SRC, OUT = Path(sys.argv[1]), Path(sys.argv[2])

QLIK_GREEN = colors.HexColor("#009845")
SNOW_BLUE = colors.HexColor("#29B5E8")
DARK = colors.HexColor("#1F2A37")
GREY = colors.HexColor("#6B7280")
LIGHT = colors.HexColor("#F3F4F6")
AMBER = colors.HexColor("#F59E0B")

ss = getSampleStyleSheet()
H1 = ParagraphStyle("H1", parent=ss["Heading1"], fontSize=17, textColor=DARK, spaceAfter=6)
H2 = ParagraphStyle("H2", parent=ss["Heading2"], fontSize=13, textColor=DARK, spaceBefore=10, spaceAfter=4)
H3 = ParagraphStyle("H3", parent=ss["Heading3"], fontSize=10.5, textColor=DARK, spaceBefore=6, spaceAfter=2)
BODY = ParagraphStyle("B", parent=ss["BodyText"], fontSize=9, leading=12.2, alignment=TA_LEFT)
SMALL = ParagraphStyle("S", parent=BODY, fontSize=7.6, leading=9.6)
CELL = ParagraphStyle("C", parent=BODY, fontSize=7.4, leading=9.2)
CELLH = ParagraphStyle("CH", parent=CELL, textColor=colors.white, fontName="Helvetica-Bold")
CAPTION = ParagraphStyle("Cap", parent=SMALL, textColor=GREY, spaceBefore=2, spaceAfter=8)
RUNHDR = ParagraphStyle("RH", parent=BODY, fontName="Helvetica-Bold", textColor=QLIK_GREEN)


def inline(text):
    """Markdown inline (**bold**, `code`, *italic*) to ReportLab markup."""
    text = text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    text = re.sub(r"`([^`]+)`", r'<font face="Courier" size="7.6">\1</font>', text)
    text = re.sub(r"\*\*([^*]+)\*\*", r"<b>\1</b>", text)
    text = re.sub(r"(?<![\w*])\*([^*]+)\*(?![\w*])", r"<i>\1</i>", text)
    return text


def grid(rows, widths=None, header=True, style=CELL):
    data = [[Paragraph(inline(c), CELLH if header and i == 0 else style) for c in r] for i, r in enumerate(rows)]
    t = Table(data, colWidths=widths, repeatRows=1 if header else 0)
    cmds = [("GRID", (0, 0), (-1, -1), 0.3, colors.HexColor("#D1D5DB")),
            ("VALIGN", (0, 0), (-1, -1), "TOP"),
            ("LEFTPADDING", (0, 0), (-1, -1), 3), ("RIGHTPADDING", (0, 0), (-1, -1), 3),
            ("TOPPADDING", (0, 0), (-1, -1), 2), ("BOTTOMPADDING", (0, 0), (-1, -1), 2)]
    if header:
        cmds += [("BACKGROUND", (0, 0), (-1, 0), DARK)]
        cmds += [("BACKGROUND", (0, i), (-1, i), LIGHT) for i in range(2, len(rows), 2)]
    t.setStyle(TableStyle(cmds))
    return t


def markdown(md, width):
    """Render the agent's markdown (paragraphs, nested bullets, numbered items, pipe tables)."""
    out, lines, i = [], md.splitlines(), 0
    while i < len(lines):
        line = lines[i]
        s = line.strip()
        if not s:
            i += 1
            continue
        if s.startswith("```"):
            code = []
            i += 1
            while i < len(lines) and not lines[i].strip().startswith("```"):
                code.append(lines[i].strip())
                i += 1
            i += 1
            out += [Preformatted("\n".join(code), ParagraphStyle("code", parent=SMALL, fontName="Courier",
                                                                   fontSize=7, leading=9, leftIndent=24)), Spacer(1, 3)]
            continue
        if s.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                cells = [c.strip() for c in lines[i].strip().strip("|").split("|")]
                if not all(re.fullmatch(r":?-{2,}:?", c) for c in cells):
                    rows.append(cells)
                i += 1
            n = len(rows[0])
            out += [grid(rows, [width / n] * n), Spacer(1, 4)]
            continue
        indent = len(line) - len(line.lstrip(" "))
        m_b = re.match(r"[-*]\s+(.*)", s)
        m_n = re.match(r"(\d+)\.\s+(.*)", s)
        if m_b or m_n:
            level = indent // 2 + (0 if m_n else 1)
            bullet = f"{m_n.group(1)}." if m_n else ("•" if level <= 1 else "–")
            text = m_n.group(2) if m_n else m_b.group(1)
            st = ParagraphStyle("li", parent=BODY, leftIndent=8 + 10 * level, bulletIndent=10 * level, spaceBefore=1)
            out.append(Paragraph(inline(text), st, bulletText=bullet))
        elif i == 0 and " - 20" in s:
            out.append(Paragraph(inline(s), RUNHDR))
        else:
            out.append(Paragraph(inline(s), BODY))
        out.append(Spacer(1, 2))
        i += 1
    return out


def box(d, x, y, w, h, title, lines=(), fill=LIGHT, stroke=DARK, title_color=DARK):
    d.add(Rect(x, y, w, h, fillColor=fill, strokeColor=stroke, strokeWidth=0.8, rx=3, ry=3))
    d.add(String(x + w / 2, y + h - 11, title, fontName="Helvetica-Bold", fontSize=7.6,
                 textAnchor="middle", fillColor=title_color))
    for k, t in enumerate(lines):
        d.add(String(x + w / 2, y + h - 22 - 9 * k, t, fontName="Helvetica", fontSize=6.4,
                     textAnchor="middle", fillColor=GREY))


def arrow(d, x1, y1, x2, y2, label=None, color=DARK):
    d.add(Line(x1, y1, x2, y2, strokeColor=color, strokeWidth=0.9))
    import math
    a = math.atan2(y2 - y1, x2 - x1)
    p = [x2, y2, x2 - 5 * math.cos(a - 0.4), y2 - 5 * math.sin(a - 0.4),
         x2 - 5 * math.cos(a + 0.4), y2 - 5 * math.sin(a + 0.4)]
    d.add(Polygon(p, fillColor=color, strokeColor=color))
    if label:
        d.add(String((x1 + x2) / 2 + 2, (y1 + y2) / 2 + 3, label, fontName="Helvetica-Oblique",
                     fontSize=6, fillColor=GREY))


def architecture(width):
    d = Drawing(width, 318)
    col = (width - 40) / 3
    xs = [10 + k * (col + 10) for k in range(3)]
    # lanes
    d.add(Rect(0, 250, width, 66, fillColor=colors.HexColor("#ECFDF5"), strokeColor=None))
    d.add(String(6, 306, "Qlik workloads", fontName="Helvetica-Bold", fontSize=7, fillColor=QLIK_GREEN))
    d.add(Rect(0, 62, width, 182, fillColor=colors.HexColor("#EFF9FD"), strokeColor=None))
    d.add(String(width - 6, 233, "Snowflake AYFRZOA-QLIK, CORTEXSDKTESTING.QLIK_FINOPS", textAnchor="end",
                 fontName="Helvetica-Bold", fontSize=7, fillColor=SNOW_BLUE))
    d.add(Rect(0, 0, width, 56, fillColor=colors.HexColor("#ECFDF5"), strokeColor=None))
    d.add(String(6, 46, "Qlik Cloud tenant partner-engineering-saas: Qlik Application Automation",
                 fontName="Helvetica-Bold", fontSize=7, fillColor=QLIK_GREEN))
    for x, (t, l) in zip(xs, [("Qlik Replicate", ["ODBC, SERVICE_CANJOS", "23,126 queries, 4 warehouses"]),
                              ("Qlik Talend Cloud", ["JDBC, PRESALES_DEMO + 1", "9,259 queries, 2 warehouses"]),
                              ("Qlik Analytics", ["ODBC, SVC_QLIK_DOVETAIL + 1", "1,950 queries, 2 warehouses"])]):
        box(d, x, 256, col, 40, t, l, fill=colors.white, stroke=QLIK_GREEN, title_color=QLIK_GREEN)
    # row 1: sources -> views -> tables
    box(d, xs[0], 170, col, 52, "Warehouses + ACCOUNT_USAGE",
        ["QUERY_HISTORY, QUERY_ATTRIBUTION", "METERING, LOAD_HISTORY", "OBJECT_DEPENDENCIES, SESSIONS"],
        fill=colors.white)
    box(d, xs[1], 170, col, 52, "Views *_V",
        ["classify sessions per Qlik tool", "allocate idle cost, performance", "table usage (downstream, reads)"],
        fill=colors.white)
    box(d, xs[2], 170, col, 52, "8 materialized tables",
        ["REFRESH_QLIK_FINOPS()", "serverless task every 6 h", "(COPY GRANTS)"], fill=colors.white)
    # row 2: skills stage -> agent <- semantic view
    box(d, xs[0], 80, col, 60, "Stage AGENT_SKILLS",
        ["qlik-cost-savings", "qlik-performance-check", "qlik-warehouse-config",
         "(adapted from Snowflake CoCo skills)"], fill=colors.white)
    box(d, xs[1], 80, col, 60, "Cortex Agent QLIK_COST_AGENT",
        ["Cortex Analyst tool on QLIK_COST_SV", "+ 3 agent skills", "rules: proposals only,", "never DROP TABLE"],
        fill=colors.white, stroke=SNOW_BLUE)
    box(d, xs[2], 80, col, 60, "Semantic view QLIK_COST_SV",
        ["allocated / idle cost, guardrails", "cache, spilling, queuing", "unused tables", "19 verified queries"],
        fill=colors.white)
    # automations
    box(d, xs[0] + 20, 6, col + 20, 32, "Optimization review", ["weekly Monday 08:00 New York"],
        fill=colors.white, stroke=QLIK_GREEN, title_color=QLIK_GREEN)
    box(d, xs[2] - 40, 6, col + 20, 32, "Unused ingested tables", ["weekly Monday 08:15 New York"],
        fill=colors.white, stroke=QLIK_GREEN, title_color=QLIK_GREEN)
    for k, x in enumerate(xs):
        arrow(d, x + col / 2, 256, xs[0] + col * (0.25 + 0.25 * k), 222, "SQL" if k == 0 else None)
    arrow(d, xs[0] + col, 196, xs[1], 196)
    arrow(d, xs[1] + col, 196, xs[2], 196)
    arrow(d, xs[2] + col / 2, 170, xs[2] + col / 2, 140)
    arrow(d, xs[2], 110, xs[1] + col, 110)
    arrow(d, xs[0] + col, 110, xs[1], 110)
    arrow(d, xs[0] + col / 2 + 30, 38, xs[1] + col * 0.35, 80, "REST :run", color=QLIK_GREEN)
    arrow(d, xs[2] - 40 + (col + 20) / 2 - 30, 38, xs[1] + col * 0.65, 80, color=QLIK_GREEN)
    return d


def bars(width, title, items, max_value, fmt, legend):
    """Horizontal paired bars: items = [(label, value_a, value_b)]."""
    rowh, top = 22, 18
    h = top + rowh * len(items) + 22
    d = Drawing(width, h)
    d.add(String(0, h - 10, title, fontName="Helvetica-Bold", fontSize=8, fillColor=DARK))
    x0, span = 90, width - 160
    for k, (label, a, b) in enumerate(items):
        y = h - top - rowh * (k + 1)
        d.add(String(x0 - 4, y + 7, label, fontName="Helvetica", fontSize=7, textAnchor="end"))
        d.add(Rect(x0, y + 9, span * a / max_value, 7, fillColor=SNOW_BLUE, strokeColor=None))
        d.add(Rect(x0, y + 1, span * b / max_value, 7, fillColor=QLIK_GREEN, strokeColor=None))
        d.add(String(x0 + span * a / max_value + 3, y + 10, fmt(a), fontName="Helvetica", fontSize=6.4))
        d.add(String(x0 + span * b / max_value + 3, y + 2, fmt(b), fontName="Helvetica", fontSize=6.4))
    for k, (name, c) in enumerate(legend):
        d.add(Rect(x0 + k * 150, 2, 8, 6, fillColor=c, strokeColor=None))
        d.add(String(x0 + k * 150 + 11, 2, name, fontName="Helvetica", fontSize=6.6))
    return d


def footer(canvas, doc):
    canvas.saveState()
    canvas.setFont("Helvetica", 7)
    canvas.setFillColor(GREY)
    canvas.drawString(18 * mm, 10 * mm, "Proposal: Cortex Code and Cortex Agents for Qlik Replicate and Qlik Talend Cloud  |  2026-12-01")
    canvas.drawRightString(A4[0] - 18 * mm, 10 * mm, f"Page {doc.page}")
    canvas.restoreState()


doc = SimpleDocTemplate(str(OUT), pagesize=A4, leftMargin=18 * mm, rightMargin=18 * mm,
                        topMargin=16 * mm, bottomMargin=18 * mm,
                        title="Proposal: Cortex Code and Cortex Agents for Qlik Replicate and Qlik Talend Cloud",
                        author="Partner Engineering")
W = doc.width
def target_state(width):
    """Proposed integration: what Qlik would ship, what runs in the customer's Snowflake account."""
    d = Drawing(width, 250)
    col = (width - 40) / 3
    xs = [10 + k * (col + 10) for k in range(3)]
    d.add(Rect(0, 160, width, 88, fillColor=colors.HexColor("#ECFDF5"), strokeColor=None))
    d.add(String(6, 238, "Qlik ships (proposal)", fontName="Helvetica-Bold", fontSize=7, fillColor=QLIK_GREEN))
    d.add(Rect(0, 0, width, 154, fillColor=colors.HexColor("#EFF9FD"), strokeColor=None))
    d.add(String(width - 6, 6, "Customer's Snowflake account", textAnchor="end", fontName="Helvetica-Bold",
                 fontSize=7, fillColor=SNOW_BLUE))
    box(d, xs[0], 168, col, 62, "P2  CoCo skill: qlik-finops",
        ["builds the views, semantic view,", "agent and refresh task in the", "customer account, in one session"],
        fill=colors.white, stroke=QLIK_GREEN, title_color=QLIK_GREEN)
    box(d, xs[1], 168, col, 62, "P1  Agent skills pack",
        ["Git repo of flat SKILL.md files:", "cost savings, performance check,", "warehouse config, table usage"],
        fill=colors.white, stroke=QLIK_GREEN, title_color=QLIK_GREEN)
    box(d, xs[2], 168, col, 62, "P3/P5  Qlik surfaces",
        ["Automate: Cortex Agent block", "Replicate / QTC console: cost and", "unused-table panel per task"],
        fill=colors.white, stroke=QLIK_GREEN, title_color=QLIK_GREEN)
    box(d, xs[0], 70, col, 56, "FinOps objects",
        ["views + tables over ACCOUNT_USAGE", "semantic view", "(created by CoCo)"], fill=colors.white)
    box(d, xs[1], 70, col, 56, "Cortex Agent",
        ["Cortex Analyst tool + Qlik skills", "answers cost, performance and", "table-usage questions"],
        fill=colors.white, stroke=SNOW_BLUE)
    box(d, xs[2], 70, col, 56, "Qlik pipelines with QUERY_TAG (P4)",
        ["task / project / pipeline name", "on every Replicate and QTC", "session: exact attribution"], fill=colors.white)
    box(d, xs[1], 8, col, 40, "Snowflake CoCo / Snowsight", ["admins ask the same agent", "or extend it with CoCo"],
        fill=colors.white)
    arrow(d, xs[0] + col / 2, 168, xs[0] + col / 2, 126, "creates")
    arrow(d, xs[1] + col / 2, 168, xs[1] + col / 2, 126, "attached as skills")
    arrow(d, xs[2] + 20, 168, xs[1] + col - 20, 126, "REST :run", color=QLIK_GREEN)
    arrow(d, xs[0] + col, 92, xs[1], 92)
    arrow(d, xs[2], 92, xs[1] + col, 92)
    arrow(d, xs[1] + col / 2, 48, xs[1] + col / 2, 70)
    return d


story = []

story += [Paragraph("Proposal: Snowflake Cortex Code and Cortex Agents for Qlik Replicate and Qlik Talend Cloud", H1),
          Paragraph("For: Product Management, Qlik Replicate and Qlik Talend Cloud &nbsp;|&nbsp; From: Partner "
                    "Engineering &nbsp;|&nbsp; Date: 2026-12-01 &nbsp;|&nbsp; Proof of concept on Snowflake account "
                    "AYFRZOA-QLIK (Standard edition), data window 2026-10-17 to 2026-12-01", SMALL),
          Spacer(1, 8)]

story += [Paragraph("The proposal in one paragraph", H2), Paragraph(
    "Customers running Qlik Replicate and Qlik Talend Cloud (QTC) on Snowflake ask two questions we can't answer "
    "from Qlik today: <b>what do our Qlik pipelines cost on Snowflake</b>, and <b>are the tables they ingest "
    "actually used?</b> We built a working answer in the customer's own Snowflake account using Snowflake's "
    "AI tooling: <b>Cortex Code (CoCo)</b> built the whole solution conversationally, a <b>Cortex Agent</b> with "
    "Qlik-specific skills answers the questions in plain language, and <b>Qlik Application Automation</b> asks it "
    "every week. We propose that Qlik packages this as product: a Qlik skills pack for Cortex Agents, a CoCo skill "
    "that deploys it, native Qlik surfaces that call the agent, and query tagging in Replicate and QTC.", BODY),
          Spacer(1, 4)]

story += [Paragraph("Proposed integrations, by priority", H2)]
proposals = [
    ["#", "Integration", "What it is", "Effort / dependency"],
    ["P1", "Qlik skills pack for Cortex Agents",
     "Publish the agent skills we wrote (cost savings, performance check, warehouse config) plus a table-usage "
     "skill as a Git repo of flat SKILL.md files. Customers attach them to their own Cortex Agent from a Git or "
     "stage source.", "Low: content only. Skills are working today on the PoC agent."],
    ["P2", "CoCo skill: deploy Qlik FinOps",
     "A Cortex Code skill that profiles the account, confirms the Qlik signatures, and creates the views, semantic "
     "view, agent and refresh task. This is what CoCo did for us in this PoC, made repeatable.",
     "Medium: package and test across editions (Standard vs Enterprise lineage)."],
    ["P3", "Qlik Automate: Cortex Agent block",
     "A native connector block that calls a Cortex Agent and returns its answer, replacing today's Call URL "
     "block with a PAT in a header.", "Medium: connector work; key-pair or OAuth auth."],
    ["P4", "QUERY_TAG on Replicate and QTC sessions",
     "Set task / project / pipeline name as Snowflake QUERY_TAG. Today 0 of 23,126 Replicate and 0 of 9,259 QTC "
     "queries carry one, so the agent has to infer the tool from query text.",
     "Low in product; makes P1-P3 exact per task."],
    ["P5", "Cost and usage panel in the consoles",
     "Show per task: Snowflake cost (including idle), and ingested tables with no downstream use, by calling the "
     "customer's agent over REST.", "Higher: UI work; builds on P1, P4."],
]
story += [grid(proposals, [0.05 * W, 0.2 * W, 0.5 * W, 0.25 * W]), Spacer(1, 6)]

story += [KeepTogether([Paragraph("Target state", H2), target_state(W),
                        Paragraph("Figure 1. Proposed integration. Green: what Qlik would ship. Blue: what runs in the "
                                  "customer's Snowflake account, under the customer's governance.", CAPTION)])]

story += [Paragraph("Why Cortex Agents and Cortex Code", H2)]
for t in [
    "<b>Runs where the data is.</b> Cost, query history and object dependencies live in the customer's Snowflake "
    "ACCOUNT_USAGE. The agent reads them in place; Qlik never needs a copy of the customer's billing data.",
    "<b>Plain-language answers with fixed rules.</b> The agent answers \"how much does Replicate cost us, including "
    "idle time?\" or \"which ingested tables are unused?\" through a semantic view with verified queries, and its "
    "skills enforce Qlik-specific rules (for example: savings are proposals only; never suggest DROP TABLE, remove "
    "tables from the Replicate task instead).",
    "<b>Skills carry the method.</b> Agent skills are plain markdown files. Qlik can version and ship the method "
    "(thresholds, what to check before recommending a cut) without shipping code into the customer's account.",
    "<b>CoCo builds and maintains it.</b> Every Snowflake object in this PoC was written, deployed and tested by "
    "Cortex Code in conversation, including adapting Snowflake's own CoCo skills (cost-intelligence, "
    "workload-performance-analysis, warehouse) into agent skills.",
    "<b>Callable from Qlik.</b> The agent has a REST endpoint, so Qlik Automate (and later the Replicate / QTC "
    "consoles) can ask it questions on a schedule or on demand.",
]:
    story.append(Paragraph(t, BODY, bulletText="•"))
    story.append(Spacer(1, 2))

story += [Paragraph("Proof of concept: what we built", H2), architecture(W),
          Paragraph("Figure 2. PoC as deployed: Qlik workloads run SQL on Snowflake; views and tables turn "
                    "ACCOUNT_USAGE into cost and usage facts; the agent answers through the semantic view and its "
                    "skills; two weekly automations call it over REST and keep the answers in their run history.",
                    CAPTION)]

agent_title = Paragraph("The agent", H3)
agent_rows = [
    ["Part", "Content"],
    ["Tool", "Cortex Analyst over semantic view QLIK_COST_SV: 8 tables, cost / idle / guardrail / performance / "
     "table-usage metrics, 19 verified queries."],
    ["Skills (stage AGENT_SKILLS)", "**qlik-cost-savings** (from CoCo cost-intelligence): baseline, trend, idle "
     "and auto-suspend savings, consolidation, recurring patterns, unused tables. **qlik-performance-check** "
     "(from workload-performance-analysis): cache, pruning, spilling, queuing; verdict on each proposed cut. "
     "**qlik-warehouse-config** (from warehouse + Well-Architected Framework): size, Gen2, guardrails."],
    ["Rules", "How each Qlik tool is recognized; how idle cost is allocated; no monthly figures from fewer than 7 "
     "active days; proposals only; never REVOKE or change a shared user's default warehouse; never DROP TABLE."],
    ["Sample questions (15)", "How much do Replicate and QTC cost, including idle time? Would lowering auto-suspend "
     "to 60 s hurt Qlik performance? Are the tables ingested by Qlik used? ..."],
]
story += [KeepTogether([agent_title, grid(agent_rows, [0.22 * W, 0.78 * W])]), Spacer(1, 4)]

coco_title = Paragraph("How Cortex Code built it", H3)
coco_rows = [
    ["Step", "What CoCo did in the session"],
    ["Profile", "Found who talks to Snowflake (drivers, users, query patterns) and derived the Replicate, QTC and "
     "Qlik Analytics signatures."],
    ["Model", "Wrote the views: per-session classification, idle-cost allocation, guardrail snapshot, table usage "
     "(downstream via OBJECT_DEPENDENCIES, reads via query text on Standard edition)."],
    ["Reuse skills", "Adapted Snowflake-Labs coco-skills (Well-Architected cost checks), ai-ready-data (usage and "
     "lineage checks) and three bundled CoCo skills into the agent's skills."],
    ["Deploy and test", "Created the semantic view and agent, tested every answer through SQL (DATA_AGENT_RUN) and "
     "fixed wrong ones (inconsistent shares, over-extrapolation, unsafe suggestions)."],
    ["Operate", "Materialized the views when the agent timed out, scheduled a serverless refresh, and deployed the "
     "two Qlik Automations through the Qlik REST API."],
]
story += [KeepTogether([coco_title, grid(coco_rows, [0.18 * W, 0.82 * W])]), Spacer(1, 4)]

story += [Paragraph("Assets", H3), grid(assets := [
    ["Asset", "Type", "Purpose"],
    ["QLIK_QUERIES, WAREHOUSE_USAGE_DAILY, WAREHOUSE_HOURLY_ACTIVITY, CLOUD_SERVICES_DAILY", "Tables (+ *_V views)",
     "Per-query attribution; per warehouse and day cost, idle, performance; hourly overlap; cloud services"],
    ["QLIK_INGESTED_TABLES, QLIK_TABLE_DOWNSTREAM, QLIK_TABLE_READS, QLIK_TABLE_USAGE", "Tables (+ *_V views)",
     "Table usage: targets, dependent objects, readers, status"],
    ["WAREHOUSE_CONFIG", "Table", "Warehouse settings snapshot"],
    ["REFRESH_QLIK_FINOPS(), REFRESH_QLIK_FINOPS_TASK", "Procedure, task", "Rebuild every 6 hours (serverless)"],
    ["QLIK_COST_SV", "Semantic view", "Metrics and 19 verified queries"],
    ["QLIK_COST_AGENT, AGENT_SKILLS", "Cortex Agent, stage", "Agent and its 3 skills"],
    ["Optimization review (ce6302c8), Unused ingested tables (83c796b2)", "Qlik Automations",
     "Weekly, Monday 08:00 and 08:15 New York"],
], [0.45 * W, 0.17 * W, 0.38 * W]),
    Paragraph("Table 1. Snowflake objects are in CORTEXSDKTESTING.QLIK_FINOPS.", CAPTION)]

story += [Paragraph("What the agent found (evidence)", H2), Paragraph(
    "From the two automation runs in the appendices. This is a partner demo account, so amounts are small; the "
    "patterns are what a customer would see.", BODY), Spacer(1, 4)]
story += [bars(W, "Billed vs Qlik-allocated cost per warehouse, 45 days (USD)",
               [("LOAD_WH", 122.44, 122.07), ("COMPUTE", 126.09, 62.45), ("AGENTS_WH", 106.15, 62.89),
                ("DEMO_WH", 34.75, 2.99)], 130, lambda v: f"${v:,.2f}",
               [("Billed (whole warehouse)", SNOW_BLUE), ("Qlik allocated (attributed + share of idle)", QLIK_GREEN)]),
          Paragraph("Figure 3. Idle is 95.0-98.3% of billed on all four warehouses: Qlik's real cost is mostly the "
                    "idle tail after short bursts, which attributed cost alone hides.", CAPTION)]
story += [bars(W, "Qlik-ingested tables per schema: ingested vs used",
               [("Repl. CORTEX1", 7, 0), ("Repl. CORTEX2", 7, 0), ("Repl. HR", 7, 0), ("Repl. dbo", 13, 0),
                ("Repl. public", 15, 0), ("QTC datamart", 5, 0), ("QTC storage", 18, 0),
                ("QTC storage SHARED", 18, 0)], 20, lambda v: f"{v:.0f}",
               [("Ingested business tables", SNOW_BLUE), ("Used (read or downstream outside Qlik)", QLIK_GREEN)]),
          Paragraph("Figure 4. None of the 90 tables is used; QTC's 2-6 downstream views per table are its own.",
                    CAPTION)]
for t in [
    "<b>Up to $194 (72.5 credits)</b> saving over 45 days by lowering auto-suspend from 300 s to 60 s, an upper bound; "
    "the performance skill flagged the trade-off (Qlik reads 89-99% of data from cache on three warehouses).",
    "<b>One Replicate service user ran on four warehouses</b> in five active days; consolidating its endpoint would "
    "save up to $124 (overlapping the item above).",
    "<b>Unused tables still cost:</b> dbo.Categories and public.category got ~550 CDC writes each; HR / CORTEX1 / CORTEX2 "
    "and WORKSHOPDB / WORKSHOPDB_SHARED look like duplicate pipelines.",
    "Nothing was changed on the account: every recommendation is a proposal.",
]:
    story.append(Paragraph(t, BODY, bulletText="•"))
    story.append(Spacer(1, 2))

story += [Paragraph("Lessons from building it", H2)]
for t in [
    "<b>Bundled CoCo skills can't be attached to a Cortex Agent as-is.</b> They exist only in CoCo (CLI, Desktop, "
    "Snowsight), are nested routers, and assume a free SQL tool. Agent skills must be flat SKILL.md files; we adapted "
    "them. A Qlik skills pack (P1) should be written for agents from the start.",
    "<b>Query tags would remove the hardest part.</b> Most of the modelling effort went into recognizing Qlik sessions "
    "from query text (P4).",
    "<b>Performance matters for agents.</b> Views over ACCOUNT_USAGE took ~45 s per query and exhausted the agent's "
    "budget; materializing them on a 6-hour schedule fixed it.",
    "<b>Edition matters.</b> Standard edition has no ACCESS_HISTORY or GET_LINEAGE, so reads come from query text. On "
    "Enterprise the same skill can use exact access history.",
    "<b>Auth is the friction point for Automate.</b> The Call URL block needs a PAT in a header, and a PAT can't create "
    "another PAT for its own user. A native block with key-pair or OAuth (P3) would fix both.",
]:
    story.append(Paragraph(t, BODY, bulletText="•"))
    story.append(Spacer(1, 2))

story += [Paragraph("Proposed next steps", H2)]
for t in [
    "Agree on P1 and P4 as a first slice: publish the skills pack and add QUERY_TAG to Replicate and QTC sessions.",
    "Pick two or three design-partner customers on Snowflake (one Enterprise edition) to run the CoCo deployment (P2).",
    "Scope the Automate Cortex Agent block (P3) with the Automate team, using the two PoC automations as the reference.",
]:
    story.append(Paragraph(t, BODY, bulletText="•"))
    story.append(Spacer(1, 2))

for letter, name, title, auto in [
        ("A", "optimization.md", "Optimization review", "QLIK_COST_AGENT optimization review (ce6302c8), run 8ca48eb9"),
        ("B", "unused.md", "Unused ingested tables", "QLIK_COST_AGENT unused ingested tables (83c796b2), run d14885c9")]:
    story += [PageBreak(), Paragraph(f"Appendix {letter}. Agent output: {title}", H2),
              Paragraph(f"Copied verbatim from the Output blocks of the Qlik Application Automation {auto}, "
                        "2026-12-01 test run.", CAPTION)]
    story += markdown((SRC / name).read_text(), W)

doc.build(story, onFirstPage=footer, onLaterPages=footer)
print("wrote", OUT)
