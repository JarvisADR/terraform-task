#!/bin/bash
# =============================================================================
#  scripts/alert_appservice.sh
#  Membuat Azure Monitor metric alerts SEVERITY 1 (Error) untuk App Service.
#
#  Metrics App Service Plan (scope: ASP):
#    - CpuPercentage       > 95%  | avg   | window 5m
#    - MemoryPercentage    > 95%  | avg   | window 5m
#
#  Metrics Web App (scope: app):
#    - Http5xx             > 50   | total | window 5m
#    - Http4xx             > 20   | total | window 5m
#    - AverageResponseTime > 10s  | avg   | window 5m
#
#  Env vars (diisi oleh Terraform):
#    RESOURCE_GROUP, APP_SERVICE_NAME, ASP_NAME, EMAIL_TARGET, ALERT_PREFIX
# =============================================================================

set -euo pipefail

# ─── Konfigurasi (dari env vars Terraform) ───────────────────────────────────
RESOURCE_GROUP="${RESOURCE_GROUP:-rg-jarvis}"
APP_SERVICE_NAME="${APP_SERVICE_NAME:-app-example}"
ASP_NAME="${ASP_NAME:-asp-example}"
EMAIL_TARGET="${EMAIL_TARGET:-jarvis.adriel@ag-it.com}"
ALERT_PREFIX="${ALERT_PREFIX:-rl-app}"
ACTION_GROUP_NAME="ag-alert-app-error"
ACTION_GROUP_SHORT="ag-app-err"

log() { echo "[$(date '+%H:%M:%S')] $*"; }

# ─── Validasi Login ──────────────────────────────────────────────────────────
if ! az account show &>/dev/null; then
  echo "ERROR: Belum login Azure. Jalankan: az login"; exit 1
fi

# ─── 1. Action Group ─────────────────────────────────────────────────────────
log "Memastikan Action Group: $ACTION_GROUP_NAME ..."
ACTION_ID=$(az monitor action-group create \
  --name "$ACTION_GROUP_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --short-name "$ACTION_GROUP_SHORT" \
  --action email "penerima-jarvis" "$EMAIL_TARGET" \
  --query "id" -o tsv)

# ─── 2. Ambil Resource IDs ───────────────────────────────────────────────────
log "Mengambil ID App Service: $APP_SERVICE_NAME ..."
APP_ID=$(az webapp show \
  --resource-group "$RESOURCE_GROUP" \
  --name "$APP_SERVICE_NAME" \
  --query id -o tsv)
[[ -z "$APP_ID" ]] && { echo "ERROR: App Service '$APP_SERVICE_NAME' tidak ditemukan."; exit 1; }

log "Mengambil ID App Service Plan: $ASP_NAME ..."
ASP_ID=$(az appservice plan show \
  --resource-group "$RESOURCE_GROUP" \
  --name "$ASP_NAME" \
  --query id -o tsv)
[[ -z "$ASP_ID" ]] && { echo "ERROR: ASP '$ASP_NAME' tidak ditemukan."; exit 1; }

# ─── 3. Helper: buat alert (idempotent) ──────────────────────────────────────
create_alert() {
  local name="$1" scope="$2" condition="$3" description="$4" window="$5" freq="${6:-PT1M}"
  log "Membuat alert: $name"
  az monitor metrics alert delete --name "$name" \
    --resource-group "$RESOURCE_GROUP" --output none 2>/dev/null || true
  az monitor metrics alert create \
    --name "$name" \
    --resource-group "$RESOURCE_GROUP" \
    --scopes "$scope" \
    --condition "$condition" \
    --window-size "$window" \
    --evaluation-frequency "$freq" \
    --severity 1 \
    --action "$ACTION_ID" \
    --description "$description" \
    --output none
  log "  OK: $name"
}

# ─── 4. Alert App Service Plan ───────────────────────────────────────────────
log "===== Alert ASP: $ASP_NAME ====="

create_alert \
  "${ALERT_PREFIX}-asp-${ASP_NAME}-cpu-95" "$ASP_ID" \
  "avg CpuPercentage > 95" \
  "Error: CPU App Service Plan melebihi 95%" \
  "PT5M"

create_alert \
  "${ALERT_PREFIX}-asp-${ASP_NAME}-memory-95" "$ASP_ID" \
  "avg MemoryPercentage > 95" \
  "Error: Memory App Service Plan melebihi 95%" \
  "PT5M"

# ─── 5. Alert Web App ────────────────────────────────────────────────────────
log "===== Alert Web App: $APP_SERVICE_NAME ====="

create_alert \
  "${ALERT_PREFIX}-app-${APP_SERVICE_NAME}-http5xx-50" "$APP_ID" \
  "total Http5xx > 50" \
  "Error: HTTP 5xx lebih dari 50 dalam 5 menit" \
  "PT5M"

create_alert \
  "${ALERT_PREFIX}-app-${APP_SERVICE_NAME}-http4xx-20" "$APP_ID" \
  "total Http4xx > 20" \
  "Error: HTTP 4xx lebih dari 20 dalam 5 menit" \
  "PT5M"

create_alert \
  "${ALERT_PREFIX}-app-${APP_SERVICE_NAME}-responsetime-10" "$APP_ID" \
  "avg AverageResponseTime > 10" \
  "Error: Response time App Service melebihi 10 detik" \
  "PT5M"

log "===== Selesai! Alert App Service berhasil dibuat. ====="
