#!/bin/bash
# =============================================================================
#  scripts/app_service.sh
#  Tarik metrics Azure App Service + App Service Plan (last 2 hours)
#  lalu export ke Excel dengan Python.
#
#  Metrics yang ditarik:
#    [App Service Plan — asp-example]:
#      CpuPercentage, MemoryPercentage, DiskQueueLength, HttpQueueLength,
#      BytesReceived, BytesSent
#
#    [App Service (Web App) — app-example]:
#      Requests, Http2xx, Http3xx, Http4xx, Http5xx,
#      AverageResponseTime, ResponseTime, CpuTime
#
#  Output:
#    - JSON mentah  : /tmp/metrics_<timestamp>.json
#    - Excel (xlsx) : ./app_service_metrics_<timestamp>.xlsx
#    - Summary      : di terminal
#
#  Env vars (opsional):
#    RESOURCE_GROUP, APP_SERVICE_NAME, ASP_NAME, OUTPUT_DIR
#
#  Ketergantungan:
#    - az CLI (sudah login)
#    - python3 + pip (openpyxl)
# =============================================================================

set -euo pipefail

# ─── Konfigurasi ─────────────────────────────────────────────────────────────
RESOURCE_GROUP="${RESOURCE_GROUP:-rg-jarvis}"
APP_SERVICE_NAME="${APP_SERVICE_NAME:-app-example}"
ASP_NAME="${ASP_NAME:-asp-example}"
OUTPUT_DIR="${OUTPUT_DIR:-.}"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
JSON_FILE="/tmp/metrics_${TIMESTAMP}.json"
EXCEL_FILE="${OUTPUT_DIR}/app_service_metrics_${TIMESTAMP}.xlsx"
PYTHON_SCRIPT="/tmp/export_metrics_${TIMESTAMP}.py"

# Last 2 hours
END_TIME=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
START_TIME=$(date -u -d "2 hours ago" +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null \
  || date -u -v-2H +"%Y-%m-%dT%H:%M:%SZ")    # macOS fallback

log()  { echo "[$(date '+%H:%M:%S')] $*"; }
ok()   { echo "[$(date '+%H:%M:%S')] ✅  $*"; }
err()  { echo "[$(date '+%H:%M:%S')] ❌  $*" >&2; }
sep()  { echo "────────────────────────────────────────────────────────"; }

# ─── Validasi Login ──────────────────────────────────────────────────────────
log "Memeriksa autentikasi Azure ..."
if ! az account show &>/dev/null; then
  err "Belum login Azure. Jalankan: az login"; exit 1
fi
SUBSCRIPTION=$(az account show --query name -o tsv)
ok "Subscription: $SUBSCRIPTION"

# ─── Pastikan python3 + openpyxl tersedia ────────────────────────────────────
log "Memeriksa python3 + openpyxl ..."
if ! python3 -c "import openpyxl" 2>/dev/null; then
  log "Menginstal openpyxl ..."
  pip3 install openpyxl --quiet
fi
ok "Python + openpyxl siap."

# ─── Ambil Resource IDs ──────────────────────────────────────────────────────
log "Mengambil Resource ID App Service: $APP_SERVICE_NAME ..."
APP_ID=$(az webapp show \
  --resource-group "$RESOURCE_GROUP" \
  --name "$APP_SERVICE_NAME" \
  --query id -o tsv 2>/dev/null) || { err "App Service '$APP_SERVICE_NAME' tidak ditemukan."; exit 1; }
ok "App ID   : $APP_ID"

log "Mengambil Resource ID App Service Plan: $ASP_NAME ..."
ASP_ID=$(az appservice plan show \
  --resource-group "$RESOURCE_GROUP" \
  --name "$ASP_NAME" \
  --query id -o tsv 2>/dev/null) || { err "ASP '$ASP_NAME' tidak ditemukan."; exit 1; }
ok "ASP ID   : $ASP_ID"

log "Rentang waktu: $START_TIME  →  $END_TIME"
sep

# ─── Helper: Ambil satu metric ───────────────────────────────────────────────
# Output: JSON array [{timestamp, average|total|maximum}, ...]
fetch_metric() {
  local resource_id="$1"
  local metric_name="$2"
  local aggregation="$3"   # Average | Total | Maximum | Minimum
  local interval="$4"      # PT1M | PT5M

  az monitor metrics list \
    --resource "$resource_id" \
    --metric "$metric_name" \
    --aggregation "$aggregation" \
    --start-time "$START_TIME" \
    --end-time   "$END_TIME" \
    --interval   "$interval" \
    --query "value[0].timeseries[0].data[*].{timestamp:timeStamp, value:$(echo "$aggregation" | tr '[:upper:]' '[:lower:]')}" \
    -o json 2>/dev/null || echo "[]"
}

