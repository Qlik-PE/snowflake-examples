"""Build the PDF briefing for the Qlik Replicate / Qlik Talend Cloud PM.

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
    canvas.drawString(18 * mm, 10 * mm, "Qlik workloads on Snowflake: cost and usage review  |  2026-12-01")
    canvas.drawRightString(A4[0] - 18 * mm, 10 * mm, f"Page {doc.page}")
    canvas.restoreState()


doc = SimpleDocTemplate(str(OUT), pagesize=A4, leftMargin=18 * mm, rightMargin=18 * mm,
                        topMargin=16 * mm, bottomMargin=18 * mm,
                        title="Qlik workloads on Snowflake: cost and usage review",
                        author="Partner Engineering")
W = doc.width
story = []

story += [Paragraph("Qlik workloads on Snowflake: cost and usage review", H1),
          Paragraph("For: Product Management, Qlik Replicate and Qlik Talend Cloud &nbsp;|&nbsp; "
                    "Date: 2026-12-01 &nbsp;|&nbsp; Account: Snowflake AYFRZOA-QLIK (Standard edition) "
                    "&nbsp;|&nbsp; Data window: 2026-10-17 to 2026-12-01 (45 days)", SMALL),
          Spacer(1, 8)]

story += [Paragraph("Summary", H2), Paragraph(
    "We built a Snowflake Cortex Agent that tells which Snowflake costs are driven by Qlik Replicate, "
    "Qlik Talend Cloud (QTC) and Qlik Analytics, how efficiently those warehouses run, and whether the "
    "tables Qlik ingests are used. Two Qlik Application Automations now ask the agent every Monday and keep "
    "the answers in their run history. Their first outputs are copied in the appendices.", BODY), Spacer(1, 4)]
for t in [
    "<b>Idle time dominates.</b> 95-98% of what the Qlik warehouses bill is idle time after short bursts of work "
    "(auto-suspend 300 s). Shortening auto-suspend to 60 s could save up to <b>$194 (72.5 credits)</b> over 45 days, "
    "an upper bound with a cache trade-off.",
    "<b>Replicate spreads one service user over four warehouses</b> (LOAD_WH, COMPUTE, AGENTS_WH, CORTEX). Pointing the "
    "Replicate target endpoint at one warehouse would remove most of its idle cost on the others "
    "(up to $124, overlapping the item above).",
    "<b>None of the 90 business tables ingested by Replicate (49) and QTC (41) is used</b> in the window: no downstream "
    "objects outside the Qlik pipeline and no reads. Several are rewritten hundreds of times (CDC), and some pipelines "
    "look duplicated.",
    "<b>Neither Replicate nor QTC sets a Snowflake QUERY_TAG</b> (0 of 23,126 and 0 of 9,259 queries), so their cost "
    "can only be identified from query-text signatures.",
    "Nothing was changed on the account: every recommendation is a proposal.",
]:
    story.append(Paragraph(t, BODY, bulletText="•"))
    story.append(Spacer(1, 2))

story += [Paragraph("What we did", H2)]
steps = [
    ["Step", "What", "Why"],
    ["1. Classify", "Every query of the last 45 days is tagged with the Qlik tool that ran it, per session: "
     "Replicate = ODBC sessions using attrep_ tables/stages or PUT from the Replicate folder; QTC = JDBC sessions "
     "running pipeline statements on *__internal schemas, ASSET_STATE__ tables, hdr__ columns; Qlik Analytics = "
     "Qlik Sense direct query tag or Qlik service users.",
     "No query tags, so attribution needs signatures."],
    ["2. Allocate cost", "Attributed credits (QUERY_ATTRIBUTION_HISTORY) per tool; idle = metered - attributed, "
     "allocated to Qlik by its daily share of attributed credits. Headline: Qlik allocated cost = attributed + "
     "share of idle.", "Attributed cost alone hides ~95% of the bill."],
    ["3. Check guardrails", "Warehouse settings snapshot: size, generation, auto-suspend, resource monitor, "
     "statement timeouts, tags (Snowflake Well-Architected Framework cost checks COST-2/3/4/7/9).",
     "Risk controls, not savings."],
    ["4. Check performance", "Per warehouse: cache hit, partition pruning, local/remote spilling, queuing, "
     "cold-start (provisioning) wait.", "Validates that a cost cut won't slow Qlik."],
    ["5. Table usage", "Targets parsed from Qlik write statements (work tables and attrep_changes* excluded); "
     "downstream objects from OBJECT_DEPENDENCIES (3 levels, QTC's own views flagged); reads from query text.",
     "Answers: are the tables Qlik ingests used?"],
    ["6. Agent", "Semantic view QLIK_COST_SV + Cortex Agent QLIK_COST_AGENT with 3 agent skills adapted from the "
     "Snowflake CoCo skills cost-intelligence, workload-performance-analysis and warehouse.",
     "Natural-language answers with fixed method and rules."],
    ["7. Automate", "Data refreshed every 6 hours by a serverless task; two weekly Qlik Application Automations "
     "call the agent REST API and keep the answers in their run history.", "Recurring review without a person."],
]
story += [grid(steps, [0.15 * W, 0.6 * W, 0.25 * W]), Spacer(1, 6)]

story += [KeepTogether([Paragraph("Architecture and assets", H2), architecture(W),
                        Paragraph("Figure 1. Data flow: Qlik workloads run SQL on Snowflake; views and tables turn ACCOUNT_USAGE into cost and usage facts; the agent answers through the semantic view and its skills; two weekly automations call it over REST and keep the answers in their run history.", CAPTION)])]

assets = [
    ["Asset", "Type", "Purpose"],
    ["CORTEXSDKTESTING.QLIK_FINOPS", "Schema", "All objects below"],
    ["QLIK_QUERIES, WAREHOUSE_USAGE_DAILY, WAREHOUSE_HOURLY_ACTIVITY, CLOUD_SERVICES_DAILY", "Tables (+ *_V views)",
     "Per-query attribution; per warehouse and day cost, idle, performance; hourly overlap; cloud services"],
    ["QLIK_INGESTED_TABLES, QLIK_TABLE_DOWNSTREAM, QLIK_TABLE_READS, QLIK_TABLE_USAGE", "Tables (+ *_V views)",
     "Table usage: targets, dependent objects, readers, status"],
    ["WAREHOUSE_CONFIG", "Table", "Warehouse settings snapshot (SHOW WAREHOUSES / PARAMETERS, tags)"],
    ["REFRESH_QLIK_FINOPS(), REFRESH_WAREHOUSE_CONFIG()", "Procedures", "Rebuild the tables from the views"],
    ["REFRESH_QLIK_FINOPS_TASK", "Serverless task", "Every 6 hours, XSMALL max"],
    ["QLIK_COST_SV", "Semantic view", "Metrics, relationships and 19 verified queries for Cortex Analyst"],
    ["QLIK_COST_AGENT", "Cortex Agent", "Orchestration rules + 3 skills; 15 sample questions"],
    ["AGENT_SKILLS", "Stage", "qlik-cost-savings, qlik-performance-check, qlik-warehouse-config"],
    ["QLIK_COST_AGENT optimization review (ce6302c8)", "Qlik Automation", "Weekly Mon 08:00 New York"],
    ["QLIK_COST_AGENT unused ingested tables (83c796b2)", "Qlik Automation", "Weekly Mon 08:15 New York"],
]
story += [grid(assets, [0.45 * W, 0.17 * W, 0.38 * W]),
          Paragraph("Table 1. Assets built. Snowflake objects are in CORTEXSDKTESTING.QLIK_FINOPS.", CAPTION)]

story += [PageBreak(), Paragraph("Key numbers", H2)]
story += [bars(W, "Billed vs Qlik-allocated cost per warehouse, 45 days (USD)",
               [("LOAD_WH", 122.44, 122.07), ("COMPUTE", 126.09, 62.45), ("AGENTS_WH", 106.15, 62.89),
                ("DEMO_WH", 34.75, 2.99)], 130, lambda v: f"${v:,.2f}",
               [("Billed (whole warehouse)", SNOW_BLUE), ("Qlik allocated (attributed + share of idle)", QLIK_GREEN)]),
          Paragraph("Figure 2. From the optimization review run (Appendix A). Idle is 95.0-98.3% of billed on all four.",
                    CAPTION)]
story += [bars(W, "Possible saving by lowering auto-suspend 300 s -> 60 s (USD, upper bound)",
               [("LOAD_WH", 116.01, 92.81), ("COMPUTE", 61.62, 49.29), ("AGENTS_WH", 62.00, 49.60),
                ("DEMO_WH", 2.87, 2.30)], 130, lambda v: f"${v:,.2f}",
               [("Qlik idle cost", AMBER), ("Estimated saving (80% of it)", QLIK_GREEN)]),
          Paragraph("Figure 3. Cache trade-off: Qlik reads 89-99% of its data from cache on LOAD_WH, COMPUTE and "
                    "AGENTS_WH; a shorter suspend drops it between bursts.", CAPTION)]
story += [bars(W, "Qlik-ingested tables per schema: ingested vs used",
               [("Repl. CORTEX1", 7, 0), ("Repl. CORTEX2", 7, 0), ("Repl. HR", 7, 0), ("Repl. dbo", 13, 0),
                ("Repl. public", 15, 0), ("QTC datamart", 5, 0), ("QTC storage", 18, 0),
                ("QTC storage SHARED", 18, 0)], 20, lambda v: f"{v:.0f}",
               [("Ingested business tables", SNOW_BLUE), ("Used (read or downstream outside Qlik)", QLIK_GREEN)]),
          Paragraph("Figure 4. From the unused ingested tables run (Appendix B). QTC tables have 2-6 downstream views "
                    "each, all generated by QTC itself.", CAPTION)]

story += [Paragraph("Observations for Replicate and Qlik Talend Cloud", H2)]
for t in [
    "<b>Set a Snowflake QUERY_TAG</b> (task / project / pipeline name) on Replicate and QTC sessions. Today 0% of their "
    "queries carry one, so customers can't attribute Qlik cost without parsing query text. Qlik Sense direct query "
    "already does this.",
    "<b>Warehouse sprawl:</b> one Replicate service user ran on four warehouses in five active days. Each extra warehouse "
    "adds its own idle tail. Guidance or a default of one warehouse per target endpoint would help.",
    "<b>Idle after bursts:</b> CDC applies and metadata statements (about 5,000 SHOW/USE/ALTER SESSION on LOAD_WH) keep "
    "warehouses awake for short work. Batching applies or a recommended auto-suspend for Qlik warehouses would cut idle cost.",
    "<b>Unused targets keep costing:</b> tables nobody reads still get hundreds of CDC applies (dbo.Categories, "
    "public.category ~550 each). A per-table usage signal in the Replicate / QTC console would let owners prune them.",
    "<b>Duplicate pipelines:</b> HR, CORTEX1 and CORTEX2 hold the same 7 tables; WORKSHOPDB and WORKSHOPDB_SHARED the same "
    "18 storage tables.",
]:
    story.append(Paragraph(t, BODY, bulletText="•"))
    story.append(Spacer(1, 2))

story += [Paragraph("Caveats", H2)]
for t in [
    "Standard edition has no ACCESS_HISTORY or GET_LINEAGE: reads are matched on schema-qualified names in query text. "
    "Dynamic SQL, extracts held outside Snowflake and data shares are invisible. \"Unused\" means no evidence of use in "
    "45 days.",
    "Savings are estimates and upper bounds for the window. Replicate has only 5 active days, so no monthly projection.",
    "LOAD_WH was resized from X-Small to Small on 2026-12-01 13:19 (by CANJOS in Snowsight); the run outputs reflect "
    "the new size.",
    "This is a partner demo account: absolute amounts are small; the patterns are what matter.",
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
