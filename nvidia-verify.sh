#!/usr/bin/env bash
##############################################################################
# NVIDIA post-driver-reinstall verification script.
# Logs are written to console and /var/log/nvidia-verify.log
#
# Run: sudo ./nvidia-verify.sh
##############################################################################

set -euo pipefail
set -x                                       # подробный вывод всех команд

LOG_FILE="/var/log/nvidia-verify.log"
if [ -f "$LOG_FILE" ]; then
  rm -f "$LOG_FILE"
fi

exec > >(tee -a "$LOG_FILE") 2>&1

echo "=== $(date '+%F %T') — NVIDIA verification script started ==="

# Вычисляем версию Ubuntu для тегов контейнера
UBU_VERSION="$(lsb_release -rs)"
UBU_NUM="${UBU_VERSION/./}"

##############################################################################
# 11. Host nvidia-smi check
##############################################################################
echo "=== Step 11: host nvidia-smi check ==="
nvidia-smi

##############################################################################
# 12. Test inside CUDA container
##############################################################################
echo "=== Step 12: test inside CUDA container ==="
if command -v docker &>/dev/null; then
  docker run --rm --gpus all nvidia/cuda:12.1.0-base-ubuntu${UBU_VERSION} nvidia-smi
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