# ─── Ambil Semua Metrics ─────────────────────────────────────────────────────
log "Mengambil metrics dari Azure Monitor (ini butuh ~1-2 menit) ..."

declare -A METRICS_DATA

# --- App Service Plan Metrics -------------------------------------------------
log "  [ASP] CpuPercentage ..."
METRICS_DATA[asp_cpu]=$(fetch_metric "$ASP_ID" "CpuPercentage" "Average" "PT5M")

log "  [ASP] MemoryPercentage ..."
METRICS_DATA[asp_memory]=$(fetch_metric "$ASP_ID" "MemoryPercentage" "Average" "PT5M")

log "  [ASP] DiskQueueLength ..."
METRICS_DATA[asp_diskqueue]=$(fetch_metric "$ASP_ID" "DiskQueueLength" "Average" "PT5M")

log "  [ASP] HttpQueueLength ..."
METRICS_DATA[asp_httpqueue]=$(fetch_metric "$ASP_ID" "HttpQueueLength" "Average" "PT5M")

log "  [ASP] BytesReceived ..."
METRICS_DATA[asp_bytes_in]=$(fetch_metric "$ASP_ID" "BytesReceived" "Total" "PT5M")

log "  [ASP] BytesSent ..."
METRICS_DATA[asp_bytes_out]=$(fetch_metric "$ASP_ID" "BytesSent" "Total" "PT5M")

# --- Web App Metrics ----------------------------------------------------------
log "  [App] Requests ..."
METRICS_DATA[app_requests]=$(fetch_metric "$APP_ID" "Requests" "Total" "PT5M")

log "  [App] Http2xx ..."
METRICS_DATA[app_http2xx]=$(fetch_metric "$APP_ID" "Http2xx" "Total" "PT5M")

log "  [App] Http3xx ..."
METRICS_DATA[app_http3xx]=$(fetch_metric "$APP_ID" "Http3xx" "Total" "PT5M")

log "  [App] Http4xx ..."
METRICS_DATA[app_http4xx]=$(fetch_metric "$APP_ID" "Http4xx" "Total" "PT5M")

log "  [App] Http5xx ..."
METRICS_DATA[app_http5xx]=$(fetch_metric "$APP_ID" "Http5xx" "Total" "PT5M")

log "  [App] AverageResponseTime ..."
METRICS_DATA[app_resp_time]=$(fetch_metric "$APP_ID" "AverageResponseTime" "Average" "PT5M")

log "  [App] CpuTime ..."
METRICS_DATA[app_cpu_time]=$(fetch_metric "$APP_ID" "CpuTime" "Total" "PT5M")

ok "Semua metrics berhasil diambil."

