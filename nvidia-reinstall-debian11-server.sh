#!/usr/bin/env bash
##############################################################################
# Полная переустановка серверных драйверов NVIDIA (ветка по выбору или авто),
# совместимой библиотеки NVML, CUDA Toolkit 12.5 и NVIDIA Container Toolkit
# на Debian 11 (bullseye).
#
# Устанавливается именно серверный вариант драйвера, если он доступен в репо:
#  - предпочитается пакет: nvidia-driver-<branch>-server
#  - альтернативный вариант: nvidia-driver-server-<branch>
# Если ни один из серверных пакетов недоступен, выполняется безопасный
# fallback на авто-метапакет cuda-drivers (с предупреждением).
#
#  • Логи пишутся в консоль и /var/log/nvidia-reinstall.log
#  • Запуск:  sudo ./nvidia-reinstall-debian11-server.sh  [driver_branch]   (по умолчанию 570)
##############################################################################

set -euo pipefail
set -x                                       # подробный вывод всех команд
trap '' PIPE

LOG_FILE="/var/log/nvidia-reinstall.log"

# если /var/log/nvidia-reinstall.log существует — удалить
if [ -f "$LOG_FILE" ]; then
  rm -f "$LOG_FILE"
fi

# Дублирование вывода в файл
exec > >(tee -a "$LOG_FILE") 2>&1
set +o pipefail
echo "=== $(date '+%F %T') — nvidia-reinstall (Debian 11, server driver) started ==="
set -o pipefail

##############################################################################
# 0. Проверка прав и подготовка окружения
##############################################################################
if [[ $EUID -ne 0 ]]; then
  echo "Error: script must be run as root (sudo)." ; exit 1
fi

DRIVER_BRANCH="${1:-570}"                    # 530 / 535 / 550 / 560 / 570 …

# директории для keyrings
mkdir -p /etc/apt/keyrings

##############################################################################
# Вспомогательная функция: безопасный apt update
##############################################################################
safe_update() {
  if ! apt-get -o Acquire::AllowInsecureRepositories=true \
               -o Acquire::Check-Valid-Until=false \
               update; then
    echo "Warning: apt-get update failed, continuing."
  fi
}

##############################################################################
# 1. Информация о системе
##############################################################################
. /etc/os-release
DEB_ID="${ID:-debian}"
DEB_VERSION="${VERSION_ID:-11}"
DEB_CODENAME="${VERSION_CODENAME:-bullseye}"
DIST_ID="${DEB_ID}${DEB_VERSION}"           # debian11

echo "Detected: ID=${DEB_ID}, VERSION_ID=${DEB_VERSION}, CODENAME=${DEB_CODENAME}"

##############################################################################
# 2. Удаление предыдущих пакетов NVIDIA/CUDA/NCT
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
# 3. Очистка старых репозиториев и ключей
##############################################################################
echo "=== Step 3: cleaning up old repositories and keys ==="
# Удаляем только если существуют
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

