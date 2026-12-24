# A minimal build-and-test environment for viewSEG: what CI's Linux jobs use, nothing more.
# Ubuntu 24.04, the GUI build libraries and Xvfb, SDL 3.4.18 built from source (Ubuntu ships
# no SDL 3.4), and Nim 2.4.2 with its bundled atlas. See README.md in this folder.
FROM ubuntu:24.04

ARG NIM_VERSION=2.4.2
ARG SDL_TAG=release-3.4.18
ARG USERNAME=dev
ARG USER_UID=1000
ARG USER_GID=1000
ENV DEBIAN_FRONTEND=noninteractive

# The same system packages as .github/workflows/ci.yml, plus the compilers and tools a bare
# image lacks, and two that CI's runner has already: python3 (a store test locks its database
# from a second process) and AppIndicator (the tray test's menu steps). binutils comes with
# build-essential; it is named because ci.yml installs it.
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends \
      build-essential binutils ca-certificates curl git xz-utils python3 libayatana-appindicator3-1 \
      xvfb xauth libgl1-mesa-dri dbus-daemon cmake ninja-build pkg-config \
      libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxfixes-dev libxi-dev \
      libxinerama-dev libxss-dev libxtst-dev libxkbcommon-dev libwayland-dev \
      libdecor-0-dev libegl-dev libgl-dev libgles-dev libdbus-1-dev libudev-dev \
 && rm -rf /var/lib/apt/lists/*

# SDL3, static and shared, into /opt/sdl3 (config.nims finds it through pkg-config).
RUN git clone -q --depth 1 --branch "${SDL_TAG}" https://github.com/libsdl-org/SDL.git /tmp/SDL \
 && cmake -S /tmp/SDL -B /tmp/SDL/build -G Ninja -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX=/opt/sdl3 -DCMAKE_INSTALL_LIBDIR=lib \
      -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DSDL_SHARED=ON -DSDL_STATIC=ON \
      -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
 && cmake --build /tmp/SDL/build && cmake --install /tmp/SDL/build && rm -rf /tmp/SDL
ENV PKG_CONFIG_PATH=/opt/sdl3/lib/pkgconfig

# Nim from nim-lang.org's release archive (x86-64 or arm64), with atlas, nimble and nimpretty.
RUN arch=$(dpkg --print-architecture) \
 && case "$arch" in amd64) a=linux_x64 ;; arm64) a=linux_arm64 ;; *) echo "no Nim archive for $arch" >&2; exit 1 ;; esac \
 && curl -fsSL -o /tmp/nim.tar.xz "https://nim-lang.org/download/nim-${NIM_VERSION}-${a}.tar.xz" \
 && mkdir -p /opt/nim && tar -xJf /tmp/nim.tar.xz -C /opt/nim --strip-components=1 && rm /tmp/nim.tar.xz
ENV PATH=/opt/nim/bin:$PATH

# A user of its own (Ubuntu 24.04's image has `ubuntu` at 1000: replaced). `-o` accepts ids
# that the image already has (macOS's group 20).
RUN (userdel -r ubuntu 2>/dev/null || true) \
 && groupadd -o --gid "${USER_GID}" "${USERNAME}" \
 && useradd -o --uid "${USER_UID}" --gid "${USER_GID}" -m -s /bin/bash "${USERNAME}"

# A repository on a Windows drive appears root-owned in the container. Allow Git to use it
# and the dependencies fetched into it.
RUN git config --system --add safe.directory '*'
USER ${USERNAME}

RUN nim --version && atlas --version && nimpretty --version && pkg-config --modversion sdl3
