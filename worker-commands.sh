#!/usr/bin/env bash
set -euo pipefail

AGENT_USER="${AGENT_USER:-agent}"
AGENT_HOME="${AGENT_HOME:-/home/${AGENT_USER}}"
STATE_DIR="${AGENT_HOME}/.worker-commands"
WORKER_IDS=(1 2 3 4 5 6)

agent_env=(
  "HOME=${AGENT_HOME}"
  "DISPLAY=${DISPLAY:-:1}"
  "LANG=${LANG:-en_US.UTF-8}"
  "LC_ALL=${LC_ALL:-en_US.UTF-8}"
)

usage() {
  cat <<'EOF'
Usage: worker-commands.sh <command> [worker-id ...]

Commands:
  start              Start workers (default if no command given). IDs 1-6, or all.
  list               Show worker status.
  kill               Stop a worker by ID.
  create-workspace   Create /workspace-<id> as agent:agent (must run as root).

Examples:
  worker-commands.sh start
  worker-commands.sh start 1 3
  worker-commands.sh list
  worker-commands.sh kill 2
  worker-commands.sh create-workspace
EOF
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

is_root() {
  [[ "$(id -u)" -eq 0 ]]
}

require_agent_or_root() {
  if is_root; then
    return 0
  fi
  [[ "$(id -un)" == "${AGENT_USER}" ]] || die "must run as ${AGENT_USER} or root"
}

require_root() {
  is_root || die "must run as root"
}

ensure_state_dir() {
  if [[ ! -d "${STATE_DIR}" ]]; then
    if is_root; then
      mkdir -p "${STATE_DIR}"
      chown "${AGENT_USER}:${AGENT_USER}" "${STATE_DIR}"
    else
      mkdir -p "${STATE_DIR}"
    fi
  elif is_root; then
    chown "${AGENT_USER}:${AGENT_USER}" "${STATE_DIR}"
  fi
}

with_lock() {
  ensure_state_dir
  local lock_file="${STATE_DIR}/.lock"
  (
    flock 9
    "$@"
  ) 9>"${lock_file}"
}

run_as_agent() {
  require_agent_or_root
  if is_root; then
    runuser -u "${AGENT_USER}" -- env "${agent_env[@]}" "$@"
  else
    env "${agent_env[@]}" "$@"
  fi
}

validate_worker_id() {
  local id="$1"
  [[ "${id}" =~ ^[1-6]$ ]] || die "worker id must be 1-6, got: ${id}"
}

expand_worker_ids() {
  if [[ $# -eq 0 ]]; then
    printf '%s\n' "${WORKER_IDS[@]}"
    return 0
  fi
  local id
  for id in "$@"; do
    validate_worker_id "${id}"
    printf '%s\n' "${id}"
  done
}

worker_name() {
  printf 'laptop-worker-%s' "$1"
}

worker_port() {
  printf '%s' $((8079 + "$1"))
}

worker_dir() {
  printf '/workspace-%s' "$1"
}

worker_out_log() {
  printf '%s/worker-%s.out.log' "${AGENT_HOME}" "$1"
}

worker_err_log() {
  printf '%s/.worker-%s.err.log' "${AGENT_HOME}" "$1"
}

worker_data_dir() {
  local id="$1"
  if [[ "${id}" == 1 ]]; then
    return 1
  fi
  if [[ "${id}" == 2 ]]; then
    printf '%s/.local/share/cursor-agent-1\n' "${AGENT_HOME}"
    return 0
  fi
  printf '%s/.local/share/cursor-agent-%s\n' "${AGENT_HOME}" "${id}"
}

pid_file_for() {
  printf '%s/laptop-worker-%s.pid\n' "${STATE_DIR}" "$1"
}

port_listening() {
  local port="$1"
  ss -ltnH "sport = :${port}" 2>/dev/null | grep -q .
}

worker_pid() {
  local id="$1"
  local pid_file pid

  pid_file="$(pid_file_for "${id}")"
  [[ -f "${pid_file}" ]] || return 1

  pid="$(<"${pid_file}")"
  [[ -n "${pid}" ]] || return 1
  kill -0 "${pid}" 2>/dev/null || return 1
  printf '%s' "${pid}"
}

worker_status() {
  local id="$1"
  if worker_pid "${id}" >/dev/null; then
    printf 'running'
    return 0
  fi
  if port_listening "$(worker_port "${id}")"; then
    printf 'port-in-use'
    return 0
  fi
  printf 'stopped'
}

chown_agent() {
  local path="$1"
  chown "${AGENT_USER}:${AGENT_USER}" "${path}"
}

ensure_workspace() {
  local id="$1"
  local dir
  dir="$(worker_dir "${id}")"

  if [[ ! -d "${dir}" ]]; then
    die "${dir} does not exist; run as root: worker-commands.sh create-workspace ${id}"
  fi

  if is_root; then
    chown_agent "${dir}"
  fi
}

ensure_data_dir() {
  local id="$1" data_dir

  if ! data_dir="$(worker_data_dir "${id}")"; then
    return 0
  fi

  if [[ ! -d "${data_dir}" ]]; then
    if is_root; then
      mkdir -p "${data_dir}"
      chown_agent "${data_dir}"
    else
      run_as_agent mkdir -p "${data_dir}"
    fi
  elif is_root; then
    chown_agent "${data_dir}"
  fi
}

cmd_create_workspace() {
  require_root
  local ids=()
  while IFS= read -r id; do
    ids+=("${id}")
  done < <(expand_worker_ids "$@")

  local id dir
  for id in "${ids[@]}"; do
    dir="$(worker_dir "${id}")"
    mkdir -p "${dir}"
    chown_agent "${dir}"
    printf 'created %s (owner %s:%s)\n' "${dir}" "${AGENT_USER}" "${AGENT_USER}"
  done
}

cmd_list() {
  require_agent_or_root
  ensure_state_dir

  printf '%-3s %-18s %-6s %-8s %-12s %s\n' ID NAME PORT PID STATUS WORKSPACE
  local id name port pid status dir
  for id in "${WORKER_IDS[@]}"; do
    name="$(worker_name "${id}")"
    port="$(worker_port "${id}")"
    pid="-"
    if worker_pid "${id}" >/dev/null; then
      pid="$(worker_pid "${id}")"
    fi
    status="$(worker_status "${id}")"
    dir="$(worker_dir "${id}")"
    printf '%-3s %-18s %-6s %-8s %-12s %s\n' "${id}" "${name}" "${port}" "${pid}" "${status}" "${dir}"
  done
}

cmd_kill() {
  require_agent_or_root
  [[ $# -eq 1 ]] || die "usage: worker-commands.sh kill <worker-id>"
  validate_worker_id "$1"
  local id="$1"

  with_lock _cmd_kill "${id}"
}

_cmd_kill() {
  local id="$1"
  local name pid_file pid name_port

  name="$(worker_name "${id}")"
  pid_file="$(pid_file_for "${id}")"

  if pid="$(worker_pid "${id}" 2>/dev/null)"; then
    kill "${pid}" 2>/dev/null || true
    local _
    for _ in 1 2 3 4 5; do
      kill -0 "${pid}" 2>/dev/null || break
      sleep 0.5
    done
    if kill -0 "${pid}" 2>/dev/null; then
      kill -9 "${pid}" 2>/dev/null || true
    fi
    rm -f "${pid_file}"
    printf 'stopped %s (pid %s)\n' "${name}" "${pid}"
    return 0
  fi

  rm -f "${pid_file}"

  name_port="$(worker_port "${id}")"
  if port_listening "${name_port}"; then
    die "${name} has no pid file but port ${name_port} is in use; stop that process manually"
  fi

  printf '%s is not running\n' "${name}"
}

start_worker() {
  local id="$1"
  local name port dir out_log err_log pid_file data_dir
  local -a agent_args

  name="$(worker_name "${id}")"
  port="$(worker_port "${id}")"
  dir="$(worker_dir "${id}")"
  out_log="$(worker_out_log "${id}")"
  err_log="$(worker_err_log "${id}")"
  pid_file="$(pid_file_for "${id}")"

  if worker_pid "${id}" >/dev/null; then
    printf '%s is already running (pid %s); skipped\n' "${name}" "$(worker_pid "${id}")" >&2
    return 0
  fi

  rm -f "${pid_file}"

  if port_listening "${port}"; then
    printf 'port %s is already in use; %s was not started\n' "${port}" "${name}" >&2
    return 1
  fi

  ensure_workspace "${id}"
  ensure_data_dir "${id}"

  agent_args=(
    worker
    --computer-use
    --name "${name}"
    --worker-dir "${dir}"
    --management-addr "0.0.0.0:${port}"
    start
    --verbose
  )

  if data_dir="$(worker_data_dir "${id}")"; then
    agent_args+=( --data-dir "${data_dir}" )
  fi

  run_as_agent env \
    "out_log=${out_log}" \
    "err_log=${err_log}" \
    "pid_file=${pid_file}" \
    bash -c 'agent "$@" >>"$out_log" 2>>"$err_log" & echo $! >"$pid_file"' \
    _ "${agent_args[@]}"

  local pid
  pid="$(<"${pid_file}")"
  printf 'started %s on port %s (pid %s)\n' "${name}" "${port}" "${pid}" >&2
}

cmd_start() {
  require_agent_or_root
  local ids=()
  while IFS= read -r id; do
    ids+=("${id}")
  done < <(expand_worker_ids "$@")

  local status=0 id
  for id in "${ids[@]}"; do
    start_worker "${id}" || status=1
  done
  return "${status}"
}

main() {
  local cmd="${1:-start}"
  case "${cmd}" in
    start)
      shift || true
      with_lock cmd_start "$@"
      ;;
    list)
      cmd_list
      ;;
    kill)
      shift || true
      cmd_kill "$@"
      ;;
    create-workspace)
      shift || true
      with_lock cmd_create_workspace "$@"
      ;;
    -h | --help | help)
      usage
      ;;
    *)
      die "unknown command: ${cmd} (try --help)"
      ;;
  esac
}

main "$@"
