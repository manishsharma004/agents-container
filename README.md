# cursor-agents-container

Self-contained Ubuntu desktop container for running agents. The image is based on `ubuntu:24.04` with `ubuntu-desktop-minimal` and GNOME Flashback over TigerVNC/noVNC. A Cursor account is optional: the desktop starts without Cursor credentials, and any agent can use `DISPLAY=:1` plus the default workspaces.

## Requirements

- Docker Engine and Docker Compose
- Optional: a GitHub personal access token in `token.txt`
- Optional: a Cursor account or `CURSOR_API_KEY` if you want to run a Cursor worker
- Optional: `DEEPSEEK_API_KEY`, `ANTHROPIC_API_KEY`, and/or `OPENAI_API_KEY` if you want OpenCode to use those providers

## Quick start

1. Copy the example environment file and edit it if needed:

```bash
cp .env.example .env
```

2. Create `token.txt`. Compose mounts this file into the container. Use a GitHub personal access token on a single line, or create an empty file if you do not need GitHub auth:

```bash
cp token.txt.example token.txt
```

3. Build and start:

```bash
docker compose build
docker compose up -d
docker compose logs -f agent-desktop
```

4. Open the desktop:

```text
http://localhost:6080/vnc.html
```

5. Open a shell in the container:

```bash
docker compose exec -u agent agent-desktop zsh
```

## What the container provides

- GNOME Flashback desktop on `DISPLAY=:1`
- User `agent` with `zsh` as the login shell
- Default workspaces: `/workspace` and `/workspace-1` through `/workspace-20`
- `~/bin/worker-commands.sh` on `PATH` for starting Cursor workers 1-6
- Optional Cursor CLI
- OpenCode CLI, auto-configured from DeepSeek, Anthropic, and OpenAI API keys
- Software OpenGL by default so VNC works without a GPU

## Ports

Compose publishes these host ports from `.env`:

| Variable | Default in `.env.example` | Purpose |
| --- | --- | --- |
| `NOVNC_HOST_PORT` | `6080` | noVNC web UI |
| `WORKER_METRICS_PORT` | `8080` | Worker health and metrics |
| `WORKER_CONTROL_PORT` | `7180` | Worker control port |
| `WORKER_PORT_START` / `WORKER_PORT_END` | `6500` / `6510` | Worker port range |

`worker-proxy.sh` is an optional host script that can publish the same control port and worker range through a separate `socat` container. The Compose service already exposes those ports directly.

## Optional Cursor worker

If `CURSOR_API_KEY` is set, the entrypoint starts a pool worker automatically. Otherwise log in from a desktop terminal and start a My Machines worker:

```bash
agent login
agent worker --computer-use --name desktop-agent --worker-dir /workspace \
  --management-addr 0.0.0.0:8080 start --verbose
```

Do not set `CURSOR_WORKER_POOL_NAME` for My Machines workers. If you see `--pool-name requires --pool`, run:

```bash
env -u CURSOR_WORKER_POOL_NAME agent worker --computer-use --name desktop-agent \
  --worker-dir /workspace --management-addr 0.0.0.0:8080 start --verbose
```

Worker health and metrics: `http://localhost:8080/healthz`, `/readyz`, `/metrics`.

Inside the container:

```bash
worker-commands.sh start
worker-commands.sh list
worker-commands.sh kill 2
```

## OpenCode and LLM providers

The image installs OpenCode by default. At container start, the entrypoint writes `~/.config/opencode/opencode.json` from whichever of these keys are set in `.env`:

| Variable | Provider |
| --- | --- |
| `DEEPSEEK_API_KEY` | DeepSeek |
| `ANTHROPIC_API_KEY` | Anthropic Claude |
| `OPENAI_API_KEY` | OpenAI |

If more than one key is set, all of those providers are available. The default model is Claude Sonnet when an Anthropic key is present, otherwise OpenAI, otherwise DeepSeek. Override that with `OPENCODE_MODEL`.

```bash
# in .env
DEEPSEEK_API_KEY=your-deepseek-key
ANTHROPIC_API_KEY=your-anthropic-key
OPENAI_API_KEY=your-openai-key
```

