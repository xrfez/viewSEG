## The names of a project's records database as it travels (`core/records/travelnames`): the
## project key, the canonical folder text it comes from, and the file names of a working
## copy. Pure text, no files.
##
## - fixedValues: the FNV-1a hash and the key have fixed values, so a key never changes
##   silently (a change would strand every working database made before it);
## - windowsFolders: a drive letter, case, `/` or `\`, `\\?\`, UNC names and `..` on Windows;
## - linuxFolders: trailing separators, `.` and `..`, doubled separators, case kept, a
##   backslash an ordinary character;
## - linkSameKey: a folder reached by a link, already resolved by the caller, is one key;
## - distinctKeys: 100000 random folders and ids never share a key;
## - hostileIds: any id text gives a key and names that are safe on Linux and Windows;
## - names: the file names and the working folder;
## - civilTimes: the aside name made from seconds agrees with the one made from a `DateTime`.
##
## Seen to fail: with the offset basis of the hash changed by one, `fixedValues` fails; with
## the lower-casing taken out of `canonicalFolder`, `windowsFolders` fails; with the hostile
## id used as it is, `hostileIds` names the id; with the month taken from the day count off
## by one in the March rule, `civilTimes` names the second.

import std/[algorithm, os, random, strutils, times]
import viewSEG/core/records/travelnames

const
  Id = "0123456789abcdef0123456789abcdef"
  Reserved = ["con", "prn", "aux", "nul", "com1", "lpt1"]

proc safeName(s: string): bool =
  ## A file name both Linux and Windows accept: not empty, short, lower-case letters, digits,
  ## `-` and `.` only, no device name, no trailing dot.
  if s.len == 0 or s.len > 64 or s.endsWith('.'):
    return false
  for c in s:
    if c notin {'a' .. 'z', '0' .. '9', '-', '.'}:
      return false
  s.split('.')[0] notin Reserved

proc randomText(r: var Rand): string =
  const Alphabet = "ab/\\:.. CD*?\"<>|\0\n\xc3\xa9-_~"
  for _ in 0 ..< r.rand(1 .. 24):
    result.add Alphabet[r.rand(Alphabet.high)]