# ─── Simpan JSON Mentah ──────────────────────────────────────────────────────
cat > "$JSON_FILE" << JSONEOF
{
  "metadata": {
    "resource_group":    "$RESOURCE_GROUP",
    "app_service_name":  "$APP_SERVICE_NAME",
    "asp_name":          "$ASP_NAME",
    "subscription":      "$SUBSCRIPTION",
    "start_time":        "$START_TIME",
    "end_time":          "$END_TIME",
    "collected_at":      "$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  },
  "asp": {
    "CpuPercentage":    ${METRICS_DATA[asp_cpu]},
    "MemoryPercentage": ${METRICS_DATA[asp_memory]},
    "DiskQueueLength":  ${METRICS_DATA[asp_diskqueue]},
    "HttpQueueLength":  ${METRICS_DATA[asp_httpqueue]},
    "BytesReceived":    ${METRICS_DATA[asp_bytes_in]},
    "BytesSent":        ${METRICS_DATA[asp_bytes_out]}
  },
  "app": {
    "Requests":              ${METRICS_DATA[app_requests]},
    "Http2xx":               ${METRICS_DATA[app_http2xx]},
    "Http3xx":               ${METRICS_DATA[app_http3xx]},
    "Http4xx":               ${METRICS_DATA[app_http4xx]},
    "Http5xx":               ${METRICS_DATA[app_http5xx]},
    "AverageResponseTime":   ${METRICS_DATA[app_resp_time]},
    "CpuTime":               ${METRICS_DATA[app_cpu_time]}
  }
}
JSONEOF

ok "JSON mentah disimpan: $JSON_FILE"
sep

# ─── Buat Script Python untuk Export Excel ───────────────────────────────────
log "Membuat script Python untuk export Excel ..."

cat > "$PYTHON_SCRIPT" << 'PYEOF'
#!/usr/bin/env python3
"""
Export Azure App Service metrics JSON → Excel (.xlsx)
Dipanggil oleh app_service.sh
"""
import json
import sys
import os
from datetime import datetime, timezone

try:
    from openpyxl import Workbook
    from openpyxl.styles import (
        Font, PatternFill, Alignment, Border, Side, numbers
    )
    from openpyxl.utils import get_column_letter
    from openpyxl.chart import LineChart, Reference
    from openpyxl.chart.series import SeriesLabel
except ImportError:
    print("ERROR: openpyxl tidak terinstall. Jalankan: pip3 install openpyxl")
    sys.exit(1)

JSON_FILE  = sys.argv[1]
EXCEL_FILE = sys.argv[2]

with open(JSON_FILE) as f:
    data = json.load(f)

meta = data["metadata"]
asp  = data["asp"]
app  = data["app"]

# ─── Color Palette ────────────────────────────────────────────────────────────
C_HEADER_DARK  = "1E3A5F"   # Dark Navy (header utama)
C_HEADER_MID   = "2E75B6"   # Azure Blue (sub-header)
C_HEADER_LIGHT = "BDD7EE"   # Light Blue (kolom header)
C_ACCENT_GREEN = "375623"   # Dark Green (positif)
C_ACCENT_RED   = "C00000"   # Red (warning)
C_ACCENT_AMBER = "FF8C00"   # Amber
C_ROW_ALT      = "EBF3FB"   # Row striping
C_WHITE        = "FFFFFF"
C_GRAY_LIGHT   = "F2F2F2"
C_GRAY_BORDER  = "BFC0C0"

# ─── Helper Functions ─────────────────────────────────────────────────────────
def make_border(color=C_GRAY_BORDER, style="thin"):
    s = Side(border_style=style, color=color)
    return Border(left=s, right=s, top=s, bottom=s)

def cell_style(ws, row, col, value="", bold=False, italic=False,
               fg=None, bg=None, align="left", num_fmt=None,
               border=True, font_size=10, font_color="000000"):
    c = ws.cell(row=row, column=col, value=value)
    c.font = Font(name="Calibri", bold=bold, italic=italic,
                  size=font_size, color=font_color)
    c.alignment = Alignment(horizontal=align, vertical="center",
                             wrap_text=False)
    if bg:
        c.fill = PatternFill("solid", start_color=bg)
    if num_fmt:
        c.number_format = num_fmt
    if border:
        c.border = make_border()
    return c

def header_dark(ws, row, col, value):
    return cell_style(ws, row, col, value,
                      bold=True, bg=C_HEADER_DARK, font_color=C_WHITE,
                      align="center", font_size=11)

def header_mid(ws, row, col, value):
    return cell_style(ws, row, col, value,
                      bold=True, bg=C_HEADER_MID, font_color=C_WHITE,
                      align="center")

def header_light(ws, row, col, value):
    return cell_style(ws, row, col, value,
                      bold=True, bg=C_HEADER_LIGHT, font_color="000000",
                      align="center")

def data_row(ws, row, col, value, is_alt=False, num_fmt=None, align="center"):
    bg = C_ROW_ALT if is_alt else C_WHITE
    return cell_style(ws, row, col, value, bg=bg,
                      num_fmt=num_fmt, align=align)

def parse_ts(ts_str):
    """Parse ISO timestamp → datetime (naive UTC)."""
    if not ts_str:
        return None
    ts_str = ts_str.replace("Z", "+00:00")
    try:
        dt = datetime.fromisoformat(ts_str)
        return dt.replace(tzinfo=None)  # naive
    except Exception:
        return None

def set_col_widths(ws, widths: dict):
    for col_letter, w in widths.items():
        ws.column_dimensions[col_letter].width = w

def merge_header(ws, row, start_col, end_col, value, bg=C_HEADER_DARK,
                 font_color=C_WHITE, font_size=12):
    ws.merge_cells(start_row=row, start_column=start_col,
                   end_row=row,   end_column=end_col)
    c = ws.cell(row=row, column=start_col, value=value)
    c.font = Font(name="Calibri", bold=True, size=font_size, color=font_color)
    c.fill = PatternFill("solid", start_color=bg)
    c.alignment = Alignment(horizontal="center", vertical="center")
    c.border = make_border()

# ─── Siapkan Data ─────────────────────────────────────────────────────────────
def to_rows(metric_list, scale=1.0):
    """Ubah list [{timestamp, value}, ...] → list (datetime, float|None)."""
    rows = []
    for dp in metric_list:
        if not isinstance(dp, dict):
            continue
        ts  = parse_ts(dp.get("timestamp"))
        val = dp.get("value")
        if val is not None:
            val = round(float(val) * scale, 4)
        rows.append((ts, val))
    return sorted(rows, key=lambda x: x[0] or datetime.min)

# Normalisasi bytes → MB
asp_cpu      = to_rows(asp.get("CpuPercentage",    []))
asp_mem      = to_rows(asp.get("MemoryPercentage", []))
asp_diskq    = to_rows(asp.get("DiskQueueLength",  []))
asp_httpq    = to_rows(asp.get("HttpQueueLength",  []))
asp_bytes_in = to_rows(asp.get("BytesReceived",    []), scale=1/1_048_576)  # → MB
asp_bytes_out= to_rows(asp.get("BytesSent",        []), scale=1/1_048_576)  # → MB

app_req      = to_rows(app.get("Requests",              []))
app_2xx      = to_rows(app.get("Http2xx",               []))
app_3xx      = to_rows(app.get("Http3xx",               []))
app_4xx      = to_rows(app.get("Http4xx",               []))
app_5xx      = to_rows(app.get("Http5xx",               []))
app_rt       = to_rows(app.get("AverageResponseTime",   []))
app_cpu      = to_rows(app.get("CpuTime",               []))

# ─── Workbook ─────────────────────────────────────────────────────────────────
wb = Workbook()

# ══════════════════════════════════════════════════════════════════════════════
# SHEET 1 — Summary
# ══════════════════════════════════════════════════════════════════════════════
ws_sum = wb.active
ws_sum.title = "Summary"
ws_sum.sheet_view.showGridLines = False
ws_sum.row_dimensions[1].height = 30
ws_sum.row_dimensions[2].height = 20

# Title
merge_header(ws_sum, 1, 1, 6,
             "AZURE APP SERVICE — METRICS REPORT (LAST 2 HOURS)",
             font_size=14)

# Metadata block
meta_items = [
    ("Resource Group",    meta.get("resource_group",    "")),
    ("App Service Name",  meta.get("app_service_name",  "")),
    ("App Service Plan",  meta.get("asp_name",          "")),
    ("Subscription",      meta.get("subscription",      "")),
    ("Start Time (UTC)",  meta.get("start_time",        "")),
    ("End Time (UTC)",    meta.get("end_time",          "")),
    ("Report Generated",  datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S UTC")),
]
r = 3
for label, value in meta_items:
    cell_style(ws_sum, r, 1, label, bold=True, bg=C_GRAY_LIGHT, align="left")
    ws_sum.merge_cells(start_row=r, start_column=2, end_row=r, end_column=6)
    cell_style(ws_sum, r, 2, value, align="left")
    r += 1

r += 1  # blank row

# ── Helper: compute summary stats ────────────────────────────────────────────
def stats(rows):
    vals = [v for _, v in rows if v is not None]
    if not vals:
        return {"min": None, "max": None, "avg": None, "total": None, "count": 0}
    return {
        "min":   round(min(vals), 2),
        "max":   round(max(vals), 2),
        "avg":   round(sum(vals) / len(vals), 2),
        "total": round(sum(vals), 2),
        "count": len(vals),
    }

summaries = [
    # Label,                  rows,           unit,   agg-type
    ("ASP — CPU %",           asp_cpu,        "%",    "avg"),
    ("ASP — Memory %",        asp_mem,        "%",    "avg"),
    ("ASP — Disk Queue",      asp_diskq,      "req",  "avg"),
    ("ASP — HTTP Queue",      asp_httpq,      "req",  "avg"),
    ("ASP — Bytes In",        asp_bytes_in,   "MB",   "total"),
    ("ASP — Bytes Out",       asp_bytes_out,  "MB",   "total"),
    ("App — Requests",        app_req,        "req",  "total"),
    ("App — Http 2xx",        app_2xx,        "req",  "total"),
    ("App — Http 3xx",        app_3xx,        "req",  "total"),
    ("App — Http 4xx",        app_4xx,        "req",  "total"),
    ("App — Http 5xx",        app_5xx,        "req",  "total"),
    ("App — Avg Resp Time",   app_rt,         "s",    "avg"),
    ("App — CPU Time",        app_cpu,        "s",    "total"),
]

# Summary Table header
merge_header(ws_sum, r, 1, 6, "METRICS SUMMARY", bg=C_HEADER_MID, font_size=11)
r += 1
for col, label in enumerate(["Metric", "Unit", "Min", "Max", "Avg",
                               "Total / Cumulative"], 1):
    header_light(ws_sum, r, col, label)
r += 1

for i, (label, rows, unit, _) in enumerate(summaries):
    s = stats(rows)
    alt = (i % 2 == 0)
    data_row(ws_sum, r, 1, label,        is_alt=alt, align="left")
    data_row(ws_sum, r, 2, unit,         is_alt=alt)
    data_row(ws_sum, r, 3, s["min"],     is_alt=alt, num_fmt="#,##0.00")
    data_row(ws_sum, r, 4, s["max"],     is_alt=alt, num_fmt="#,##0.00")
    data_row(ws_sum, r, 5, s["avg"],     is_alt=alt, num_fmt="#,##0.00")
    data_row(ws_sum, r, 6, s["total"],   is_alt=alt, num_fmt="#,##0.00")
    r += 1

set_col_widths(ws_sum, {"A": 28, "B": 8, "C": 12, "D": 12, "E": 12, "F": 20})


# ══════════════════════════════════════════════════════════════════════════════
# SHEET 2 — ASP Metrics (raw timeseries)
# ══════════════════════════════════════════════════════════════════════════════
ws_asp = wb.create_sheet("ASP Metrics")
ws_asp.sheet_view.showGridLines = False

merge_header(ws_asp, 1, 1, 8,
             f"APP SERVICE PLAN: {meta.get('asp_name','')} — RAW TIMESERIES (5-MIN INTERVAL)",
             font_size=12)

asp_cols = [
    ("Timestamp (UTC)",   ""),
    ("CPU %",             "#,##0.00"),
    ("Memory %",          "#,##0.00"),
    ("Disk Queue",        "#,##0"),
    ("HTTP Queue",        "#,##0"),
    ("Bytes In (MB)",     "#,##0.000"),
    ("Bytes Out (MB)",    "#,##0.000"),
]
for col, (label, _) in enumerate(asp_cols, 1):
    header_light(ws_asp, 2, col, label)

# Build unified timestamp index from cpu rows (paling lengkap)
def align_series(base_rows, other_rows):
    """Align other_rows to base timestamps."""
    lookup = {ts: v for ts, v in other_rows if ts is not None}
    return [lookup.get(ts) for ts, _ in base_rows]

base_ts = [(ts, v) for ts, v in asp_cpu]
if not base_ts:
    # fallback: pakai semua timestamp yang ada
    all_ts = set()
    for rows in [asp_cpu, asp_mem, asp_diskq, asp_httpq, asp_bytes_in, asp_bytes_out]:
        all_ts.update(ts for ts, _ in rows if ts is not None)
    base_ts = [(ts, None) for ts in sorted(all_ts)]

asp_mem_a   = align_series(base_ts, asp_mem)
asp_diskq_a = align_series(base_ts, asp_diskq)
asp_httpq_a = align_series(base_ts, asp_httpq)
asp_bin_a   = align_series(base_ts, asp_bytes_in)
asp_bout_a  = align_series(base_ts, asp_bytes_out)

TS_FMT = "YYYY-MM-DD HH:MM:SS"
for i, ((ts, cpu_val), mem_val, dq_val, hq_val, bin_val, bout_val) in enumerate(
    zip(base_ts, asp_mem_a, asp_diskq_a, asp_httpq_a, asp_bin_a, asp_bout_a)
):
    row = i + 3
    alt = (i % 2 == 0)
    fmt_vals = [
        (ts,       TS_FMT),
        (cpu_val,  "#,##0.00"),
        (mem_val,  "#,##0.00"),
        (dq_val,   "#,##0"),
        (hq_val,   "#,##0"),
        (bin_val,  "#,##0.000"),
        (bout_val, "#,##0.000"),
    ]
    for col, (val, nfmt) in enumerate(fmt_vals, 1):
        data_row(ws_asp, row, col, val, is_alt=alt,
                 num_fmt=nfmt if val is not None else None,
                 align="center")

set_col_widths(ws_asp, {
    "A": 22, "B": 10, "C": 12, "D": 12, "E": 12, "F": 14, "G": 14
})

# ── Chart: CPU & Memory ───────────────────────────────────────────────────────
if len(base_ts) >= 2:
    chart = LineChart()
    chart.title      = "ASP — CPU % & Memory % (last 2h)"
    chart.style      = 10
    chart.y_axis.title = "Percentage (%)"
    chart.x_axis.title = "Time"
    chart.height     = 12
    chart.width      = 24

    last_row = len(base_ts) + 2
    cpu_ref  = Reference(ws_asp, min_col=2, min_row=2, max_row=last_row)
    mem_ref  = Reference(ws_asp, min_col=3, min_row=2, max_row=last_row)
    ts_ref   = Reference(ws_asp, min_col=1, min_row=3, max_row=last_row)

    chart.add_data(cpu_ref, titles_from_data=True)
    chart.add_data(mem_ref, titles_from_data=True)
    chart.set_categories(ts_ref)
    chart.series[0].graphicalProperties.line.solidFill = "2E75B6"
    chart.series[1].graphicalProperties.line.solidFill = "C00000"

    ws_asp.add_chart(chart, f"I2")


# ══════════════════════════════════════════════════════════════════════════════
# SHEET 3 — App Metrics (raw timeseries)
# ══════════════════════════════════════════════════════════════════════════════
ws_app = wb.create_sheet("App Metrics")
ws_app.sheet_view.showGridLines = False

merge_header(ws_app, 1, 1, 9,
             f"APP SERVICE: {meta.get('app_service_name','')} — RAW TIMESERIES (5-MIN INTERVAL)",
             font_size=12)

app_cols = [
    ("Timestamp (UTC)", ""),
    ("Requests",        "#,##0"),
    ("Http 2xx",        "#,##0"),
    ("Http 3xx",        "#,##0"),
    ("Http 4xx",        "#,##0"),
    ("Http 5xx",        "#,##0"),
    ("Avg Resp (s)",    "#,##0.000"),
    ("CPU Time (s)",    "#,##0.000"),
]
for col, (label, _) in enumerate(app_cols, 1):
    header_light(ws_app, 2, col, label)

base_ts_app = [(ts, v) for ts, v in app_req]
if not base_ts_app:
    all_ts_app = set()
    for rows in [app_req, app_2xx, app_3xx, app_4xx, app_5xx, app_rt, app_cpu]:
        all_ts_app.update(ts for ts, _ in rows if ts is not None)
    base_ts_app = [(ts, None) for ts in sorted(all_ts_app)]

app_2xx_a  = align_series(base_ts_app, app_2xx)
app_3xx_a  = align_series(base_ts_app, app_3xx)
app_4xx_a  = align_series(base_ts_app, app_4xx)
app_5xx_a  = align_series(base_ts_app, app_5xx)
app_rt_a   = align_series(base_ts_app, app_rt)
app_cpu_a  = align_series(base_ts_app, app_cpu)

for i, ((ts, req_val), h2, h3, h4, h5, rt_val, cpu_val) in enumerate(
    zip(base_ts_app, app_2xx_a, app_3xx_a, app_4xx_a, app_5xx_a,
        app_rt_a, app_cpu_a)
):
    row = i + 3
    alt = (i % 2 == 0)
    for col, (val, nfmt) in enumerate([
        (ts,       TS_FMT),
        (req_val,  "#,##0"),
        (h2,       "#,##0"),
        (h3,       "#,##0"),
        (h4,       "#,##0"),
        (h5,       "#,##0"),
        (rt_val,   "#,##0.000"),
        (cpu_val,  "#,##0.000"),
    ], 1):
        data_row(ws_app, row, col, val, is_alt=alt,
                 num_fmt=nfmt if val is not None else None,
                 align="center")

set_col_widths(ws_app, {
    "A": 22, "B": 10, "C": 10, "D": 10, "E": 10, "F": 10, "G": 13, "H": 13
})

# ── Chart: Requests & HTTP Codes ─────────────────────────────────────────────
if len(base_ts_app) >= 2:
    chart2 = LineChart()
    chart2.title       = "App — Request Count by HTTP Status (last 2h)"
    chart2.style       = 10
    chart2.y_axis.title = "Count"
    chart2.x_axis.title = "Time"
    chart2.height      = 12
    chart2.width       = 24
    last_row2 = len(base_ts_app) + 2
    for col_idx, color in [(2, "375623"), (5, "FF8C00"), (6, "C00000")]:
        ref = Reference(ws_app, min_col=col_idx, min_row=2, max_row=last_row2)
        chart2.add_data(ref, titles_from_data=True)
        chart2.series[-1].graphicalProperties.line.solidFill = color
    ts_ref2 = Reference(ws_app, min_col=1, min_row=3, max_row=last_row2)
    chart2.set_categories(ts_ref2)
    ws_app.add_chart(chart2, "J2")


# ══════════════════════════════════════════════════════════════════════════════
# SHEET 4 — Portal Comparison
# ══════════════════════════════════════════════════════════════════════════════
ws_cmp = wb.create_sheet("Portal Comparison")
ws_cmp.sheet_view.showGridLines = False

merge_header(ws_cmp, 1, 1, 7,
             "PERBANDINGAN METRICS: SCRIPT vs AZURE PORTAL",
             font_size=12, bg=C_HEADER_DARK)

instructions = [
    "Cara penggunaan sheet ini:",
    "1. Buka Azure Portal → App Service → Metrics → pilih metric yang sesuai.",
    "2. Set Time range: Last 2 hours, Granularity: 5 minutes.",
    "3. Baca nilai Average / Total dari Portal dan masukkan ke kolom 'Portal Value'.",
    "4. Kolom 'Selisih' dan 'Status' akan otomatis terisi.",
    "",
    "Catatan: Perbedaan kecil (<5%) adalah normal karena perbedaan waktu pengambilan.",
    "Perbedaan >10% perlu diperiksa (bisa karena aggregation window berbeda).",
]
for i, txt in enumerate(instructions):
    c = ws_cmp.cell(row=2+i, column=1, value=txt)
    c.font = Font(name="Calibri", size=9, italic=(txt.startswith("Catatan")))
    c.alignment = Alignment(horizontal="left")
ws_cmp.merge_cells(start_row=2, start_column=1, end_row=2+len(instructions)-1, end_column=7)

r_cmp = 2 + len(instructions) + 1

# Table header
for col, label in enumerate([
    "Metric", "Scope", "Aggregation", "Script Value", "Portal Value", "Selisih (%)", "Status"
], 1):
    header_light(ws_cmp, r_cmp, col, label)
r_cmp += 1

cmp_stats = [
    ("CPU Percentage",      "ASP",  "Average", stats(asp_cpu)["avg"],     "#,##0.00", "%"),
    ("Memory Percentage",   "ASP",  "Average", stats(asp_mem)["avg"],     "#,##0.00", "%"),
    ("Disk Queue Length",   "ASP",  "Average", stats(asp_diskq)["avg"],   "#,##0",    "req"),
    ("HTTP Queue Length",   "ASP",  "Average", stats(asp_httpq)["avg"],   "#,##0",    "req"),
    ("Bytes Received",      "ASP",  "Total",   stats(asp_bytes_in)["total"],"#,##0.000","MB"),
    ("Bytes Sent",          "ASP",  "Total",   stats(asp_bytes_out)["total"],"#,##0.000","MB"),
    ("Requests",            "App",  "Total",   stats(app_req)["total"],   "#,##0",    "req"),
    ("Http 2xx",            "App",  "Total",   stats(app_2xx)["total"],   "#,##0",    "req"),
    ("Http 4xx",            "App",  "Total",   stats(app_4xx)["total"],   "#,##0",    "req"),
    ("Http 5xx",            "App",  "Total",   stats(app_5xx)["total"],   "#,##0",    "req"),
    ("Avg Response Time",   "App",  "Average", stats(app_rt)["avg"],      "#,##0.000","s"),
    ("CPU Time",            "App",  "Total",   stats(app_cpu)["total"],   "#,##0.000","s"),
]

for i, (metric, scope, agg, script_val, nfmt, unit) in enumerate(cmp_stats):
    row = r_cmp + i
    alt = (i % 2 == 0)
    script_display = script_val if script_val is not None else "N/A"

    data_row(ws_cmp, row, 1, f"{metric} ({unit})", is_alt=alt, align="left")
    data_row(ws_cmp, row, 2, scope,            is_alt=alt)
    data_row(ws_cmp, row, 3, agg,              is_alt=alt)
    data_row(ws_cmp, row, 4, script_display,   is_alt=alt, num_fmt=nfmt)
    # Column E: Portal value — kosong, diisi manual
    data_row(ws_cmp, row, 5, "",              is_alt=alt)  # user isi manual

    # Column F: Selisih — formula Excel (hanya jika script_val ada dan E tidak kosong)
    e_col = f"E{row}"
    d_col = f"D{row}"
    sel_cell = ws_cmp.cell(row=row, column=6)
    sel_cell.value = f'=IF({e_col}="","",IF({d_col}=0,"N/A",ABS(({e_col}-{d_col})/{d_col})*100))'
    sel_cell.number_format = '#,##0.00"%"'
    bg = C_ROW_ALT if alt else C_WHITE
    sel_cell.fill = PatternFill("solid", start_color=bg)
    sel_cell.border = make_border()
    sel_cell.alignment = Alignment(horizontal="center", vertical="center")

    # Column G: Status — formula Excel
    status_cell = ws_cmp.cell(row=row, column=7)
    f_col = f"F{row}"
    status_cell.value = (
        f'=IF({e_col}="","⏳ Belum diisi",'
        f'IF({f_col}="N/A","⚠ Script=0",'
        f'IF(VALUE({f_col})<5,"✅ Match",'
        f'IF(VALUE({f_col})<10,"⚠ Minor diff","❌ Periksa"))))'
    )
    status_cell.fill = PatternFill("solid", start_color=bg)
    status_cell.border = make_border()
    status_cell.alignment = Alignment(horizontal="center", vertical="center")
    status_cell.font = Font(name="Calibri", size=10)

set_col_widths(ws_cmp, {
    "A": 26, "B": 8, "C": 12, "D": 15, "E": 15, "F": 14, "G": 18
})

# ─── Save ─────────────────────────────────────────────────────────────────────
wb.save(EXCEL_FILE)
print(f"SUCCESS:{EXCEL_FILE}")
PYEOF

# ─── Jalankan Python Script ──────────────────────────────────────────────────
log "Menjalankan export Excel ..."
RESULT=$(python3 "$PYTHON_SCRIPT" "$JSON_FILE" "$EXCEL_FILE" 2>&1) || {
  err "Export Excel gagal."
  echo "$RESULT"
  exit 1
}
if echo "$RESULT" | grep -q "^SUCCESS:"; then
  ok "Excel berhasil dibuat: $EXCEL_FILE"
else
  err "Export Excel gagal: $RESULT"
  exit 1
fi

rm -f "$PYTHON_SCRIPT"

# ─── Quick Summary di Terminal ───────────────────────────────────────────────
sep
echo ""
echo "════════════════════════════════════════════════════════"
echo "  ✅  METRICS BERHASIL DIKUMPULKAN"
echo "────────────────────────────────────────────────────────"
echo "  Periode   : $START_TIME  →  $END_TIME"
echo "  Interval  : 5 menit"
echo ""
echo "  📊 APP SERVICE PLAN ($ASP_NAME)"
ASP_CPU_MAX=$(python3 -c "
import json; d=json.load(open('$JSON_FILE'))
vals=[x['value'] for x in d['asp']['CpuPercentage'] if x.get('value') is not None]
print(f'{max(vals):.2f}' if vals else 'N/A')
" 2>/dev/null || echo "N/A")
ASP_MEM_MAX=$(python3 -c "
import json; d=json.load(open('$JSON_FILE'))
vals=[x['value'] for x in d['asp']['MemoryPercentage'] if x.get('value') is not None]
print(f'{max(vals):.2f}' if vals else 'N/A')
" 2>/dev/null || echo "N/A")
echo "    CPU %   Max : $ASP_CPU_MAX %"
echo "    Memory % Max: $ASP_MEM_MAX %"

echo ""
echo "  📊 APP SERVICE ($APP_SERVICE_NAME)"
APP_REQ_TOTAL=$(python3 -c "
import json; d=json.load(open('$JSON_FILE'))
vals=[x['value'] for x in d['app']['Requests'] if x.get('value') is not None]
print(f'{int(sum(vals))}' if vals else 'N/A')
" 2>/dev/null || echo "N/A")
APP_4XX_TOTAL=$(python3 -c "
import json; d=json.load(open('$JSON_FILE'))
vals=[x['value'] for x in d['app']['Http4xx'] if x.get('value') is not None]
print(f'{int(sum(vals))}' if vals else 'N/A')
" 2>/dev/null || echo "N/A")
APP_5XX_TOTAL=$(python3 -c "
import json; d=json.load(open('$JSON_FILE'))
vals=[x['value'] for x in d['app']['Http5xx'] if x.get('value') is not None]
print(f'{int(sum(vals))}' if vals else 'N/A')
" 2>/dev/null || echo "N/A")
echo "    Total Requests : $APP_REQ_TOTAL"
echo "    Http 4xx       : $APP_4XX_TOTAL"
echo "    Http 5xx       : $APP_5XX_TOTAL"

echo ""
echo "  📁 Output Files"
echo "    JSON  : $JSON_FILE"
echo "    Excel : $EXCEL_FILE"
echo ""
echo "  📋 Sheet Excel:"
echo "    1. Summary           — Ringkasan semua metric"
echo "    2. ASP Metrics       — Timeseries App Service Plan + chart"
echo "    3. App Metrics       — Timeseries Web App + chart"
echo "    4. Portal Comparison — Bandingkan dengan Azure Portal (isi kolom E)"
echo "════════════════════════════════════════════════════════"
