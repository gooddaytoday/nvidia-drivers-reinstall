#!/usr/bin/env bash
##############################################################################
# Full reinstallation of NVIDIA drivers of the selected branch, compatible NVML
# library, CUDA Toolkit 12.5, and NVIDIA Container Toolkit on Ubuntu 20.04 / 22.04.
#
#  • Log is written to console and /var/log/nvidia-reinstall.log
#  • Run:  sudo ./nvidia-reinstall.sh  [driver_branch]   (default is 570)
##############################################################################

set -euo pipefail
set -x                                       # detailed output of all commands
trap '' PIPE

LOG_FILE="/var/log/nvidia-reinstall.log"

# if /var/log/nvidia-reinstall.log exists, delete it
if [ -f "$LOG_FILE" ]; then
  rm -f "$LOG_FILE"
fi

# Duplicate output to file
exec > >(tee -a "$LOG_FILE") 2>&1
set +o pipefail
echo "=== $(date '+%F %T') — nvidia-reinstall script started ==="
set -o pipefail

##############################################################################
# 0. Privilege check and environment preparation
##############################################################################
if [[ $EUID -ne 0 ]]; then
  echo "Error: script must be run as root (sudo)." ; exit 1
fi

DRIVER_BRANCH="${1:-570}"                    # 530 / 535 / 550 / 560 / 570 …

# directories for keys
mkdir -p /etc/apt/keyrings

##############################################################################
# Helper function: safe apt update
##############################################################################
safe_update() {
  if ! apt-get -o Acquire::AllowInsecureRepositories=true \
               -o Acquire::Check-Valid-Until=false \
               update; then
    echo "Warning: apt-get update failed, continuing."
  fi
}

##############################################################################
# 1. System information
##############################################################################
UBU_VERSION="$(lsb_release -rs)"             # 20.04 / 22.04
UBU_CODENAME="$(lsb_release -cs)"            # focal / jammy
UBU_NUM="${UBU_VERSION/./}"                  # 2004 / 2204
DIST_ID=$(. /etc/os-release; echo "${ID}${VERSION_ID}")  # ubuntu20.04 / ubuntu22.04

##############################################################################
# 2. Remove previous NVIDIA, CUDA, and NCT packages
##############################################################################
echo "=== Step 2: completely removing old NVIDIA/CUDA packages ==="
if dpkg -l | awk '$1=="ii"{print $2}' | \
   grep -E -q '^(nvidia-.*|cuda.*|libnvidia-.*|nvidia-container-toolkit|nvidia-docker2)$'; then
  echo "Detected installed NVIDIA/CUDA packages, performing cleanup..."
  apt-get purge -y '^nvidia-.*' '^cuda.*' '^libnvidia-.*' \
                     nvidia-container-toolkit nvidia-docker2 || true
  apt-get autoremove -y || true
  apt-get clean
else
  echo "No NVIDIA/CUDA packages detected; skipping cleanup."
fi

##############################################################################
# 3. Clean up NVIDIA repositories and keys
##############################################################################
echo "=== Step 3: cleaning up old repositories and keys ==="
# Remove repo lists only if they exist
if compgen -G "/etc/apt/sources.list.d/cuda*.list" > /dev/null; then
  echo "Found CUDA repo entries, removing..."
  rm -f /etc/apt/sources.list.d/cuda*.list
else
  echo "No CUDA repo entries found; skipping."
fi

if [ -f /etc/apt/sources.list.d/nvidia-docker.list ]; then
  echo "Found NVIDIA Docker repo, removing..."
  rm -f /etc/apt/sources.list.d/nvidia-docker.list
else
  echo "NVIDIA Docker repo not found; skipping."
fi

if [ -f /etc/apt/sources.list.d/graphics-drivers-ppa.list ]; then
  echo "Found graphics-drivers PPA, removing..."
  rm -f /etc/apt/sources.list.d/graphics-drivers-ppa.list
else
  echo "graphics-drivers PPA not found; skipping."
fi

# Remove keys only if present
if [ -f /etc/apt/trusted.gpg.d/cuda-archive-keyring.gpg ]; then
  echo "Found legacy CUDA key in trusted.gpg.d, removing..."
  rm -f /etc/apt/trusted.gpg.d/cuda-archive-keyring.gpg
fi

if [ -f /etc/apt/keyrings/cuda-archive-keyring.gpg ]; then
  echo "Found CUDA keyring, removing..."
  rm -f /etc/apt/keyrings/cuda-archive-keyring.gpg
else
  echo "CUDA keyring not found; skipping."
fi

if [ -f /etc/apt/keyrings/nvidia-container-toolkit.gpg ]; then
  echo "Found NCT keyring, removing..."
  rm -f /etc/apt/keyrings/nvidia-container-toolkit.gpg
else
  echo "NCT keyring not found; skipping."
fi

