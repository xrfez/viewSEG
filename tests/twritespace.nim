## How a byte count is said, and the folder a destination file is written in.
##
## Seen to fail: with `sizeWords` dropping the unit, "1.5 GB" was "1.5". With
## `writeFolder` returning the file, a destination's folder was the file itself.

import viewSEG/core/writeest

proc main*() =
  block a_count_is_said_in_decimal_units:
    doAssert sizeWords(1_500_000_000) == "1.5 GB", sizeWords(1_500_000_000)
    doAssert sizeWords(1_500_000) == "1.5 MB", sizeWords(1_500_000)
    doAssert sizeWords(1) == "0.1 kB", sizeWords(1)
    doAssert sizeWords(0) == "0.1 kB", sizeWords(0)

  block a_destination_names_its_folder:
    doAssert writeFolder("/data/shots/out.sgy") == "/data/shots"
    doAssert writeFolder("out.sgy") == "."
    doAssert writeFolder("") == "."

  echo "twritespace: ok"

when isMainModule:
  main()
