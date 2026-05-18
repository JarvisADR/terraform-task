#!/bin/bash
# =============================================================================
#  scripts/alert_vm.sh
#  Membuat Azure Monitor metric alerts SEVERITY 1 (Error) untuk VM.
#
#  Metrics:
#    - Percentage CPU              > 95%  | avg | window 5m
#    - OS Disk IOPS Consumed %     > 95%  | avg | window 30m
#    - Data Disk IOPS Consumed %   > 95%  | avg | window 30m
#
#  Env vars (diisi oleh Terraform):
#    RESOURCE_GROUP, VM_NAME, EMAIL_TARGET, ALERT_PREFIX
# =============================================================================

set -euo pipefail

# ─── Konfigurasi (dari env vars Terraform) ───────────────────────────────────
RESOURCE_GROUP="${RESOURCE_GROUP:-rg-jarvis}"
VM_NAME="${VM_NAME:-vm-example}"
EMAIL_TARGET="${EMAIL_TARGET:-jarvis.adriel@ag-it.com}"
ALERT_PREFIX="${ALERT_PREFIX:-rl-vm}"
ACTION_GROUP_NAME="ag-alert-vm-error"
ACTION_GROUP_SHORT="ag-vm-err"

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

# ─── 2. Ambil VM Resource ID ─────────────────────────────────────────────────
log "Mengambil ID VM: $VM_NAME ..."
VM_ID=$(az vm show \
  --resource-group "$RESOURCE_GROUP" \
  --name "$VM_NAME" \
  --query id -o tsv)

[[ -z "$VM_ID" ]] && { echo "ERROR: VM '$VM_NAME' tidak ditemukan."; exit 1; }
log "VM ID: $VM_ID"

# ─── 3. Helper: buat alert (idempotent) ──────────────────────────────────────
create_alert() {
  local name="$1" condition="$2" description="$3" window="$4" freq="${5:-PT1M}"
  log "Membuat alert: $name"
  az monitor metrics alert delete --name "$name" \
    --resource-group "$RESOURCE_GROUP" --output none 2>/dev/null || true
  az monitor metrics alert create \
    --name "$name" \
    --resource-group "$RESOURCE_GROUP" \
    --scopes "$VM_ID" \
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
log "===== Membuat alert VM Error: $VM_NAME ====="

create_alert \
  "${ALERT_PREFIX}-${VM_NAME}-cpu-95" \
  "avg \"Percentage CPU\" > 95" \
  "Error: CPU VM melebihi 95%" \
  "PT5M"

create_alert \
  "${ALERT_PREFIX}-${VM_NAME}-osdisk-iops-95" \
  "avg \"OS Disk IOPS Consumed Percentage\" > 95" \
  "Error: OS Disk IOPS VM melebihi 95%" \
  "PT30M"

create_alert \
  "${ALERT_PREFIX}-${VM_NAME}-datadisk-iops-95" \
  "avg \"Data Disk IOPS Consumed Percentage\" > 95" \
  "Error: Data Disk IOPS VM melebihi 95%" \
  "PT30M"

log "===== Selesai! Alert VM berhasil dibuat. ====="
