"""Executive summary PDF: "Your Snowflake runs better with Qlik" (art of the possible).

Reuses the styles and helpers of build_report.py; appendices are the agent outputs of the last two
Qlik Automate runs (optimization_v6.md, unused_v6.md).

  uv run --with reportlab python3 exec_summary.py <dir-with-md-files> <output.pdf>
"""
import sys
from pathlib import Path

# helpers (styles, inline, grid, markdown, box, arrow, footer) from the report builder
_src = (Path(__file__).parent / "build_report.py").read_text()
exec(_src[:_src.index("doc = SimpleDocTemplate")])  # noqa: S102 - our own file

from reportlab.platypus import KeepTogether, PageBreak, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

SRC, OUT = Path(sys.argv[1]), Path(sys.argv[2])
MESSAGE = "Your Snowflake runs better with Qlik"
CALLOUT = ParagraphStyle("Callout", parent=BODY, fontSize=9.5, leading=13, textColor=DARK)
TAGLINE = ParagraphStyle("Tag", parent=H1, fontSize=13, textColor=QLIK_GREEN, spaceBefore=0, spaceAfter=4)


def callout(text, color):
    t = Table([[Paragraph(text, CALLOUT)]], colWidths=[W])
    t.setStyle(TableStyle([("BACKGROUND", (0, 0), (-1, -1), colors.HexColor("#F9FAFB")),
                           ("LINEBEFORE", (0, 0), (0, -1), 3, color),
                           ("LEFTPADDING", (0, 0), (-1, -1), 8), ("RIGHTPADDING", (0, 0), (-1, -1), 8),
                           ("TOPPADDING", (0, 0), (-1, -1), 6), ("BOTTOMPADDING", (0, 0), (-1, -1), 6)]))
    return t


def reference_architecture(width):
    """Layered reference architecture: sources -> data layer -> semantic layer -> agent -> consumers."""
    d = Drawing(width, 330)
    lx, lw = 92, width - 102                     # lane label column, content area
    lanes = [  # (y, h, label, fill)
        (272, 54, "Qlik workloads", colors.HexColor("#ECFDF5")),
        (204, 62, "1. Views", colors.HexColor("#EFF9FD")),
        (148, 50, "2. Semantic view", colors.HexColor("#EFF9FD")),
        (72, 70, "3. Agent + 4. Skills", colors.HexColor("#EFF9FD")),
        (0, 66, "Consumers", colors.HexColor("#ECFDF5")),
    ]
    for y, h, label, fill in lanes:
        d.add(Rect(0, y, width, h, fillColor=fill, strokeColor=None))
        d.add(String(6, y + h / 2 - 3, label, fontName="Helvetica-Bold", fontSize=7.4,
                     fillColor=QLIK_GREEN if "Qlik" in label or label == "Consumers" else SNOW_BLUE))
    third = (lw - 20) / 3
    for k, (t, l) in enumerate([("Qlik Replicate", ["CDC into Snowflake"]),
                                ("Qlik Talend Cloud", ["pipelines, storage, data marts"]),
                                ("Qlik Analytics", ["direct query, reloads"])]):
        box(d, lx + k * (third + 10), 280, third, 38, t, l, fill=colors.white, stroke=QLIK_GREEN,
            title_color=QLIK_GREEN)
    half = (lw - 10) / 2
    box(d, lx, 210, half, 50, "SNOWFLAKE.ACCOUNT_USAGE",
        ["query, metering and load history,", "query attribution, sessions,", "object dependencies, tables"],
        fill=colors.white)
    box(d, lx + half + 10, 210, half, 50, "QLIK_FINOPS views + materialized tables",
        ["classify each query by Qlik tool, allocate idle cost,", "simulate auto-suspend, table usage, pipeline signals",
         "(refreshed every 6 h by a serverless task)"], fill=colors.white)
    box(d, lx, 152, lw, 40, "Semantic view QLIK_COST_SV",
        ["10 tables, business metrics (allocated cost, idle, savings, cache, spilling, unused tables), 23 verified queries"],
        fill=colors.white)
    box(d, lx, 78, half, 58, "Cortex Agent QLIK_COST_AGENT",
        ["Cortex Analyst tool over the semantic view", "rules: proposals only, never DROP TABLE,",
         "copy numbers from results, notify-only guardrails"], fill=colors.white, stroke=SNOW_BLUE)
    box(d, lx + half + 10, 78, half, 58, "Agent skills (stage)",
        ["qlik-cost-savings, qlik-performance-check,", "qlik-warehouse-config, qlik-pipeline-tuning",
         "(Snowflake CoCo skills + Qlik best practices)"], fill=colors.white)
    box(d, lx, 8, third, 46, "Qlik Application Automation", ["weekly optimization review,", "weekly unused-tables check"],
        fill=colors.white, stroke=QLIK_GREEN, title_color=QLIK_GREEN)
    box(d, lx + third + 10, 8, third, 46, "Snowsight / Cortex Code", ["ask the agent, extend it"],
        fill=colors.white)
    box(d, lx + 2 * (third + 10), 8, third, 46, "Future: Replicate / QTC consoles",
        ["cost and usage panel per task"], fill=colors.white, stroke=AMBER, title_color=AMBER)
    for k in range(3):
        arrow(d, lx + k * (third + 10) + third / 2, 280, lx + half * (0.3 + 0.2 * k), 260)
    arrow(d, lx + half, 235, lx + half + 10, 235)
    arrow(d, lx + half + 10 + half / 2, 210, lx + half + 10 + half / 2, 192)
    arrow(d, lx + half / 2, 152, lx + half / 2, 136)
    arrow(d, lx + half + 10, 107, lx + half, 107)
    for k in range(3):
        arrow(d, lx + k * (third + 10) + third / 2, 54, lx + half * (0.35 + 0.15 * k), 78,
              "REST" if k == 0 else None, color=QLIK_GREEN if k == 0 else DARK)
    return d


