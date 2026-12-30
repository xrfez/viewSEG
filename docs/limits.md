# Limits, errors and common mistakes

## What it does not do

- **Edit trace or binary header values in place.** To set SEG-Y binary header fields
  in a copy, use **File > Output... > Binary header > Edit...**. Output fills the
  written file's text header from the selected template or the default provenance
  header. [Binary header sets](user/binary-header.md) · [Text headers](user/text-header.md)
- **Export a header file or patch.** For a spreadsheet, open **Headers > Trace
  table**, choose the fields and **The whole file**, then **Copy the table** and paste.
  [Headers](user/QUICKSTART.md#headers)
- **Convert coordinates when writing SEG-Y.** Output and Slice leave the numbers as supplied.
  The [measurement system](user/binary-header.md#measurement-system) cannot distinguish
  international feet from US survey feet or describe two units in one file.
- **Choose an output byte order, write SEG-2, or convert to SEG-D Rev 2.**
  Output offers SEG-Y Rev 0, 1, 2.0 and 2.1, and SEG-D Rev 3 for conversion.
  A SEG-Y copy keeps its source byte order.
  SEG-D needs a recording time in the years 1950 to 2049. If the writer cannot
  supply one, it refuses the write and explains why.
  [Output](user/QUICKSTART.md#output)
- **Store the station extension in SEG-Y Rev 0 or 1.** Choose Rev 2.0 or 2.1
  for a conversion that keeps source and receiver lines, fractional points and point indices.
  A SEG-Y template uses the station fields its own headers provide.
  [Output](user/QUICKSTART.md#output)
- **Slice into receiver gathers or correct clock drift.** The window writes
  shot records. Correct the clock times before slicing. To inspect one
  receiver across shot records, open a receiver gather from the Files list.
  [Slice by shot log](user/slice-by-shot-log.md) ·
  [Receiver gathers](user/QUICKSTART.md#receiver-gather-across-files)
- **Apply statics from trace headers.** Inspect the stored fields in **Headers**.
  Apply statics in processing software when the job needs them.
  [Headers](user/QUICKSTART.md#headers)
- **Deconvolve, stack repeated sweeps or generate a sweep from a table.** Use
  processing software for deconvolution or stacking. For an irregular sweep,
  right-click the recorded pilot and choose **Store as reference...**, or open
  the controller's signature file.
  [References](user/references.md) · [Signature files](user/signature-files.md)
- **Use a reference with a different sample interval.** Generate or store a
  reference at the record's sample interval.
  [Correlate](user/correlate.md)
- **Apply minimum-phase filters, mute or f-k filtering to seismic records, or
  write display gain.** Inspect f-k in its analysis plot. To write a copy with
  the Seismic window's filters, tick **Processing** in **Output**. Display AGC
  is for inspection. [Filters](plot-window.md#filters) · [Output](user/QUICKSTART.md#output)
- **Plot seismic amplitudes in volts or physical units.** Seismic plots and
  spectra use sample counts. Choose **Volts** or **Physical units** under
  **Sensors** in the project settings for the raw amplitude readout in the
  status bar. [Sensors and physical units](user/QUICKSTART.md#sensors-and-physical-units)
- **Keep or export a list of automatic first-break picks.** The overlay computes
  picks from the record or gather on view. Keep a verdict and its reason for
  an individual trace when you need a saved QC mark.
  [First-break overlay](plot-window.md#first-break-overlay) ·
  [Saved marks](agent-control.md#picks-and-geometry-as-numbers)
- **Write SEG P1 or export arbitrary SPS revisions.** **Export SPS...** in the
  Shot log window, opened from **View > Grids > Shot log**, writes S records
  from the shot table in SPS Rev 1.0 or 2.1. Keep the original relation file
  for X records. [Shot log](user/QUICKSTART.md#import-a-shot-log)
- **Be driven by an AI assistant on Windows.** Agent control works on Linux.
  [Agent control](agent-control.md)
- **Read or write tape directly.** Use a tape utility to transfer the records
  to files, then open those files in viewSEG.

## What an error means

| Error or status | What happened | What to do |
|---|---|---|
| “Desktop scale: …” | The Xwayland compositor's output information was unavailable, the compositor did not answer within 10 s or reported an error, or the connection ended. viewSEG keeps each screen's last accepted scale and uses SDL's scale for screens without one. | The details are in **Messages**. |
| “viewSEG needs OpenGL 3.3.” | The graphics driver cannot provide the required context or drawing functions. | Update the graphics driver, or start viewSEG on the computer itself and not in a remote session. On Windows, see [software OpenGL](user/QUICKSTART.md#no-graphics-card-or-an-old-driver-windows). |
| “No vendor map decodes a block of this file.” | The available maps did not decode a proprietary header block. | Check the project's vendor map, or add a map for the block and reload it. See [vendor header maps](user/vendor-maps.md). |
| “No seismic trace was matched to the survey.” | The survey join found no matching pair of stations. | Read the join details and check the source and receiver keys or the relation file's record and channel numbers. See [import a survey](user/QUICKSTART.md#import-a-survey). |
| “Survey work is running: try again when it ends” | Survey work is still active. | Wait for it in [Jobs](user/QUICKSTART.md#jobs) and try again. |
| “The reference sweep is sampled every … ms and the recording every … ms.” | Correlated slicing requires the same interval for the sweep and the recording. | Select a matching reference. See [correlated slicing](user/slice-by-shot-log.md#correlated). |
| “A SEG-Y header cannot state a start of … ms; the nearest it can is … ms.” | The delay and time scalar in a SEG-Y trace header cannot hold the requested start exactly. | Enter the suggested start or choose SEG-D. See [Slice by shot log](user/slice-by-shot-log.md). |
| “The start of no shot's record is inside this recording.” | None of the timed shots starts inside the recording. | Check the shot log's time column and compare it with the recording's span. See [where the recording does not fit the shots](user/slice-by-shot-log.md#where-the-recording-does-not-fit-the-shots). |
| “The destination already exists.” | Output or Slice already has a file at that path. | Choose another folder or filename. See [output file names](user/output-file-names.md). |
| “No row could be written.” | The shot log exporter found no source row that fits the chosen SPS revision. | Read the details in **Messages** and check the coordinates, line and point values. See [shot log export](user/QUICKSTART.md#import-a-shot-log). |

## Common mistakes

- **Counting expected traces from a receiver list alone.** Import the matching
  SPS X relation file so Missing traces can use the template for each shot.
  [Missing traces](user/QUICKSTART.md#missing-traces)
- **Assuming a map point is a recorder position.** Use the map's **Recorded**
  layer or **Headers** to inspect the file's own coordinates alongside the
  survey. [The map](user/QUICKSTART.md#the-map)
- **Changing an open file on Windows.** While viewSEG shows a memory-mapped file, another
  program can append to it, delete it, or rename a replacement over it. Overwriting it in
  place or cutting it short is refused: close it in viewSEG first and wait for **Closed**.
  [Files on a network drive](user/QUICKSTART.md#files-on-a-network-drive)
- **Moving only the project folder to another computer.** Put a database backup
  in the folder first, then import it at the destination.
  [Database backup and import](user/QUICKSTART.md#database-backup-and-import)
