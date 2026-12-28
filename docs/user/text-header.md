# Text header of the SEG-Y files written

A SEG-Y file starts with a text header of 40 lines (cards) of 80 characters. The **Output**
window (File > Output...) can write the header of each SEG-Y file from a **template** of the
project, filled in for that file: the survey, the file's name, its record numbers, the day
it was written. The **viewSEG default** records the source filename, the trace edits applied,
the reference used for correlation and the viewSEG version. It also gives the first retained
source record number when available. For a SEG-Y source it preserves the character set and
carries the source's text cards in order as space permits. Source and reference names
that span several cards continue on the next card. The generated text uses ASCII escapes
for bytes outside the printable range. A field that needs more than eight cards ends in
an ellipsis.

When an Output write or a slice stores a position from a survey join or a station move
in a trace header, the default header adds `POSITIONS: from the project's survey`.
When Output converts a file to SEG-Y, a survey source point qualifies if it differs
from the source point recorded in the input file.
The card is one of the writer's own cards. In an Output write it follows SOURCE, EDITS,
REFERENCE, WRITTEN BY and the first source record; in a slice it follows SHOT LOG, or the
correlation note when there is one. The source's carried cards follow it, each one card
lower with its own text. When all 38 cards are used, the card takes the place of the last carried source
card. A carried source card that already reads `POSITIONS: from the project's survey` is
dropped, so a copy never claims the positions of an earlier write. Keeping the file's own
positions leaves this card out. A template uses its own cards.

The right pane of the Output window has a **Text header** row, shown while **Format** is
SEG-Y. Its drop-down lists the templates of the project and **viewSEG default**, the
choice when no template is in use. The result lines of a
write say "Text header: template 'NAME'." for each file written with one.

A template belongs to the project: templates are kept only while a writable project is
open. With no project, the row is dim and its tooltip says so.

## Edit a template

**Edit...** beside the drop-down opens the **Text header template** window, with the template
in use (or an empty one).

- **Name.** The name the project keeps the template by ("Name of this template"), at most 64
  characters. Saving with the name of a kept template, whatever the case, replaces it.
- **Character set.** **EBCDIC** (the traditional one) or **ASCII**. A copy of a SEG-Y file is
  always written in the character set of its source: the result line says so when that
  differs from the template's.
- **The lines.** At most 38 lines of 80 characters, in a fixed-width font under a column
  ruler; the line under the box counts the lines and the longest line. Cards 39 and 40 are
  always written by the program. A line holds Latin-1 characters only (no control
  character, no character past U+00FF); ASCII holds the printable ones.
- **Insert a token** puts a token at the cursor, or at the end when the cursor was not in
  the lines.
