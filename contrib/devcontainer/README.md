# A minimal container for building and testing viewSEG

This folder holds a small, self-contained build environment: what the project's CI installs,
and nothing more. It is not used by the repository itself; put it where you need it.

- `Dockerfile`: Ubuntu 24.04, the GUI build libraries, Xvfb and Mesa (for the headless GUI
  tests), SDL 3.4.18 built from source, and Nim 2.4.2 with atlas, nimble and nimpretty.
- `devcontainer.json`: opens the repository in that container (VS Code, Cursor, or any editor
  that reads devcontainer files) and fetches the dependencies.

## With an editor that supports dev containers

1. Copy this folder to `.devcontainer/` at the repository's root:
   `cp -r contrib/devcontainer .devcontainer`
2. Open the repository and choose "Reopen in Container". The first build takes a few minutes
   (SDL is compiled from source); the dependencies are fetched once it starts.

## With Docker alone

    docker build -t viewseg-dev contrib/devcontainer
    docker run --rm -it -v "$PWD":/src -w /src viewseg-dev bash
    atlas rep atlas.lock        # the dependencies, at the commits atlas.lock names

## Inside the container

    nim depsCheck               # the lock, nim.cfg and deps/ agree
    nim c src/viewSEG.nim       # build the program
    nim test                    # the whole suite (GUI tests run on Xvfb, headless)
    nim test tsmoke             # one test file

The first build of a program that uses coordinates also compiles PROJ, SQLite, libtiff and zlib
for the coordinate library (about 8 minutes, about 15 MB of downloads); later builds reuse it.

Not included: the Windows cross-build (`nim winRelease` needs zig) and anything beyond building
and testing. So one test, `twinchrome` (it builds the Windows program), says "skipped (no zig)",
as it does in CI's test job; every other test runs.
