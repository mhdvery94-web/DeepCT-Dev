#!/usr/bin/env bash
# DeepCT AI — Launch Isolated e-GPU RTX 5070 Ti Worker Container (--gpus '"device=1"')
# Safely aborts cleanly (exit 0) if e-GPU /dev/nvidia1 is not attached or in Xid fault,
# allowing server-model.py gateway to automatically serve via Hot-Standby RTX 4060 (GPU 0).

set -euo pipefail

MODEL_DIR="/home/jihyo-yue/Documents/AI/model-server"
ENV_FILE="${MODEL_DIR}/.env"
IMAGE_NAME="deepct-egpu-worker:v3.2"
CONTAINER_NAME="deepct-egpu-worker"

if [ ! -f "$ENV_FILE" ]; then
    echo "[egpu-docker] ERROR: $ENV_FILE tidak ditemukan."
    exit 1
fi

# shellcheck disable=SC1090
set -a && source "$ENV_FILE" && set +a

if [ ! -c /dev/nvidia1 ]; then
    echo "[egpu-docker] INFO: /dev/nvidia1 (e-GPU) tidak terdeteksi — gateway akan memakai Hot-Standby GPU 0."
    exit 0
fi

# Guard: do not launch container if NVIDIA already flagged GPU 1 in fault/lost state
if nvidia-smi -L 2>&1 | grep -qiE "Unable to determine|Unknown Error"; then
    echo "[egpu-docker] WARN: e-GPU dalam status lost/fault — lewati start container agar GPU 0 tetap aman."
    exit 0
fi

# Mitigate Thunderbolt power spikes (cap RTX 5070 Ti at valid 250W min limit, non-fatal)
nvidia-smi -i 1 -pl 250 >/dev/null 2>&1 || true

# Ensure e-GPU PCIe device stays out of runtime PM sleep
if [ -w /sys/bus/pci/devices/0000:04:00.0/power/control ]; then
    echo "on" > /sys/bus/pci/devices/0000:04:00.0/power/control 2>/dev/null || true
fi

if [ -z "${EGPU_INTERNAL_SECRET:-}" ]; then
    echo "[egpu-docker] ERROR: EGPU_INTERNAL_SECRET belum disetel di $ENV_FILE."
    exit 1
fi

docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true

exec docker run --rm \
    --name "$CONTAINER_NAME" \
    --gpus '"device=1"' \
    --ipc=host \
    -p 127.0.0.1:8011:8011 \
    -v "${BASE_MODEL_PATH:-${MODEL_DIR}/all-models}:/models:ro" \
    -e DEEPCT_INTERNAL_SECRET="${EGPU_INTERNAL_SECRET}" \
    -e DEEPCT_WORKER_GPU_INDEX=1 \
    -e DEEPCT_WORKER_HOST=0.0.0.0 \
    -e DEEPCT_WORKER_PORT=8011 \
    -e DEEPCT_WORKER_MODE=docker-egpu \
    -e BASE_MODEL_PATH=/models \
    -e PREWARM_MODEL_NAME="${PREWARM_MODEL_NAME:-ginet-tcd-revisi}" \
    "$IMAGE_NAME"