doc = SimpleDocTemplate(str(OUT), pagesize=A4, leftMargin=18 * mm, rightMargin=18 * mm,
                        topMargin=16 * mm, bottomMargin=18 * mm, title=f"{MESSAGE}: executive summary",
                        author="Partner Engineering")
W = doc.width


def exec_footer(canvas, d):
    canvas.saveState()
    canvas.setFont("Helvetica", 7)
    canvas.setFillColor(GREY)
    canvas.drawString(18 * mm, 10 * mm, f"{MESSAGE}  |  Executive summary  |  Art of the possible  |  2026-12-02")
    canvas.drawRightString(A4[0] - 18 * mm, 10 * mm, f"Page {d.page}")
    canvas.restoreState()


s = []
s += [Paragraph("Qlik FinOps agent on Snowflake: executive summary", H1),
      Paragraph(MESSAGE, TAGLINE),
      Paragraph("Partner Engineering &nbsp;|&nbsp; 2026-12-02 &nbsp;|&nbsp; Proof of concept on a partner Snowflake "
                "account (Standard edition), data window 2026-10-18 to 2026-12-02", SMALL), Spacer(1, 8)]

s += [callout("<b>Art of the possible.</b> This is a working proof of concept on one partner demo account, not a product. "
              "Its numbers are small and its detection rules were tuned on this account. It needs further refinement "
              "and an <b>early preview with a few customers</b> to validate accuracy, packaging and value before any "
              "broader release.", AMBER), Spacer(1, 8)]

s += [Paragraph("Why it matters", H2)]
for t in [
    "<b>Customers ask what Qlik costs them on Snowflake</b>, and whether the data Qlik delivers is used. Today neither "
    "product answers that.",
    "<b>The agent answers both in plain language</b>, inside the customer's own Snowflake account: cost per Qlik tool "
    "(including the idle time it causes), savings, performance risk, and unused ingested tables.",
    "<b>It turns Qlik's own best practices into action:</b> it reads how Replicate and Talend Cloud behave on Snowflake "
    "and points to the exact Qlik setting to change.",
    f"<b>For the partnership:</b> it shows that Qlik is the ingestion layer that helps customers run Snowflake "
    f"efficiently, built natively on Snowflake Cortex Agents and Cortex Code. <b>{MESSAGE}.</b>",
]:
    s += [Paragraph(t, BODY, bulletText="•"), Spacer(1, 2)]