- **Import...** (beside the token list) takes the lines in from a file. Choose a plain text
  file (ASCII, Latin-1 or UTF-8, with LF or CRLF line ends), or a file whose first 3200 bytes
  are a SEG-Y text header, in EBCDIC or ASCII (a file of exactly 3200 bytes, or any SEG-Y
  file). The file is read in the background and never changed. The lines replace the lines in
  the box, and the template is kept only when you save it. A line longer than 80 characters
  is cut and lines after line 38 are dropped; the line under the buttons says how many
  ("3 lines were longer than 80 characters and were cut; 5 lines after line 38 were
  dropped."). Lines are not padded: the writer pads each card. From a SEG-Y header, cards 1
  to 38 are taken, with their trailing blanks left off, and the line says which character set
  was read; the template's character set is not changed. From a plain text file, what the
  template cannot hold is changed and counted in that line: tabs and other control characters
  become spaces, characters past U+00FF (or U+0080 to U+009F) become "?", and a brace is
  written as `{{` or `}}` so that it stays text and is not taken for a token. A file over
  1 MiB that does not start with a SEG-Y text header, a binary file and a UTF-16 file are
  refused with a sentence. **Undo import** puts back the lines that were there
  before.
- **Preview** shows the lines filled in for the file the Seismic window shows, or with
  sample values when none is shown (it says which). The preview shows `none` for edits and
  reference because those values come from the write. With **Keep the file's own positions**
  on, a live preview with a source or receiver position token shows the session's positions
  and says that the write uses the original header positions. Doubled braces such as
  `{{srcPoint}}` render as literal text. The warning below the preview identifies a token
  the file has no value for, a line that is too long after filling, or a character the
  character set cannot hold.
- **Save** keeps the template in the project and uses it. **Save as new** does the same for
  a name not kept yet. **Delete** removes the template of that name. **Cancel**, Esc and the
  close button leave the project as it was. Ctrl+Enter saves. While the template has a problem
  Save is dim, its tooltip gives the reason, and the reason is under the preview. With 32
  templates already kept, a valid draft with a new name dims **Save** and **Save as new**
  and blocks Ctrl+Enter. The tooltip asks you to delete a template first, and the draft
  stays open. **Save** can still replace a kept template.

If a template cannot be filled in for a file, Output writes the viewSEG default text header and
says why in the result; a slice by shot log writes its own header. Each other file in a batch is
handled independently. The text header choice is for SEG-Y files written by Output and by a slice
by shot log.

## Tokens

A word in braces is replaced by the file's own value when it is written. `{{` and `}}` are a
literal brace. A token that takes a width pads a number with leading zeros: `{record:5}`
(0 to 12 digits). A value that differs between the traces of a file is not one value: the
record, line, point and index tokens then write the **lowest-highest** of them (`5-9`; with
a minus sign at either end, `-5 to 3`, so the hyphen is not read as a sign); any other token
with no single value is a problem. The time of a SEG-D file is taken record by record, at
the earliest time in each, so a continuous record gives its first start.

| Token | What it writes |
|---|---|
| `{stem}` | the source file's name without its extension |
| `{file}` | the source file's name with its extension |
| `{date}` | the day of writing, UTC, as 2026-11-24 |
| `{clock}` | the time of writing, UTC, as 10:15:00 |
| `{edits}` | the trace edits applied when writing, or none |
| `{reference}` | the reference used to correlate the output, or none |
| `{version}` | the version of viewSEG |
| `{record}` (takes a width) | record number (FFID, or the SEG-D file number); lowest-highest when it differs |
| `{srcLine}` (takes a width) | source line |
| `{srcPoint}` (takes a width) | source point |
| `{srcIndex}` (takes a width) | source index |
| `{rcvLine}` (takes a width) | receiver line |
| `{rcvPoint}` (takes a width) | receiver point |
| `{rcvIndex}` (takes a width) | receiver index |
| `{time}` | UTC time of the record, as 20261124T101500Z |
| `{systemSerial}` (takes a width) | SEG-D system serial |
| `{controller}` (takes a width) | signature controller serial |
| `{vibrator}` (takes a width) | vibrator number |
| `{fileNumber}` (takes a width) | signature file number |
| `{sigLine}` (takes a width) | signature line |
| `{sigStation}` (takes a width) | signature station |
| `{shotId}` (takes a width) | shot id |
| `{sweepId}` (takes a width) | sweep id |
| `{sensorSerial}` | serial of the unit that recorded the traces |
| `{vendor:NAME}` | a vendor field by name; lowest-highest when a number differs |

Record and geometry tokens share values with [name patterns](output-file-names.md).
With **Keep the file's own positions** on, geometry tokens use the original headers of
the input held open for the write.

`{vendor:NAME}` writes a field of a vendor header map (see Vendor header maps) over the traces
that go into the file. `NAME` is the name a display line lists for the field: the bare name
when only one field has it, else `block.name`. A trace that has no value for the field is
left out, as for `{record}`. An integer is written without a decimal point, a number with a
fraction as any number is here (at most four decimals, the point written `p`: `12p5`), and a
text as it is, without the blanks at its ends. When the traces that have a value agree, that
is the token. When they differ in a number, the token is `lowest-highest` (`40-41`); with a
minus sign at either end it is `lowest to highest` (`-5 to 3`), so the hyphen is never read
as a sign. When they differ in a text, the token has no single value. A field that no trace
has, a name no loaded map knows, or a number that is not finite or is 1e15 or more, has no
value at all; a text with a byte that is not printable ASCII is "not a text the header can
hold". Either way the template is not used for that file and the result line names the
token. A field is read only when a template uses it, and the preview reads it off the main thread; with no file shown it writes `42`.