Then recreate the container and start OpenCode from a desktop terminal or:

```bash
docker compose exec -u agent agent-desktop zsh
opencode
```

Build without OpenCode:

```bash
INSTALL_OPENCODE=0 docker compose build
```

## GitHub authentication

`token.txt` is mounted read-only at `/run/secrets/github-token`. At startup the entrypoint configures Git credentials when the file contains a token. Keep `token.txt` out of git.

## Host GPU

The desktop defaults to software rendering. Keep `docker-compose.yml` as the base file and add one or more GPU override files. `docker compose up` alone does not load the GPU files.

Detect the host GPU and the matching Compose files:

```bash
./docker/detect-gpu.sh
```

That prints `GPU_VENDOR` and `COMPOSE_FILE`. You can also choose the files yourself:

| Host GPU | Compose files |
| --- | --- |
| Intel | `docker-compose.yml` + `docker-compose.gpu-dri.yml` |
| AMD | `docker-compose.yml` + `docker-compose.gpu-dri.yml` + `docker-compose.gpu-amd.yml` |
| NVIDIA | `docker-compose.yml` + `docker-compose.gpu-nvidia.yml` |
| NVIDIA + Intel/AMD iGPU | `docker-compose.yml` + `docker-compose.gpu-dri.yml` + `docker-compose.gpu-nvidia.yml` |

Intel:

```bash
docker compose -f docker-compose.yml -f docker-compose.gpu-dri.yml up -d --build
```

AMD (`/dev/dri` for graphics, `/dev/kfd` for compute):

```bash
docker compose -f docker-compose.yml -f docker-compose.gpu-dri.yml -f docker-compose.gpu-amd.yml up -d --build
```

NVIDIA. Install the NVIDIA driver and [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html) first:

```bash
docker compose -f docker-compose.yml -f docker-compose.gpu-nvidia.yml up -d --build
```

To make the same files the default for later `docker compose` commands, put the detect output in `.env`:

```bash
./docker/detect-gpu.sh --export >> .env
```

Or set it yourself, for example:

```bash
GPU_VENDOR=amd
COMPOSE_FILE=docker-compose.yml:docker-compose.gpu-dri.yml:docker-compose.gpu-amd.yml
```

## Project layout

- `docker-compose.yml` — desktop service and published ports
- `docker-compose.gpu-dri.yml` — Intel/AMD `/dev/dri` override
- `docker-compose.gpu-amd.yml` — AMD `/dev/kfd` override
- `docker-compose.gpu-nvidia.yml` — NVIDIA GPU override
- `docker/detect-gpu.sh` — print `GPU_VENDOR` and `COMPOSE_FILE` for the host
- `docker/Dockerfile` — Ubuntu desktop, VNC, zsh, optional Cursor CLI, and OpenCode
- `docker/entrypoint.sh` — starts VNC, optional GitHub auth, OpenCode provider setup, optional Cursor worker
- `docker/configure-opencode.sh` — writes OpenCode config from DeepSeek, Anthropic, and OpenAI keys
- `docker/xstartup` — GNOME Flashback session
- `worker-commands.sh` — start, list, and stop workers inside the container
- `worker-proxy.sh` — optional host-side port proxy
- `.env.example` — display, port, and resource defaults
- `token.txt.example` — GitHub token placeholder

## Troubleshooting

- **Blank desktop:** wait up to two minutes on first boot; increase `SHM_SIZE` if apps fail to launch.
- **noVNC will not load:** confirm `NOVNC_HOST_PORT` is free and inspect `docker compose logs agent-desktop`.
- **Compose fails on `token.txt`:** create the file before `docker compose up`.
- **GitHub clone/push fails:** put a token with `repo` scope in `token.txt`.
- **Cursor worker not starting:** set `CURSOR_API_KEY`, or run `agent login` and start the worker manually.
- **OpenCode has no models:** set `DEEPSEEK_API_KEY`, `ANTHROPIC_API_KEY`, or `OPENAI_API_KEY` in `.env`, then recreate the container.
- Rebuild after Dockerfile or entrypoint changes: `docker compose up --build -d --force-recreate`.
