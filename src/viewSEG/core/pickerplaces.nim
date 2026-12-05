## Where each file or folder picker was last used, so that it opens there the next
## time. The table keeps a folder per picker name. The toolkit's side
## (`ui/imgui/shell`) names each dialog with a stable string and asks for its start.

import std/[monotimes, os, times]
import filesystem

when defined(windows):
  from std/winlean import closeHandle

const MaxPickerPlaces* = 64 ## the table keeps at most this many pickers

type
  PickerPlace* = object
    name*: string   ## the picker's stable name (never an enum's ordinal)
    folder*: string ## the folder it was last used in

func folderOf*(places: openArray[PickerPlace]; name: string): string =
  ## The folder stored for the picker `name`; "" for none.
  for p in places:
    if p.name == name: return p.folder

proc remember*(places: var seq[PickerPlace]; name, folder: string) =
  ## Stores `folder` as where the picker `name` was last used. An empty name or
  ## folder remembers nothing.
  if name.len > 0 and folder.len > 0:
    var found = false
    for p in places.mitems:
      if p.name == name:
        p.folder = folder
        found = true
    if not found and places.len < MaxPickerPlaces:
      places.add PickerPlace(name: name, folder: folder)

proc nearestFolder*(folder: string): string =
  ## `folder` when it exists, else its nearest parent that does; "" when none does.
  result = folder
  while result.len > 0 and not fs.dirExists(result):
    let up = result.parentDir
    result = if up == result: "" else: up

type
  StartRequest = object
    remembered, location: string
    explicit, save: bool
    reply: ptr Channel[string]

  StartProbe = ref object
    reply: Channel[string]
    worker: Thread[StartRequest]

var startProbes: seq[StartProbe] # main thread only, including when no window is open

proc resolveStart(request: StartRequest): string =
  let location = request.location
  if request.explicit and location.len > 0 and
      (fs.dirExists(location) or fs.dirExists(location.parentDir)):
    return location
  let folder = nearestFolder(request.remembered)
  if folder.len == 0: return location
  let leaf = if request.save and not fs.dirExists(location): location.extractFilename else: ""
  result = if leaf.len > 0: folder / leaf else: folder & DirSep

proc checkStart(request: StartRequest) {.thread.} =
  request.reply[].send(resolveStart(request))

proc retireProbe(probe: StartProbe) =
  # Called after receiving the sole reply, so the worker has finished all drive access.
  joinThread(probe.worker)
  when defined(windows):
    # Nim 2.4.2's joinThread waits without closing the Windows handle.
    discard closeHandle(probe.worker.handle)
  probe.reply.close()

proc startAt*(places: openArray[PickerPlace]; name, location: string;
    explicit, save: bool): string =
  ## On the main thread, finds where the picker starts. An explicit location with
  ## an existing folder wins, then the nearest existing folder to the remembered one,
  ## then the proposed location. A save picker keeps the proposed file name.
  ## Each call starts its own drive check on a worker. After one second,
  ## returns the explicit location or "" and discards any late reply.
  result = if explicit: location else: ""
  let deadline = getMonoTime() + initDuration(seconds = 1)
  for i in countdown(startProbes.high, 0):
    let old = startProbes[i]
    if old.reply.tryRecv().dataAvailable:
      old.retireProbe()
      GC_unref(old)
      startProbes.del(i)

  let probe = StartProbe()
  probe.reply.open(1)
  let request = StartRequest(remembered: places.folderOf(name), location: location,
    explicit: explicit, save: save, reply: addr probe.reply)
  try:
    createThread(probe.worker, checkStart, request)
  except ResourceExhaustedError:
    probe.reply.close()
    return
  startProbes.add probe
  while getMonoTime() < deadline:
    let answer = probe.reply.tryRecv()
    if answer.dataAvailable:
      probe.retireProbe()
      startProbes.setLen(startProbes.len - 1)
      return answer.msg
    sleep 1
  # A drive may still hold this worker at quit. Keep its channel and thread alive
  # even if the program has started tearing down its globals.
  GC_ref(probe)
