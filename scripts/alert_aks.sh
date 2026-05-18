#!/bin/bash
# =============================================================================
#  scripts/alert_aks.sh
#  Membuat Azure Monitor metric alerts SEVERITY 1 (Error) untuk AKS.
#
#  Metrics:
#    - node_cpu_usage_percentage          > 95%  | avg | window 5m
#    - node_memory_working_set_percentage > 95%  | avg | window 5m
#    - node_disk_usage_percentage         > 95%  | avg | window 30m
#    - kube_node_status_condition NotReady > 0   | avg | window 5m
#    - kube_pod_status_phase Failed        > 0   | avg | window 5m
#
#  Env vars (diisi oleh Terraform):
#    RESOURCE_GROUP, AKS_CLUSTER_NAME, EMAIL_TARGET, ALERT_PREFIX
# =============================================================================

set -euo pipefail

# ─── Konfigurasi (dari env vars Terraform) ───────────────────────────────────
RESOURCE_GROUP="${RESOURCE_GROUP:-rg-jarvis}"
AKS_CLUSTER_NAME="${AKS_CLUSTER_NAME:-aks-example}"
EMAIL_TARGET="${EMAIL_TARGET:-jarvis.adriel@ag-it.com}"
ALERT_PREFIX="${ALERT_PREFIX:-rl-aks}"
ACTION_GROUP_NAME="ag-alert-aks-error"
ACTION_GROUP_SHORT="ag-aks-err"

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

# ─── 2. Ambil AKS Resource ID ────────────────────────────────────────────────
log "Mengambil ID Cluster AKS: $AKS_CLUSTER_NAME ..."
AKS_ID=$(az aks show \
  --resource-group "$RESOURCE_GROUP" \
  --name "$AKS_CLUSTER_NAME" \
  --query id -o tsv)
[[ -z "$AKS_ID" ]] && { echo "ERROR: AKS '$AKS_CLUSTER_NAME' tidak ditemukan."; exit 1; }
log "AKS ID: $AKS_ID"

# ─── 3. Helper: buat alert (idempotent) ──────────────────────────────────────
create_alert() {
  local name="$1" condition="$2" description="$3" window="$4" freq="${5:-PT1M}"
  log "Membuat alert: $name"
  az monitor metrics alert delete --name "$name" \
    --resource-group "$RESOURCE_GROUP" --output none 2>/dev/null || true
  az monitor metrics alert create \
    --name "$name" \
    --resource-group "$RESOURCE_GROUP" \
    --scopes "$AKS_ID" \
    --condition "$condition" \
    --window-size "$window" \
    --evaluation-frequency "$freq" \
    --severity 1 \
    --action "$ACTION_ID" \
    --description "$description" \
    --output none
  log "  OK: $name"
}

# ─── 4. Buat Alert ───────────────────────────────────────────────────────────
log "===== Membuat alert AKS Error: $AKS_CLUSTER_NAME ====="

create_alert \
  "${ALERT_PREFIX}-${AKS_CLUSTER_NAME}-cpu-95" \
  "avg node_cpu_usage_percentage > 95" \
  "Error: CPU Node AKS melebihi 95%" \
  "PT5M"

create_alert \
  "${ALERT_PREFIX}-${AKS_CLUSTER_NAME}-memory-95" \
  "avg node_memory_working_set_percentage > 95" \
  "Error: Memory Node AKS melebihi 95%" \
  "PT5M"

create_alert \
  "${ALERT_PREFIX}-${AKS_CLUSTER_NAME}-disk-95" \
  "avg node_disk_usage_percentage > 95" \
  "Error: Disk Node AKS melebihi 95%" \
  "PT30M"

# Alert dengan dimensi khusus (tidak bisa pakai create_alert helper)
for ALERT_SPEC in \
  "${ALERT_PREFIX}-${AKS_CLUSTER_NAME}-node-not-ready|avg kube_node_status_condition > 0 where status2 includes NotReady|Error: Node AKS dalam status NotReady|PT5M" \
  "${ALERT_PREFIX}-${AKS_CLUSTER_NAME}-pod-failed|avg kube_pod_status_phase > 0 where phase includes Failed|Error: Pod dalam fase Failed di cluster AKS|PT5M"
do
  NAME=$(echo "$ALERT_SPEC" | cut -d'|' -f1)
  COND=$(echo "$ALERT_SPEC" | cut -d'|' -f2)
  DESC=$(echo "$ALERT_SPEC" | cut -d'|' -f3)
  WIN=$(echo "$ALERT_SPEC" | cut -d'|' -f4)

  log "Membuat alert: $NAME"
  az monitor metrics alert delete --name "$NAME" \
    --resource-group "$RESOURCE_GROUP" --output none 2>/dev/null || true
  az monitor metrics alert create \
    --name "$NAME" \
    --resource-group "$RESOURCE_GROUP" \
    --scopes "$AKS_ID" \
    --condition "$COND" \
    --window-size "$WIN" \
    --evaluation-frequency "PT1M" \
    --severity 1 \
    --action "$ACTION_ID" \
    --description "$DESC" \
    --output none
  log "  OK: $NAME"
done

log "===== Selesai! Alert AKS berhasil dibuat. ====="
