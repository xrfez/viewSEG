# Package

version       = "0.6.2"
author        = "Joshua Fenner"
description   = "High-performance SEG-Y / SEG-D viewer built on parseSEG and processSEG"
license       = "MIT"
srcDir        = "src"
bin           = @["viewSEG"]


# Dependencies

requires "nim >= 2.4.2"
requires "https://github.com/xrfez/parseSEG >= 0.25.0"
requires "https://github.com/xrfez/processSEG >= 0.20.0"
requires "https://github.com/xrfez/nimJPEGio >= 0.1.1"
requires "https://github.com/xrfez/nimDeflate >= 0.3.0"
requires "https://github.com/xrfez/nimPDFio >= 0.1.0"
requires "https://github.com/xrfez/parseSSDAT >= 0.1.1"
requires "https://github.com/xrfez/parseSSVIB >= 0.1.0"
requires "https://github.com/dinau/imguin >= 1.92.9.0"
requires "https://github.com/dinau/sdl3_nim >= 3.4.18.0"
requires "https://github.com/xrfez/nimProjStatic >= 0.1.0"
