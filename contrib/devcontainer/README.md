# A minimal container for building and testing viewSEG

This folder holds a small, self-contained build environment: what the project's CI uses on
Linux, and nothing more. The container is for x86-64 only: the program needs AVX2. To develop
in it, put it where you need it; CI's `container` job builds it from here and runs the test
suite in it.

- `Dockerfile`: Ubuntu 24.04, the GUI build libraries, Xvfb and Mesa (for the headless GUI
  tests), SDL 3.4.18 built from source, and Nim 2.4.2 with atlas, nimble and nimpretty.
- `devcontainer.json`: opens the repository in that container (VS Code, Cursor, or any editor
  that reads devcontainer files) and fetches the dependencies.

## With an editor that supports dev containers

1. Copy this folder to `.devcontainer/` at the repository's root.
   This is a Unix command (on Windows: WSL). Remove an old `.devcontainer` first, then:
   `cp -r contrib/devcontainer .devcontainer`
2. Open the repository and choose "Reopen in Container". The first build takes a few minutes
   (SDL is compiled from source); the dependencies are fetched once it starts.

## With Docker alone

The commands are for a Unix shell (on Windows, use WSL).

    docker build -t viewseg-dev --build-arg USER_UID=$(id -u) --build-arg USER_GID=$(id -g) contrib/devcontainer
    docker run --rm -it -v "$PWD":/src -w /src viewseg-dev bash
    atlas rep atlas.lock        # the dependencies, at the commits atlas.lock names

The two `--build-arg` give the container's user your user and group id, so it can write to your
clone.

## Inside the container

    nim depsCheck               # the lock, nim.cfg and deps/ agree
    nim c src/viewSEG.nim       # build the program
    nim test                    # the whole suite (GUI tests run on Xvfb, headless)
    nim c -r tests/tester.nim tsmoke # one test file (`nim test` takes no names)

The first build of a program that uses coordinates also compiles PROJ, SQLite, libtiff and zlib
for the coordinate library (about 8 minutes, about 15 MB of downloads); later builds reuse it.

Not included: the Windows cross-build (`nim winRelease` needs zig) and anything beyond building
and testing. So the test `twinchrome` (it builds the Windows program) says "skipped (no zig)",
as it does in CI's test job. Checks that need files a clone does not hold are skipped too.
