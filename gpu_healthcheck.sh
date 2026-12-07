#!/usr/bin/env bash
# gpu_healthcheck.sh - quick health check for an NVIDIA GPU server (e.g. HGX nodes)
# Checks GPU count, temperatures, ECC errors, XID errors in the kernel log,
# optional DCGM diagnostics, and BMC System Event Log (SEL) entries.
#
# Usage:  sudo ./gpu_healthcheck.sh [expected_gpu_count] [dcgm_level]
#   expected_gpu_count  default 8
#   dcgm_level          0 = skip DCGM, 1 = quick, 2 = medium (default 1)
#
# Exit code: 0 = PASS, 1 = WARN, 2 = FAIL

EXPECTED_GPUS="${1:-8}"
DCGM_LEVEL="${2:-1}"
TEMP_LIMIT=85          # degrees C
STATUS=0               # 0 pass, 1 warn, 2 fail
REPORT="/tmp/gpu_healthcheck_$(hostname)_$(date +%Y%m%d_%H%M%S).log"

log()  { echo "$1" | tee -a "$REPORT"; }
warn() { log "[WARN] $1"; [ "$STATUS" -lt 1 ] && STATUS=1; }
fail() { log "[FAIL] $1"; STATUS=2; }
ok()   { log "[ OK ] $1"; }

log "=== GPU health check: $(hostname) - $(date) ==="

# 1. Driver and GPU count
if ! command -v nvidia-smi >/dev/null 2>&1; then
  fail "nvidia-smi not found - NVIDIA driver not installed or not loaded"
  exit 2
fi

GPU_COUNT=$(nvidia-smi --query-gpu=index --format=csv,noheader 2>/dev/null | wc -l)
if [ "$GPU_COUNT" -eq "$EXPECTED_GPUS" ]; then
  ok "GPU count: $GPU_COUNT/$EXPECTED_GPUS"
else
  fail "GPU count: $GPU_COUNT/$EXPECTED_GPUS - a GPU may have fallen off the bus (check lspci, reseat, SEL)"
fi

# 2. Temperature and uncorrected ECC errors per GPU
while IFS=',' read -r idx name temp ecc; do
  idx=$(echo "$idx" | xargs); temp=$(echo "$temp" | xargs); ecc=$(echo "$ecc" | xargs)
  if [[ "$temp" =~ ^[0-9]+$ ]] && [ "$temp" -ge "$TEMP_LIMIT" ]; then
    warn "GPU $idx temperature ${temp}C (limit ${TEMP_LIMIT}C) - check airflow/fans/cooling"
  fi
  if [[ "$ecc" =~ ^[0-9]+$ ]] && [ "$ecc" -gt 0 ]; then
    fail "GPU $idx has $ecc uncorrected ECC errors (volatile) - candidate for RMA after diag"
  fi
done < <(nvidia-smi --query-gpu=index,name,temperature.gpu,ecc.errors.uncorrected.volatile.total --format=csv,noheader 2>/dev/null)
ok "Temperature and ECC scan complete"

# 3. XID errors in kernel log (driver-reported GPU faults)
XID=$(dmesg 2>/dev/null | grep -i "NVRM: Xid" | tail -n 5)
if [ -n "$XID" ]; then
  warn "Recent XID errors found in dmesg:"
  log "$XID"
else
  ok "No XID errors in dmesg"
fi

# 4. DCGM diagnostics (optional)
if [ "$DCGM_LEVEL" -gt 0 ]; then
  if command -v dcgmi >/dev/null 2>&1; then
    log "Running dcgmi diag -r $DCGM_LEVEL ..."
    if dcgmi diag -r "$DCGM_LEVEL" >>"$REPORT" 2>&1; then
      ok "DCGM diag level $DCGM_LEVEL passed"
    else
      fail "DCGM diag level $DCGM_LEVEL reported failures - see $REPORT"
    fi
  else
    warn "dcgmi not installed - skipping DCGM diagnostics"
  fi
fi

# 5. BMC System Event Log (power, fans, PSU, memory events)
if command -v ipmitool >/dev/null 2>&1; then
  SEL=$(ipmitool sel elist 2>/dev/null | tail -n 10)
  if echo "$SEL" | grep -qiE "critical|fail|error|non-recoverable|power supply"; then
    warn "Recent critical entries in BMC SEL:"
    log "$SEL"
  else
    ok "No critical entries in last 10 SEL records"
  fi
else
  warn "ipmitool not installed - skipping SEL check"
fi

case $STATUS in
  0) log "RESULT: PASS" ;;
  1) log "RESULT: WARN - review warnings before returning node to service" ;;
  2) log "RESULT: FAIL - keep node drained, isolate fault, open RMA if hardware" ;;
esac
log "Report saved to $REPORT"
exit $STATUS
