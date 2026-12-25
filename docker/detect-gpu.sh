#!/usr/bin/env bash
set -euo pipefail

has_nvidia=0
has_dri=0
has_kfd=0
vendor="none"
dri_vendor="none"

if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
  has_nvidia=1
elif [[ -e /dev/nvidia0 || -e /dev/nvidiactl ]]; then
  has_nvidia=1
fi

if [[ -d /dev/dri ]]; then
  has_dri=1
  shopt -s nullglob
  for vendor_file in /sys/class/drm/card*/device/vendor; do
    case "$(tr -d '[:space:]' < "${vendor_file}")" in
      0x10de) dri_vendor="nvidia" ;;
      0x1002)
        if [[ "${dri_vendor}" != "nvidia" ]]; then
          dri_vendor="amd"
        fi
        ;;
      0x8086)
        if [[ "${dri_vendor}" == "none" ]]; then
          dri_vendor="intel"
        fi
        ;;
    esac
  done
  shopt -u nullglob
fi

if [[ -e /dev/kfd ]]; then
  has_kfd=1
fi

if [[ "${has_nvidia}" -eq 1 ]]; then
  vendor="nvidia"
elif [[ "${dri_vendor}" != "none" ]]; then
  vendor="${dri_vendor}"
elif [[ "${has_dri}" -eq 1 ]]; then
  vendor="dri"
fi

compose_files=("docker-compose.yml")
if [[ "${has_dri}" -eq 1 && "${vendor}" != "none" ]]; then
  compose_files+=("docker-compose.gpu-dri.yml")
fi
if [[ "${vendor}" == "amd" && "${has_kfd}" -eq 1 ]]; then
  compose_files+=("docker-compose.gpu-amd.yml")
fi
if [[ "${has_nvidia}" -eq 1 ]]; then
  compose_files+=("docker-compose.gpu-nvidia.yml")
fi

compose_file="$(IFS=:; echo "${compose_files[*]}")"

if [[ "${1:-}" == "--export" ]]; then
  printf 'GPU_VENDOR=%s\n' "${vendor}"
  printf 'COMPOSE_FILE=%s\n' "${compose_file}"
  exit 0
fi

printf 'GPU_VENDOR=%s\n' "${vendor}"
printf 'COMPOSE_FILE=%s\n' "${compose_file}"
printf 'HAS_DRI=%s\n' "${has_dri}"
printf 'HAS_KFD=%s\n' "${has_kfd}"
printf 'HAS_NVIDIA=%s\n' "${has_nvidia}"
