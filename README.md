# nvidia-reinstall

Fully automated reinstallation of NVIDIA drivers, compatible NVML library, CUDA Toolkit 12.5, and NVIDIA Container Toolkit on Ubuntu 20.04 / 22.04.

## Features
- Complete removal of old NVIDIA drivers, CUDA, and related components
- Disabling nouveau
- Adding up-to-date repositories and keys
- Installing the selected NVIDIA driver version (default is 570)
- Installing CUDA Toolkit 12.5 and NVML
- Installing and configuring NVIDIA Container Toolkit for Docker
- Detailed logging to `/var/log/nvidia-reinstall.log` and `/var/log/nvidia-verify.log`
- Script for verifying driver and container functionality

## Requirements
- Ubuntu 20.04 or 22.04
- root privileges (run via `sudo`)
- Internet connection
- (Optional) Docker installed for container-based checks

## Installation and Usage

1. Clone the repository or download the scripts `nvidia-reinstall.sh` and `nvidia-verify.sh`.
2. Make the scripts executable:
   ```bash
   chmod +x nvidia-reinstall.sh nvidia-verify.sh
   ```
3. Run the main script with the desired driver branch (default is 570):
   ```bash
   sudo ./nvidia-reinstall.sh [driver_branch]
   # For example:
   sudo ./nvidia-reinstall.sh 550
   ```
   The script will automatically:
   - Remove old drivers and CUDA
   - Disable nouveau
   - Add required repositories
   - Install the driver, CUDA, NVML, and Container Toolkit
   - Reboot the system

4. After reboot, run the verification script:
   ```bash
   sudo ./nvidia-verify.sh
   ```
   The script will check:
   - `nvidia-smi` on the host
   - `nvidia-smi` inside a CUDA container (if Docker is installed)
   - Test run of Ollama in a container (if Docker is installed)

## License
MIT 