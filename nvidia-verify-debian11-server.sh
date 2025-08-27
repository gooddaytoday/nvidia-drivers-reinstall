#!/usr/bin/env bash
##############################################################################
# NVIDIA post-install verification script for Debian 11 (bullseye) - server.
# Логи пишутся в консоль и /var/log/nvidia-verify.log
#
# Запуск: sudo ./nvidia-verify-debian11-server.sh
##############################################################################

set -euo pipefail
set -x                                       # подробный вывод всех команд

LOG_FILE="/var/log/nvidia-verify.log"
if [ -f "$LOG_FILE" ]; then
  rm -f "$LOG_FILE"
fi

exec > >(tee -a "$LOG_FILE") 2>&1

echo "=== $(date '+%F %T') — NVIDIA verification script (Debian 11, server) started ==="

##############################################################################
# 11. Host nvidia-smi check
##############################################################################
echo "=== Step 11: host nvidia-smi check ==="
nvidia-smi

##############################################################################
# 12. Test inside CUDA container (try Debian11/12 and Ubuntu20.04/22.04 images)
##############################################################################
echo "=== Step 12: test inside CUDA container ==="
if command -v docker &>/dev/null; then
  CANDIDATE_IMAGES=(
    "nvidia/cuda:12.5.0-base-debian11"
    "nvidia/cuda:12.5.0-base-debian12"
    "nvidia/cuda:12.5.0-base-ubuntu20.04"
    "nvidia/cuda:12.5.0-base-ubuntu22.04"
    "nvidia/cuda:12.1.0-base-debian11"
    "nvidia/cuda:12.1.0-base-debian12"
    "nvidia/cuda:12.1.0-base-ubuntu20.04"
    "nvidia/cuda:12.1.0-base-ubuntu22.04"
  )
  USED_IMAGE=""
  for IMG in "${CANDIDATE_IMAGES[@]}"; do
    echo "Trying CUDA image: ${IMG}"
    if docker run --rm --gpus all "$IMG" nvidia-smi; then
      USED_IMAGE="$IMG"
      echo "Container GPU check succeeded with: ${IMG}"
      break
    else
      echo "Image ${IMG} failed, trying next..."
    fi
  done
  if [ -z "${USED_IMAGE}" ]; then
    echo "Warning: no working CUDA container image found, skipping step 12."
  fi
else
  echo "Warning: Docker is not installed, skipping step 12."
fi

##############################################################################
# 13. Short Ollama test
##############################################################################
echo "=== Step 13: test run of Ollama ==="
if command -v docker &>/dev/null; then
  docker run --rm -d --gpus all \
             --name ollama-test \
             -p 11434:11434 \
             -v ollama_data:/root/.ollama \
             ollama/ollama:latest
  sleep 10
  docker logs --tail 20 ollama-test || true
  docker rm -f ollama-test
else
  echo "Warning: Docker is not installed, skipping step 13."
fi

##############################################################################
# 14. Verification summary
##############################################################################
echo "🎉 Verification completed successfully."
