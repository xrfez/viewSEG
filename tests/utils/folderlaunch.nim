## Records requests to the file manager in GUI tests with statically linked SDL.

const canCaptureFolderLaunches* = defined(sdlStaticLinked)
  ## Whether the selected SDL linkage supports wrapping file-manager requests.

when canCaptureFolderLaunches:
  {.passL: "-Wl,--wrap=SDL_OpenURL".}

  var
    captureFolderLaunches*: bool ## Intercepts requests while enabled.
    folderLaunches*: seq[string] ## The intercepted URLs, in order.

  proc realOpenUrl(url: cstring): bool {.importc: "__real_SDL_OpenURL", cdecl.}

  proc openUrl(url: cstring): bool {.exportc: "__wrap_SDL_OpenURL", cdecl.} =
    if captureFolderLaunches:
      folderLaunches.add $url
      result = true
    else:
      result = realOpenUrl(url)