# Remove apt-key entries if they exist
if command -v apt-key >/dev/null 2>&1; then
  if apt-key list 2>/dev/null | grep -q 7FA2AF80; then
    echo "Found NVIDIA repo key 7FA2AF80, deleting..."
    apt-key del 7FA2AF80 2>/dev/null || true
  else
    echo "Key 7FA2AF80 not present; skipping."
  fi
  if apt-key list 2>/dev/null | grep -q 3BF863CC; then
    echo "Found CUDA repo key 3BF863CC, deleting..."
    apt-key del 3BF863CC 2>/dev/null || true
  else
    echo "Key 3BF863CC not present; skipping."
  fi
fi

# 3.2. Disable all third-party PPAs so their broken keys don't break update
echo "=== Step 3.2: temporarily disabling third-party PPAs ==="
for f in /etc/apt/sources.list.d/*.list; do
  [[ -e "$f" ]] || continue         # no files
  [[ $f =~ cuda|nvidia-docker|graphics-drivers ]] && continue
  mv "$f" "${f}.disabled" || true
done

##############################################################################
# 4. Disable nouveau
##############################################################################
echo "=== Step 4: disabling nouveau driver ==="
if ! grep -q "blacklist nouveau" /etc/modprobe.d/blacklist-nouveau.conf 2>/dev/null; then
  cat >/etc/modprobe.d/blacklist-nouveau.conf <<'EOF'
blacklist nouveau
options nouveau modeset=0
EOF
  update-initramfs -u
fi

##############################################################################
# 5. Basic utilities and graphics-drivers PPA
##############################################################################
echo "=== Step 5: installing basic utilities ==="
safe_update
apt-get install -y wget curl gnupg lsb-release ca-certificates software-properties-common

echo "=== Step 5.1: adding graphics-drivers PPA ==="
add-apt-repository -y ppa:graphics-drivers/ppa

##############################################################################
# 6. CUDA 12.5 network repository
##############################################################################
echo "=== Step 6: adding CUDA 12.5 repository ==="
CUDA_KEY_URL="https://developer.download.nvidia.com/compute/cuda/repos/ubuntu${UBU_NUM}/x86_64/3bf863cc.pub"
curl -fsSL "$CUDA_KEY_URL" | gpg --dearmor -o /etc/apt/keyrings/cuda-archive-keyring.gpg

cat >/etc/apt/sources.list.d/cuda.list <<EOF
deb [signed-by=/etc/apt/keyrings/cuda-archive-keyring.gpg] \
https://developer.download.nvidia.com/compute/cuda/repos/ubuntu${UBU_NUM}/x86_64/ /
EOF

cat >/etc/apt/preferences.d/cuda-repository-pin-600 <<EOF
Package: cuda-*
Pin: origin developer.download.nvidia.com
Pin-Priority: 600
EOF

##############################################################################
# 7. NVIDIA Container Toolkit repository
##############################################################################
echo "=== Step 7: adding NVIDIA Container Toolkit repository ==="
curl -fsSL https://nvidia.github.io/nvidia-docker/gpgkey \
     | gpg --dearmor -o /etc/apt/keyrings/nvidia-container-toolkit.gpg

curl -fsSL "https://nvidia.github.io/nvidia-docker/${DIST_ID}/nvidia-docker.list" \
     | sed 's#deb https://#deb [signed-by=/etc/apt/keyrings/nvidia-container-toolkit.gpg] https://#' \
     > /etc/apt/sources.list.d/nvidia-docker.list

##############################################################################
# 8. Select exact driver and NVML versions
##############################################################################
echo "=== Step 8: updating package lists and selecting versions ==="
safe_update

driver_full_ver=$(apt-cache madison "nvidia-driver-${DRIVER_BRANCH}" | head -n1 | awk '{print $3}')
if [[ -z "$driver_full_ver" ]]; then
  echo "Error: package nvidia-driver-${DRIVER_BRANCH} not found." ; exit 1
fi

echo "Will be installed:"
echo "  nvidia-driver-${DRIVER_BRANCH} = ${driver_full_ver}"
echo "  cuda-nvml-dev-12-5            = latest"

##############################################################################
# 9. Install driver, NVML, and CUDA
##############################################################################
echo "=== Step 9: installing driver, NVML, and CUDA ==="
DEBIAN_FRONTEND=noninteractive apt-get install -y \
      "nvidia-driver-${DRIVER_BRANCH}=${driver_full_ver}" \
      cuda-nvml-dev-12-5 \
      cuda-toolkit-12-5

##############################################################################
# 10. NVIDIA Container Toolkit
##############################################################################
echo "=== Step 10: installing NVIDIA Container Toolkit ==="
apt-get install -y nvidia-container-toolkit nvidia-container-runtime

echo "=== Step 10.1: configuring Docker runtime ==="
if command -v docker &>/dev/null; then
  nvidia-ctk runtime configure --runtime=docker
  systemctl restart docker
else
  echo "Warning: Docker is not installed, step 10.1 skipped."
fi

echo "=== Step 10.2: rebooting system to apply new driver ==="
reboot

# Installation script finished

# 🎉 Installation complete. After reboot, run the verification script:
echo "  sudo bash $(dirname "$0")/nvidia-verify.sh"
exit 0
