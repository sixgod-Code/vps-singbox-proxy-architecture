#!/usr/bin/env bash
# GCP Always-Free / VPS Monthly Egress Circuit Breaker (vnstat + Webhook + Auto Poweroff)
# Prevents unexpected cloud egress overage bills by powering off the VM once monthly TX reaches LIMIT_GIB.

set -euo pipefail

# ================= USER CONFIGURATION =================
IFACE="${IFACE:-ens4}"                  # Primary NIC (GCP e2-micro is usually ens4; check via `ip link`)
LIMIT_GIB="${LIMIT_GIB:-195}"           # Hard cutoff threshold in GiB (GCP Standard Tier free limit = 200 GiB/mo)
WEBHOOK_URL="${WEBHOOK_URL:-}"          # Optional: HTTPS Webhook URL for alert notification
WEBHOOK_SECRET_FILE="${WEBHOOK_SECRET_FILE:-/etc/gcp-egress-guard.secret}" # Optional: HMAC-SHA256 secret file
DRY_RUN="${DRY_RUN:-0}"                 # Set DRY_RUN=1 to test without powering off
# ======================================================

NOW="$(date '+%Y-%m-%d %H:%M:%S %Z')"

if ! command -v vnstat >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
  echo "[$NOW] ERROR: vnstat and jq are required."
  exit 1
fi

# Read current month's TX bytes from vnstat JSON (supports vnstat 2.x)
TX_BYTES="$(vnstat -i "$IFACE" --json m 1 | jq -r '.interfaces[0].traffic.month[-1].tx // 0')"
if [[ -z "$TX_BYTES" || "$TX_BYTES" == "null" ]]; then
  echo "[$NOW] WARN: Unable to read TX bytes for interface $IFACE"
  exit 0
fi

# Convert bytes to GiB (1024^3)
TX_GIB="$(awk -v b="$TX_BYTES" 'BEGIN { printf "%.2f", b / 1073741824 }')"
EXCEEDED="$(awk -v tx="$TX_GIB" -v lim="$LIMIT_GIB" 'BEGIN { print (tx >= lim) ? 1 : 0 }')"

echo "[$NOW] iface=$IFACE tx=${TX_GIB}GiB limit=${LIMIT_GIB}GiB exceeded=$EXCEEDED"

if [[ "$EXCEEDED" -eq 1 ]]; then
  HOSTNAME_STR="$(hostname)"
  PAYLOAD="$(jq -nc \
    --arg host "$HOSTNAME_STR" \
    --arg iface "$IFACE" \
    --arg tx "$TX_GIB" \
    --arg lim "$LIMIT_GIB" \
    --arg ts "$NOW" \
    '{event:"egress_limit_reached", host:$host, iface:$iface, tx_gib:$tx, limit_gib:$lim, timestamp:$ts, action:"poweroff"}')"

  if [[ -n "$WEBHOOK_URL" ]]; then
    CURL_ARGS=(-sS --max-time 10 -X POST -H "Content-Type: application/json" -d "$PAYLOAD")
    if [[ -r "$WEBHOOK_SECRET_FILE" ]]; then
      SECRET="$(tr -d '\r\n' < "$WEBHOOK_SECRET_FILE")"
      SIG="$(printf '%s' "$PAYLOAD" | openssl dgst -sha256 -hmac "$SECRET" | awk '{print $NF}')"
      CURL_ARGS+=(-H "X-Signature-256: sha256=$SIG")
    fi
    curl "${CURL_ARGS[@]}" "$WEBHOOK_URL" || echo "[$NOW] WARN: Webhook delivery failed"
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "[$NOW] DRY_RUN=1: Threshold reached, skipping poweroff."
  else
    echo "[$NOW] CRITICAL: Egress ${TX_GIB}GiB >= ${LIMIT_GIB}GiB! Syncing and powering off VM now."
    sync
    /sbin/poweroff
  fi
fi
