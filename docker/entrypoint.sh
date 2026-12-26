#!/usr/bin/env bash
set -euo pipefail

export DISPLAY="${DISPLAY:-:1}"

AGENT_USER="${AGENT_USER:-agent}"
AGENT_HOME="/home/${AGENT_USER}"
AGENT_UID="$(id -u "${AGENT_USER}")"
AGENT_RUNTIME="/run/user/${AGENT_UID}"
GITHUB_TOKEN_FILE="${GITHUB_TOKEN_FILE:-/run/secrets/github-token}"

VNC_DISPLAY="${VNC_DISPLAY:-1}"
VNC_PORT="$((5900 + VNC_DISPLAY))"
VNC_RESOLUTION="${VNC_RESOLUTION:-1280x720}"
VNC_DEPTH="${VNC_DEPTH:-24}"
NOVNC_PORT="${NOVNC_PORT:-6080}"
WORKER_POOL_NAME="${CURSOR_WORKER_POOL_NAME:-default}"
WORKER_IDLE_TIMEOUT="${CURSOR_WORKER_IDLE_RELEASE_TIMEOUT:-600}"
WORKER_MANAGEMENT_ADDR="${CURSOR_WORKER_MANAGEMENT_ADDR:-0.0.0.0:8080}"

mkdir -p /run/dbus "${AGENT_RUNTIME}" /workspace "${AGENT_HOME}/.vnc"
for i in $(seq 1 20); do
  mkdir -p "/workspace-${i}"
done
chown "${AGENT_USER}:${AGENT_USER}" "${AGENT_RUNTIME}" "${AGENT_HOME}/.vnc" /workspace
for i in $(seq 1 20); do
  chown "${AGENT_USER}:${AGENT_USER}" "/workspace-${i}"
done
chmod 700 "${AGENT_RUNTIME}"

if [[ ! -S /run/dbus/system_bus_socket ]]; then
  dbus-daemon --system --fork
fi

agent_env=(
  "HOME=${AGENT_HOME}"
  "DISPLAY=${DISPLAY}"
  "LANG=${LANG:-en_US.UTF-8}"
  "LC_ALL=${LC_ALL:-en_US.UTF-8}"
  "LANGUAGE=${LANGUAGE:-en_US:en}"
  "XDG_RUNTIME_DIR=${AGENT_RUNTIME}"
  "XDG_SESSION_TYPE=x11"
  "XDG_CURRENT_DESKTOP=GNOME-Flashback:GNOME"
  "GNOME_SHELL_SESSION_MODE=classic"
  "GDK_BACKEND=x11"
  "LIBGL_ALWAYS_SOFTWARE=1"
  "GALLIUM_DRIVER=llvmpipe"
)

configure_github_auth() {
  if [[ ! -f "${GITHUB_TOKEN_FILE}" ]]; then
    echo "GitHub token file not found at ${GITHUB_TOKEN_FILE}; skipping GitHub auth setup." >&2
    return 0
  fi

  local token
  token="$(tr -d '[:space:]' < "${GITHUB_TOKEN_FILE}")"
  if [[ -z "${token}" ]]; then
    echo "GitHub token file is empty; skipping GitHub auth setup." >&2
    return 0
  fi

  runuser -u "${AGENT_USER}" -- env "${agent_env[@]}" GITHUB_TOKEN="${token}" GH_TOKEN="${token}" \
    bash -c 'git config --global credential.helper store
printf "https://oauth2:%s@github.com\n" "${GITHUB_TOKEN}" > "${HOME}/.git-credentials"
chmod 600 "${HOME}/.git-credentials"
export GITHUB_TOKEN GH_TOKEN'
}

vnc_args=(
  ":${VNC_DISPLAY}"
  -geometry "${VNC_RESOLUTION}"
  -depth "${VNC_DEPTH}"
  -localhost yes
)

if [[ -n "${VNC_PASSWORD:-}" ]]; then
  runuser -u "${AGENT_USER}" -- env "${agent_env[@]}" VNC_PASSWORD="${VNC_PASSWORD}" \
    bash -c 'printf "%s\n" "${VNC_PASSWORD}" | tigervncpasswd -f > "${HOME}/.vnc/passwd" && chmod 600 "${HOME}/.vnc/passwd"'
  vnc_args+=( -SecurityTypes VncAuth )
else
  vnc_args+=( -SecurityTypes None )
fi

runuser -u "${AGENT_USER}" -- env "${agent_env[@]}" \
  vncserver -kill ":${VNC_DISPLAY}" >/dev/null 2>&1 || true

runuser -u "${AGENT_USER}" -- env "${agent_env[@]}" \
  vncserver "${vnc_args[@]}"

configure_github_auth

configure_opencode() {
  if [[ ! -x /usr/local/bin/configure-opencode ]]; then
    echo "OpenCode configure script is missing; skipping provider setup." >&2
    return 0
  fi

  runuser -u "${AGENT_USER}" -- env "${agent_env[@]}" \
    PATH="/home/${AGENT_USER}/bin:/home/${AGENT_USER}/.opencode/bin:/home/${AGENT_USER}/.cursor/bin:/home/${AGENT_USER}/.local/bin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    DEEPSEEK_API_KEY="${DEEPSEEK_API_KEY:-}" \
    ANTHROPIC_API_KEY="${ANTHROPIC_API_KEY:-}" \
    OPENAI_API_KEY="${OPENAI_API_KEY:-}" \
    OPENCODE_MODEL="${OPENCODE_MODEL:-}" \
    /usr/local/bin/configure-opencode
}

if ! configure_opencode; then
  echo "OpenCode provider setup failed; continuing desktop startup." >&2
fi

for _ in $(seq 1 30); do
  if runuser -u "${AGENT_USER}" -- env "${agent_env[@]}" xdpyinfo >/dev/null 2>&1; then
    break
  fi
  sleep 2
done

if [[ -z "${CURSOR_API_KEY:-}" ]]; then
  echo "CURSOR_API_KEY is not set; log in with 'agent login' and start the worker manually." >&2
else
  worker_env=("${agent_env[@]}")
  if [[ -f "${GITHUB_TOKEN_FILE}" ]]; then
    token="$(tr -d '[:space:]' < "${GITHUB_TOKEN_FILE}")"
    worker_env+=( "GITHUB_TOKEN=${token}" "GH_TOKEN=${token}" )
  fi
  worker_env+=( "CURSOR_API_KEY=${CURSOR_API_KEY}" )

  worker_args=(
    worker
    --pool "${WORKER_POOL_NAME}"
    --worker-dir /workspace
    --idle-release-timeout "${WORKER_IDLE_TIMEOUT}"
    --management-addr "${WORKER_MANAGEMENT_ADDR}"
    start
    --verbose
  )

  runuser -u "${AGENT_USER}" -- env "${worker_env[@]}" \
    agent "${worker_args[@]}" &
fi

exec websockify --web /usr/share/novnc/ "${NOVNC_PORT}" "localhost:${VNC_PORT}"
