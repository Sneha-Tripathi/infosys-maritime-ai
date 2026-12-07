#!/usr/bin/env bash
# FreightQuote AI container entrypoint: detect the hardware, pick the AI mode, then start the server (which also starts the background worker).
#   AI_MODE=AUTO (default) | FULL | LITE | OFF
set -euo pipefail
log() { echo "[entrypoint] $*"; }
ge()  { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a >= b) }'; }     # float a >= b

mkdir -p "${APP_DATA_DIR:-/data}" "${HF_HOME:-/hf-cache}" 2>/dev/null || true

# ---- 1. what hardware do we have? -------------------------------------------------------------------------------------------------
GPU_NAME=""; VRAM_GB=0
if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
  line=$(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader,nounits 2>/dev/null | sort -t, -k2 -nr | head -1 || true)
  if [ -n "$line" ]; then
    GPU_NAME=$(echo "$line" | cut -d, -f1 | xargs)
    VRAM_MIB=$(echo "$line" | cut -d, -f2 | xargs)
    VRAM_GB=$(awk -v m="${VRAM_MIB:-0}" 'BEGIN { printf "%.1f", m/1024 }')
  fi
fi
RAM_GB=$(awk '/MemTotal/ { printf "%.1f", $2/1048576 }' /proc/meminfo)
for f in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do      # respect a container memory limit
  if [ -r "$f" ]; then
    lim=$(cat "$f" 2>/dev/null || true)
    if [[ "$lim" =~ ^[0-9]+$ ]]; then
      lim_gb=$(awk -v b="$lim" 'BEGIN { printf "%.1f", b/1073741824 }')
      if ge "$RAM_GB" "$lim_gb"; then RAM_GB="$lim_gb"; fi
    fi
  fi
done
CORES=$(nproc 2>/dev/null || echo 1)

# ---- 2. thresholds (override in .env if you want) ---------------------------------------------------------------------------------
FULL_MIN=${AI_FULL_MIN_VRAM_GB:-11}     # "12 GB" cards report a little under 12
LITE_MIN=${AI_LITE_MIN_VRAM_GB:-3.5}    # "4 GB" cards
RAM_MIN=${AI_CPU_MIN_RAM_GB:-15}        # "16 GB" machines report a little under 16
CORES_MIN=${AI_CPU_MIN_CORES:-4}        # fewer cores = too slow for a 3B model
export AI_FULL_MIN_VRAM_GB="$FULL_MIN" AI_LITE_MIN_VRAM_GB="$LITE_MIN" AI_CPU_MIN_RAM_GB="$RAM_MIN" AI_CPU_MIN_CORES="$CORES_MIN"

# ---- 3. choose the mode -----------------------------------------------------------------------------------------------------------
REQ=$(echo "${AI_MODE:-AUTO}" | tr '[:lower:]' '[:upper:]')
if   [ -n "$GPU_NAME" ] && ge "$VRAM_GB" "$FULL_MIN"; then AUTO_MODE=FULL; WHY="$GPU_NAME, ${VRAM_GB} GB VRAM -> both models on the GPU in 16-bit"
elif [ -n "$GPU_NAME" ] && ge "$VRAM_GB" "$LITE_MIN"; then AUTO_MODE=LITE; WHY="$GPU_NAME, ${VRAM_GB} GB VRAM -> both models in 4-bit (NF4)"
elif ge "$RAM_GB" "$RAM_MIN" && ge "$CORES" "$CORES_MIN"; then AUTO_MODE=LITE; WHY="CPU only, ${RAM_GB} GB RAM, ${CORES} cores -> GGUF Q4 language model, translation off"
else AUTO_MODE=OFF; WHY="no usable GPU and only ${RAM_GB} GB RAM / ${CORES} cores -> AI models disabled"; fi

case "$REQ" in
  OFF)  MODE=OFF; WHY="forced by AI_MODE=OFF - AI models disabled" ;;
  LITE) MODE=LITE; WHY="forced by AI_MODE=LITE"
        if [ "$AUTO_MODE" = "OFF" ]; then WHY="$WHY (hardware looks weak: ${RAM_GB} GB RAM, ${CORES} cores - expect slow answers)"; fi ;;
  FULL) if [ "$AUTO_MODE" = "FULL" ]; then MODE=FULL; else MODE="$AUTO_MODE"; WHY="AI_MODE=FULL needs an NVIDIA GPU with ${FULL_MIN}+ GB VRAM - falling back to $AUTO_MODE. $WHY"; fi ;;
  AUTO|"") MODE="$AUTO_MODE" ;;
  *)    log "unknown AI_MODE='$REQ' - using automatic choice"; MODE="$AUTO_MODE" ;;
esac
export AI_MODE="$MODE"

if [ -z "${INGEST_KEY:-}" ]; then          # key for POST /ingest/<table>; kept in the data volume so it survives restarts
  KF="${APP_DATA_DIR:-/data}/.ingest_key"
  [ -s "$KF" ] || python -c "import secrets; print(secrets.token_urlsafe(12))" > "$KF"
  INGEST_KEY=$(cat "$KF"); export INGEST_KEY
fi

log "================================================================"
log " Hardware : GPU=${GPU_NAME:-none} VRAM=${VRAM_GB}GB | RAM=${RAM_GB}GB | CPU cores=${CORES}"
log " AI mode  : ${MODE}   (requested: ${REQ})"
log " Reason   : ${WHY}"
log " Data dir : ${APP_DATA_DIR:-/data} | model cache: ${HF_HOME:-/hf-cache} | knowledge base folder: ${KB_DRIVE_DIR:-/kb}"
if [ "$MODE" != "OFF" ]; then log " First start downloads the models (several GB) - the app is usable meanwhile; watch Admin > GPU/AI panel."; fi
if [ "${DEMO_MODE:-1}" != "0" ]; then log " DEMO_MODE=1: demo logins are shown on the sign-in page (admin@infosys.com / Admin@123). Set DEMO_MODE=0 + ADMIN_PASSWORD for real use."; fi
log "================================================================"

exec "$@"