proc main*() =
  block fixedValues:
    doAssert fnv1a64("") == 0xcbf29ce484222325'u64
    doAssert fnv1a64("a") == 0xaf63dc4c8601ec8c'u64
    doAssert fnv1a64("foobar") == 0x85944171f73967e8'u64
    doAssert hex16(0xaf63dc4c8601ec8c'u64) == "af63dc4c8601ec8c"
    doAssert hex16(1) == "0000000000000001"
    doAssert projectKey(Id, "/home/u/proj") == Id & "-" & hex16(fnv1a64("/home/u/proj"))
    doAssert projectKey(Id, "") == Id & "-cbf29ce484222325"
    doAssert projectKey(Id, "/home/u/proj") == "0123456789abcdef0123456789abcdef-" &
      hex16(fnv1a64("/home/u/proj"))
    doAssert isProjectId(Id)
    doAssert not isProjectId("")
    doAssert not isProjectId(Id.toUpperAscii)
    doAssert not isProjectId(Id & "0")

  block windowsFolders:
    template win(p: string): string =
      canonicalFolder(p, windows = true)

    doAssert win("C:\\Data\\Proj") == "c:\\data\\proj"
    doAssert win("c:/data/proj/") == "c:\\data\\proj"
    doAssert win("C:\\Data\\Proj\\\\") == "c:\\data\\proj"
    doAssert win("C:\\") == "c:\\"
    doAssert win("c:") == "c:"
    doAssert win("C:\\a\\.\\b\\..\\c") == "c:\\a\\c"
    doAssert win("C:\\..\\..\\a") == "c:\\a"
    doAssert win("\\\\?\\C:\\Data") == "c:\\data"
    doAssert win("\\\\?\\UNC\\Srv\\Share\\Dir") == "\\\\srv\\share\\dir"
    doAssert win("\\\\Srv\\Share\\..\\..\\x") == "\\\\srv\\share\\x"
    doAssert win("//srv/share/") == "\\\\srv\\share"
    doAssert win("C:\\Data") == win("c:/DATA/")
    doAssert projectKey(Id, win("C:\\Data")) == projectKey(Id, win("c:/data/"))

  block windowsSpellingsOfOneFolder:
    # every spelling Windows lets one folder be reached by (short names and mapped drives
    # need the disk or the network, and are not here) gives one text, so one key
    const Spellings = ["C:\\Users\\Run\\Proj", "c:\\users\\run\\proj\\", "C:/Users/Run/Proj",
      "c:/USERS//run/./proj/", "\\\\?\\C:\\Users\\Run\\Proj", "\\\\?\\c:/Users/Run/Proj/",
      "C:\\Users\\Other\\..\\Run\\Proj"]
    for p in Spellings:
      doAssert canonicalFolder(p, windows = true) == "c:\\users\\run\\proj", p
    doAssert canonicalFolder("\\\\?\\UNC\\Srv\\Share\\P", windows = true) ==
      canonicalFolder("//SRV/share/p/", windows = true)

  block linuxFolders:
    template lin(p: string): string =
      canonicalFolder(p, windows = false)

    doAssert lin("/home/u/proj") == "/home/u/proj"
    doAssert lin("/home/u/proj/") == "/home/u/proj"
    doAssert lin("/home//u/./proj///") == "/home/u/proj"
    doAssert lin("/home/u/../v/proj") == "/home/v/proj"
    doAssert lin("/..") == "/"
    doAssert lin("/") == "/"
    doAssert lin("//a") == "/a"
    doAssert lin("/home/U") != lin("/home/u")
    doAssert lin("/a\\b") == "/a\\b"
    doAssert lin("a/../../b/.") == "../b"
    doAssert lin("/a/b/../..") == "/"

  block linkSameKey:
    # The caller resolves a link first; two spellings of the resolved folder are one key.
    let resolved = "/data/real/proj"
    doAssert projectKey(Id, canonicalFolder(resolved, false)) ==
      projectKey(Id, canonicalFolder("/data//real/./proj/", false))
    doAssert projectKey(Id, canonicalFolder("/data/real/proj", false)) !=
      projectKey(Id, canonicalFolder("/data/link/proj", false))

  block distinctKeys:
    var r = initRand(20261129)
    var seen: seq[string] = @[]
    for i in 0 ..< 100_000:
      let id = if i mod 2 == 0: toHex(r.next, 16).toLowerAscii & toHex(r.next, 16).toLowerAscii
        else: randomText(r)
      seen.add projectKey(id, canonicalFolder(randomText(r) & $i, false))
    seen.sort()
    for i in 1 ..< seen.len:
      doAssert seen[i] != seen[i - 1], "two keys alike: " & seen[i]
    # the same folder with two ids, and two folders with the same id
    doAssert projectKey(Id, "/a") != projectKey("f" & Id.substr(1), "/a")
    doAssert projectKey(Id, "/a") != projectKey(Id, "/b")
    doAssert projectKey("", "/a") != projectKey("x", "/a")

  block hostileIds:
    let hostile = ["", "../../etc", "a/b", "a\\b", "CON", "nul", "aux.txt", "c:", "con:", "..",
      ".", "x".repeat(10_000), "\0", "line\nbreak", "*?\"<>|", " ", "é", Id.toUpperAscii,
      Id & "0", Id.substr(1)]
    for id in hostile:
      let key = projectKey(id, canonicalFolder("C:\\CON\\..\\Aux ", true))
      doAssert safeName(key), "unsafe key for id " & id.escape
      doAssert key.len <= 49
      doAssert key.rfind('-') == key.len - 17
    for folder in ["", "/", "con", "nul:", "a\0b", "x".repeat(100_000), "\\\\?\\"]:
      doAssert safeName(projectKey(Id, canonicalFolder(folder, true)))
      doAssert safeName(projectKey(Id, canonicalFolder(folder, false)))

  block names:
    doAssert incomingName(42) == "incoming-42.vsdb"
    doAssert outgoingName(42, 7) == "outgoing-42-7.vsdb"
    doAssert viewName(42) == "view-42.vsdb"
    let at = dateTime(2026, mNov, 9, 7, 5, 3, zone = utc())
    doAssert asideName(at) == "aside-20261109-070503.vsdb"
    doAssert FolderCopyName == "records.vsdb"
    doAssert localDir("/cfg", "k") == "/cfg" / "records" / "projects" / "k"
    for name in [incomingName(high(int)), outgoingName(high(int), high(int)),
        viewName(0), asideName(at)]:
      doAssert safeName(name)
      doAssert name.endsWith(".vsdb")

  block civilTimes:
    # the calendar by arithmetic agrees with the standard library's, across leap days, the
    # century rules and the ends of days
    var r = initRand(7)
    var stamps = @[0'i64, 1, 86_399, 86_400, 951_782_400, 951_868_799, 4_107_542_400,
      1_763_200_961, 253_402_300_799, 68_256_000, 1_709_164_800]
    for _ in 0 ..< 20000:
      stamps.add r.rand(0'i64 .. 253_402_300_799'i64)
    for t in stamps:
      let c = civilTime(t)
      let d = fromUnix(t).utc
      doAssert c == (year: d.year, month: ord(d.month), day: d.monthday, hour: d.hour,
        minute: d.minute, second: d.second), $t
      doAssert asideNameAt(t) == asideName(d), $t
    doAssert civilTime(-1) == (year: 1969, month: 12, day: 31, hour: 23, minute: 59,
      second: 59)

when isMainModule:
  main()