s += [Paragraph("High-level architecture", H2)]
layers = [
    ["Layer", "What it does", "Built with"],
    ["1. Views", "Turn Snowflake usage history into Qlik facts: which tool ran each query, cost including allocated "
     "idle time, simulated auto-suspend saving, table usage and pipeline signals. Materialized every 6 hours.",
     "11 views + tables, serverless task"],
    ["2. Semantic view", "Business definitions the agent can trust: metrics, relationships and 23 verified queries.",
     "Snowflake semantic view"],
    ["3. Agent", "Answers questions with fixed rules: proposals only, numbers copied from query results, "
     "never DROP TABLE, notify-only guardrails.", "Snowflake Cortex Agent"],
    ["4. Skills", "Reusable methods: cost savings, performance check, warehouse configuration, and Qlik pipeline tuning "
     "from Qlik's documentation.", "4 agent skills, adapted from Snowflake CoCo skills"],
]
s += [grid(layers, [0.17 * W, 0.58 * W, 0.25 * W]), Spacer(1, 4),
      Paragraph("Delivery today: two weekly Qlik Application Automations call the agent and keep its answers "
                "(appendices A and B). The same agent can be used from Snowsight or Cortex Code.", BODY)]

s += [PageBreak(), KeepTogether([Paragraph("Reference architecture", H2), reference_architecture(W),
      Paragraph("Figure 1. Everything runs in the customer's Snowflake account under its own governance; Qlik calls "
                "the agent over REST. Amber: a possible future surface.", CAPTION)])]

s += [Paragraph("What the agent found on the demo account", H2)]
for t in [
    "<b>Idle time drives the cost:</b> 86-96% of what the Qlik warehouses bill is idle time. LOAD_WH cost doubled "
    "week over week (44.56 vs 21.05 credits) after Qlik Replicate started.",
    "<b>Replicate isn't tuned for Snowflake:</b> it applies changes every 8-31 s, doesn't use SQL MERGE and uploads "
    "many small files. Batching the applies is what lets auto-suspend pay off (about 68 credits, $179, over 45 days, "
    "simulated).",
    "<b>Most ingested data is unused:</b> 90 of 95 ingested tables show no use. Some pipelines look duplicated.",
    "<b>No guardrails:</b> no resource monitors or tags; the agent proposes notify-only monitors sized from the run rate.",
]:
    s += [Paragraph(t, BODY, bulletText="•"), Spacer(1, 2)]

s += [Paragraph("Next steps", H2)]
steps = [
    ["Step", "What"],
    ["Refine", "Harden detection beyond this account (Enterprise edition access history, more Qlik versions), and "
     "validate the savings model against real before/after changes."],
    ["Early preview", "Run it with 2-3 design-partner customers on Snowflake; measure accuracy, usefulness and savings "
     "realized."],
    ["Product asks", "Query tags on Replicate and Talend Cloud sessions for exact attribution; a native Cortex Agent "
     "block in Qlik Application Automation."],
    ["Package", "Publish the skills and a Cortex Code deployment skill so any customer can install it in one session."],
]
s += [grid(steps, [0.18 * W, 0.82 * W])]

for letter, name, title, run, note in [
        ("A", "optimization_v6.md", "Optimization review", "QLIK_COST_AGENT optimization review, run 48fc9dbb",
         " Editor's note: the simulated auto-suspend saving already includes the cost of extra resumes; the opening "
         "sentence's \"before the cost of extra resumes\" is a wording error by the agent."),
        ("B", "unused_v6.md", "Unused ingested tables", "QLIK_COST_AGENT unused ingested tables, run a51c219c", "")]:
    s += [PageBreak(), Paragraph(f"Appendix {letter}. {title}", H2),
          Paragraph(f"Agent output copied verbatim from the Qlik Application Automation {run}, 2026-12-02. "
                    f"All recommendations are proposals; nothing was changed.{note}", CAPTION)]
    s += markdown((SRC / name).read_text(), W)

doc.build(s, onFirstPage=exec_footer, onLaterPages=exec_footer)
print("wrote", OUT)
