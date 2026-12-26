FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
ENV DISPLAY=:1
ENV HOME=/home/agent
ENV LANG=en_US.UTF-8
ENV LC_ALL=en_US.UTF-8
ENV LANGUAGE=en_US:en
ENV XDG_SESSION_TYPE=x11
ENV XDG_CURRENT_DESKTOP=GNOME-Flashback:GNOME
ENV GNOME_SHELL_SESSION_MODE=classic
ENV GDK_BACKEND=x11
ENV LIBGL_ALWAYS_SOFTWARE=1
ENV GALLIUM_DRIVER=llvmpipe
ENV PATH="/home/agent/bin:/home/agent/.opencode/bin:/home/agent/.cursor/bin:/home/agent/.local/bin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
ARG INSTALL_OPENCODE=1

# Layer 1: Ubuntu desktop (large, changes rarely)
RUN apt-get update \
    && apt-get install -y ubuntu-desktop-minimal gnome-session-flashback \
    && rm -rf /var/lib/apt/lists/*

# Layer 2: VNC, D-Bus, and dev tools (medium, changes rarely)
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        curl \
        dbus \
        dbus-x11 \
        git \
        jq \
        libegl1 \
        libgl1-mesa-dri \
        locales \
        novnc \
        openssh-client \
        tar \
        tigervnc-common \
        tigervnc-standalone-server \
        tigervnc-tools \
        unzip \
        websockify \
        x11-utils \
        zsh \
    && rm -rf /var/lib/apt/lists/*

# Layer 3: Locale and agent user (small, changes rarely)
RUN sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen \
    && locale-gen en_US.UTF-8 \
    && adduser --disabled-password --gecos "" agent \
    && usermod -aG video,render,audio agent \
    && chsh -s /usr/bin/zsh agent \
    && mkdir -p /workspace /home/agent/.vnc /run/dbus /run/user \
    && for i in $(seq 1 20); do mkdir -p "/workspace-${i}"; chown agent:agent "/workspace-${i}"; done \
    && chown -R agent:agent /workspace /home/agent

# Layer 4: Cursor CLI and OpenCode (changes when install scripts change)
USER agent
RUN curl -fsSL https://cursor.com/install | bash
RUN if [ "${INSTALL_OPENCODE}" = "1" ]; then \
        curl -fsSL https://opencode.ai/v2/install | bash -s -- --no-modify-path; \
    fi

# Layer 5: Container scripts and desktop session config (changes most often)
USER root
COPY docker/Xresources /home/agent/.Xresources
COPY docker/locale.sh /etc/profile.d/agent-locale.sh
COPY docker/xstartup /home/agent/.vnc/xstartup
COPY docker/entrypoint.sh /usr/local/bin/cursor-agent-entrypoint
COPY docker/configure-opencode.sh /usr/local/bin/configure-opencode
COPY worker-commands.sh /home/agent/bin/worker-commands.sh
COPY docker/zshrc /home/agent/.zshrc

RUN chmod +x /home/agent/.vnc/xstartup /usr/local/bin/cursor-agent-entrypoint /usr/local/bin/configure-opencode /etc/profile.d/agent-locale.sh /home/agent/bin/worker-commands.sh \
    && chown agent:agent /home/agent/.Xresources /home/agent/.vnc/xstartup /home/agent/bin/worker-commands.sh /home/agent/.zshrc

WORKDIR /workspace

EXPOSE 6080

HEALTHCHECK --interval=30s --timeout=5s --start-period=120s --retries=5 \
    CMD curl -fsS http://127.0.0.1:6080/vnc.html >/dev/null || exit 1

ENTRYPOINT ["/usr/local/bin/cursor-agent-entrypoint"]