# Чистим возможные старые списки libnvidia-container (без signed-by), чтобы избежать NO_PUBKEY
if compgen -G "/etc/apt/sources.list.d/*nvidia-container*.list" > /dev/null; then
  echo "Found libnvidia-container repo entries, removing..."
  rm -f /etc/apt/sources.list.d/*nvidia-container*.list
else
  echo "No libnvidia-container repo entries found; skipping."
fi

# Удаляем ключи, если присутствуют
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

# Удаляем возможные apt-key записи, если бинарь есть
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

##############################################################################
# 4. Отключение nouveau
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
# 5. Базовые утилиты
##############################################################################
echo "=== Step 5: installing basic utilities ==="
safe_update
apt-get install -y wget curl gnupg ca-certificates

##############################################################################
# 5.1. Включение contrib/non-free для Debian 11 (bullseye)
##############################################################################
echo "=== Step 5.1: enabling contrib and non-free components (Debian 11) ==="
enable_contrib_nonfree() {
  local files=(/etc/apt/sources.list /etc/apt/sources.list.d/*.list)
  for f in "${files[@]}"; do
    [ -f "$f" ] || continue
    # Добавляем contrib non-free только на строки deb ... bullseye*, где их нет
    sed -i -E '/^[[:space:]]*deb .* (bullseye|bullseye-security)[[:space:]]/ { /(contrib|non-free)/! s/(^[[:space:]]*deb .* (bullseye|bullseye-security)[^#]* main)([[:space:]]|$)/\1 contrib non-free\3/ }' "$f" || true
  done
}
enable_contrib_nonfree

##############################################################################
# 6. Добавление репозитория CUDA 12.5 (с fallback)
##############################################################################
echo "=== Step 6: adding CUDA 12.5 repository (Debian 11) ==="

add_cuda_repo() {
  local cuda_dist="debian${DEB_VERSION}"
  local key_tmp="/tmp/cuda-key-3bf863cc.pub"
  local key_url="https://developer.download.nvidia.com/compute/cuda/repos/${cuda_dist}/x86_64/3bf863cc.pub"

  rm -f "$key_tmp"
  if curl -fsSL "$key_url" -o "$key_tmp"; then
    echo "Using CUDA repo: ${cuda_dist}"
  else
    echo "Warning: CUDA repo for ${cuda_dist} not found. Falling back to debian10."
    cuda_dist="debian10"
    key_url="https://developer.download.nvidia.com/compute/cuda/repos/${cuda_dist}/x86_64/3bf863cc.pub"
    curl -fsSL "$key_url" -o "$key_tmp"
  fi

  gpg --dearmor -o /etc/apt/keyrings/cuda-archive-keyring.gpg "$key_tmp"
  rm -f "$key_tmp"

  cat >/etc/apt/sources.list.d/cuda.list <<EOF
deb [signed-by=/etc/apt/keyrings/cuda-archive-keyring.gpg] https://developer.download.nvidia.com/compute/cuda/repos/${cuda_dist}/x86_64/ /
EOF

  cat >/etc/apt/preferences.d/cuda-repository-pin-600 <<EOF
Package: cuda-*
Pin: origin developer.download.nvidia.com
Pin-Priority: 600
EOF
}

add_cuda_repo

##############################################################################
# 7. Репозиторий NVIDIA Container Toolkit (через libnvidia-container, с fallback)
##############################################################################
echo "=== Step 7: adding NVIDIA Container Toolkit repository (libnvidia-container) ==="

NCT_ENABLED=1

add_nct_repo() {
  local key_path="/etc/apt/keyrings/nvidia-container-toolkit.gpg"
  local list_path="/etc/apt/sources.list.d/nvidia-container-toolkit.list"
  curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
       | gpg --dearmor -o "${key_path}"

  local success=0
  local tried=""
  for distro in "debian${DEB_VERSION}" "debian11" "debian10"; do
    tried+=" ${distro}"
    if curl -fsSL "https://nvidia.github.io/libnvidia-container/${distro}/libnvidia-container.list" \
      | sed "s#deb https://#deb [signed-by=${key_path}] https://#g" \
      | sed "s# stable# stable#" \
      > "${list_path}"; then
      echo "Using libnvidia-container repo: ${distro}"
      success=1
      break
    fi
  done
  if [[ ${success} -ne 1 ]]; then
    echo "Warning: libnvidia-container repo not found for:${tried}. Skipping NCT setup."
    rm -f "${list_path}"
    return 1
  fi
  return 0
}

if ! add_nct_repo; then
  NCT_ENABLED=0
fi

##############################################################################
# 8. Обновление индексов и выбор серверной версии драйвера
##############################################################################
echo "=== Step 8: updating package lists and selecting server driver versions ==="
safe_update

# Пытаемся найти серверный пакет драйвера по известным шаблонам
driver_pkg=""
driver_full_ver=""

for candidate in \
  "nvidia-driver-${DRIVER_BRANCH}-server" \
  "nvidia-driver-server-${DRIVER_BRANCH}"; do
  cand_ver="$(apt-cache madison "${candidate}" 2>/dev/null | head -n1 | awk '{print $3}')"
  if [[ -n "${cand_ver}" ]]; then
    driver_pkg="${candidate}"
    driver_full_ver="${cand_ver}"
    break
  fi
done

if [[ -n "${driver_pkg}" ]]; then
  echo "Will be installed:"
  echo "  ${driver_pkg}              = ${driver_full_ver}"
  echo "  cuda-nvml-dev-12-5         = latest"
  echo "  cuda-toolkit-12-5          = latest"
else
  echo "Server driver package not found for branch ${DRIVER_BRANCH}."
  echo "Will attempt fallback to standard desktop driver meta-package:"
  echo "  nvidia-driver              = latest"
  echo "  cuda-nvml-dev-12-5         = latest"
  echo "  cuda-toolkit-12-5          = latest"
fi

##############################################################################
# 9. Установка драйвера (server), NVML и CUDA
##############################################################################
echo "=== Step 9: installing server driver, NVML, and CUDA ==="
if [[ -n "${driver_pkg}" ]]; then
  DEBIAN_FRONTEND=noninteractive apt-get install -y \
        "${driver_pkg}=${driver_full_ver}" \
        cuda-nvml-dev-12-5 \
        cuda-toolkit-12-5
else
  # Fallback: стандартный драйвер (desktop meta), если серверная ветка недоступна
  set +e
  DEBIAN_FRONTEND=noninteractive apt-get install -y \
        nvidia-driver \
        cuda-nvml-dev-12-5 \
        cuda-toolkit-12-5
  rc=$?
  set -e
  if [[ $rc -ne 0 ]]; then
    echo "Warning: failed to install 'nvidia-driver'. Trying 'cuda-drivers' fallback..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y \
          cuda-drivers \
          cuda-nvml-dev-12-5 \
          cuda-toolkit-12-5
  fi
fi

##############################################################################
# 10. NVIDIA Container Toolkit
##############################################################################
echo "=== Step 10: installing NVIDIA Container Toolkit ==="
if (( NCT_ENABLED )); then
  if DEBIAN_FRONTEND=noninteractive apt-get install -y nvidia-container-toolkit; then
    echo "=== Step 10.1: configuring Docker runtime ==="
    if command -v docker &>/dev/null; then
      nvidia-ctk runtime configure --runtime=docker
      systemctl restart docker
    else
      echo "Warning: Docker is not installed, step 10.1 skipped."
    fi
  else
    echo "Warning: failed to install NVIDIA Container Toolkit; skipping."
  fi
else
  echo "Warning: NVIDIA Container Toolkit repo unavailable; skipping installation."
fi

##############################################################################
# 11. Перезагрузка для активации нового драйвера
##############################################################################
echo "=== Step 11: rebooting system to apply new driver ==="
reboot

# Скрипт завершён

# 🎉 После перезагрузки запустите скрипт проверки:
echo "  sudo bash $(dirname "$0")/nvidia-verify-debian11-server.sh"
exit 0
