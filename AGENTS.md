# cursor-agents-container

Self-contained Ubuntu desktop container for running agents with a VNC desktop. The image is based on **`ubuntu:24.04`** with **`ubuntu-desktop-minimal`** and **GNOME Flashback** (classic Ubuntu-style panels and menus over X11/VNC). A Cursor account is optional: the desktop starts without Cursor credentials, and any agent can use `DISPLAY=:1` and `/workspace`.

## Project layout

- `docker-compose.yml` — desktop service definition
- `docker-compose.gpu-dri.yml` — Intel/AMD `/dev/dri` override
- `docker-compose.gpu-amd.yml` — AMD `/dev/kfd` override
- `docker-compose.gpu-nvidia.yml` — NVIDIA GPU override
- `docker/detect-gpu.sh` — detect the host GPU and matching Compose files
- `docker/Dockerfile` — Ubuntu 24.04 + Ubuntu desktop + TigerVNC + noVNC, with optional Cursor CLI and OpenCode
- `docker/entrypoint.sh` — starts VNC, optionally configures GitHub auth, auto-configures OpenCode from LLM provider keys, and starts a Cursor worker only when `CURSOR_API_KEY` is set
- `docker/configure-opencode.sh` — writes OpenCode config for DeepSeek, Anthropic, and OpenAI
- `docker/xstartup` — launches GNOME Flashback inside VNC
- `token.txt` — optional GitHub personal access token (read-only mount, not committed)
- `.env.example` — display, port, and optional credential settings

## Local development

1. Copy `.env.example` to `.env` if you want to override defaults. No Cursor account or API key is required.
2. Optional: create `token.txt` with a GitHub personal access token on a single line (see `token.txt.example`), then set `GITHUB_TOKEN_HOST_FILE=./token.txt` in `.env`.
3. Build and start:

```bash
docker compose build
docker compose up -d
docker compose logs -f agent-desktop
```

4. Open the desktop in a browser:

```text
http://localhost:6080/vnc.html
```

5. Use the container as a normal agent desktop. From the host:

```bash
docker compose exec -u agent agent-desktop bash
```

Inside the container, GUI tools use `DISPLAY=:1`. The default workspaces are `/workspace` and `/workspace-1` through `/workspace-20`.

6. Published ports: noVNC `6080`, plus `8080`, `7180`, and `6500-6510` for agent or worker services.

## Optional Cursor worker

Cursor support is available when the CLI is installed (`INSTALL_CURSOR_CLI=1`, the default). Skip this section to run a different agent.

If `CURSOR_API_KEY` is set, the entrypoint auto-starts a pool worker. Otherwise log in from the desktop and start a My Machines worker manually:

```bash
agent login
agent worker --computer-use --name desktop-agent --worker-dir /workspace \
  --management-addr 0.0.0.0:8080 start --verbose
```

Do not set `CURSOR_WORKER_POOL_NAME` in the container environment for My Machines workers. If you see `--pool-name requires --pool`, unset it first:

```bash
env -u CURSOR_WORKER_POOL_NAME agent worker --computer-use --name desktop-agent \
  --worker-dir /workspace --management-addr 0.0.0.0:8080 start --verbose
```

Worker health and metrics: `http://localhost:8080/healthz`, `/readyz`, `/metrics`.

To build the image without the Cursor CLI:

```bash
INSTALL_CURSOR_CLI=0 docker compose build
```

## OpenCode and LLM providers

OpenCode is installed by default (`INSTALL_OPENCODE=1`). Set any of `DEEPSEEK_API_KEY`, `ANTHROPIC_API_KEY`, or `OPENAI_API_KEY` in `.env`. At startup the entrypoint writes OpenCode config for the providers that have keys, and picks a default model unless `OPENCODE_MODEL` is set.

```bash
INSTALL_OPENCODE=0 docker compose build
```

## GitHub authentication

GitHub credentials are optional. Set `GITHUB_TOKEN` in `.env`, or mount `token.txt` by setting `GITHUB_TOKEN_HOST_FILE=./token.txt`. At startup the entrypoint configures `git` credentials and exports `GITHUB_TOKEN` / `GH_TOKEN` when a token is present. Keep `token.txt` out of git; it is listed in `.gitignore`.

## Host GPU

The desktop defaults to software rendering (`LIBGL_ALWAYS_SOFTWARE=1`, `GALLIUM_DRIVER=llvmpipe`) so VNC works without a GPU. Pass the host GPU through with the override Compose files. Do not edit `docker-compose.yml` for GPU devices.

1. Detect the host GPU:

```bash
./docker/detect-gpu.sh
```

2. Start with the matching files:

Intel:

```bash
docker compose -f docker-compose.yml -f docker-compose.gpu-dri.yml up -d --build
```

AMD:

```bash
docker compose -f docker-compose.yml -f docker-compose.gpu-dri.yml -f docker-compose.gpu-amd.yml up -d --build
```

NVIDIA, after installing the NVIDIA driver and NVIDIA Container Toolkit:

```bash
docker compose -f docker-compose.yml -f docker-compose.gpu-nvidia.yml up -d --build
```

NVIDIA plus an Intel or AMD iGPU:

```bash
docker compose -f docker-compose.yml -f docker-compose.gpu-dri.yml -f docker-compose.gpu-nvidia.yml up -d --build
```

3. Optional: persist the detect result in `.env` so later `docker compose` commands use the same files:

```bash
./docker/detect-gpu.sh --export >> .env
```

- `docker-compose.gpu-dri.yml` mounts `/dev/dri`
- `docker-compose.gpu-amd.yml` mounts `/dev/kfd`
- `docker-compose.gpu-nvidia.yml` sets `gpus: all`

## Cursor Cloud specific instructions

These notes apply only when using this desktop as a Cursor worker.

- Self-hosted pool workers must be enabled in [Cloud Agents → Self-Hosted](https://cursor.com/dashboard/cloud-agents).
- For personal login, use a My Machines worker without `--pool`. Pool workers (`--pool`) require a service account API key.
- GUI tools use the in-container VNC desktop via `DISPLAY=:1`.
- Workspace lives at `/workspace` inside the container.
- Default container RAM limit is `8gb`; default `SHM_SIZE` is `2gb`.
- Rebuild after Dockerfile or entrypoint changes: `docker compose up --build -d --force-recreate`.

## Troubleshooting

- **Desktop starts without Cursor:** this is expected. Use the noVNC session or `docker compose exec` to run any agent.
- **Cursor worker not starting:** set `CURSOR_API_KEY`, or run `agent login` in a desktop terminal and start the worker manually. If you see `--pool-name requires --pool`, recreate the container after removing `CURSOR_WORKER_POOL_NAME` from compose, or prefix the command with `env -u CURSOR_WORKER_POOL_NAME`.
- **GitHub clone/push fails:** set `GITHUB_TOKEN` or mount a non-empty `token.txt` with `repo` scope.
- **OpenCode has no models:** set `DEEPSEEK_API_KEY`, `ANTHROPIC_API_KEY`, or `OPENAI_API_KEY` in `.env` and recreate the container.
- **Blank desktop:** wait up to two minutes on first boot; increase `SHM_SIZE` if apps fail to launch.
- **noVNC will not load:** confirm port `6080` is free and inspect container logs.
- **Agent ports unreachable:** confirm host ports `8080`, `7180`, and `6500-6510` are free and published by `agent-desktop`.
- **GPU not visible in the container:** confirm `/dev/dri` is mounted (Intel/AMD) or `nvidia-smi` works on the host (NVIDIA), then check that `LIBGL_ALWAYS_SOFTWARE` is `0` and `GALLIUM_DRIVER` is unset.
