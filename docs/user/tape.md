# Tape images

The tape reader in viewSEG's core lists and extracts sections of a read-only SIMH tape
image. A section ends at a tape mark. The list gives its number, the kind identified from
its opening blocks, its payload bytes and tape records, and the first shot number if known.
Tape images and simulated tapes have been tested. Real tape drives have not been tried.

`listTape` returns the contents without writing. `readTape` takes the path of a new
destination folder and extracts all sections, an inclusive range, or a selection of section
numbers. To read beyond two consecutive tape marks, start the selection after the empty
section. The result says when the empty section was reached and what the next read found.
A blank image produces no folder.

Each section normally becomes one disk file. Consecutive selected SEG-D sections can
be joined. A FIXREC label makes joining behind that label the default. A label, an unknown
section, a table of contents, or a gap in the selection ends the current group. SEG-Y text
headers start separate files, even if a tape mark is missing. A standalone label is saved
as `label.txt`. Unknown payloads are copied byte for byte to `tapefile_NNNN.bin`.
A repeated name gains a numeric suffix. The destination also receives `tape-contents.csv`.

The reader publishes each file after closing its part file. When a tape record cannot be
read, any readable prefix of the damaged file is saved with `_incomplete` before its
extension. The reader resumes at the next mark if it can reach it. A stop or a destination
write failure removes the unfinished part. Files already placed stay in the destination.
