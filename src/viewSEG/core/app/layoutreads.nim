## Tracks outstanding layout files until the UI takes their replies,
## including failed loads and imports.

from ../diskio import DiskIo, read
from ../inbox import rpLoadLayout, rpImportLayout
from ../nif import MaxNifBytes

type LayoutReads* = object ## Layout requests awaiting a reply from the disk thread.
  outstanding: int

proc start*(reads: var LayoutReads; disk: DiskIo; path: string;
    purpose: range[rpLoadLayout..rpImportLayout]) =
  ## Queues a named layout load or import and counts the reply due.
  inc reads.outstanding
  disk.read(path, purpose, MaxNifBytes)

proc received*(reads: var LayoutReads) {.inline.} =
  ## Takes one reply out of the count, whether or not the layout can be used.
  dec reads.outstanding

func pending*(reads: LayoutReads): bool {.inline.} =
  ## Whether any layout file still awaits its reply.
  reads.outstanding > 0
