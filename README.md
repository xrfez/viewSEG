# viewSEG

viewSEG is a desktop viewer for seismic field QC. Open SEG-Y, SEG-D or SEG-2 on
your field laptop and see which traces arrived, whether they are clean, and
where they were recorded.

![A shot record with the survey on the map](docs/images/hero.png)

## Why use viewSEG

- **Check the spread against the survey.** Match records to an SPS relation file
  and find the missing traces the acquisition template calls for. Follow a
  trace from the record to its station, then export folder QC counts for the
  daily report. [Missing traces and templates](docs/user/QUICKSTART.md#missing-traces)
- **Follow a trace across records.** Analysis windows look for the selected
  seismic and auxiliary traces throughout each record and name the traces they show.
  [The traces selected last](docs/plot-window.md#the-traces-selected-last)
- **Check first-break picks.** Compare picks with the model fitted to the components shown
  and with nearby traces. See when an earlier onset makes a pick doubtful.
  [First-break overlay](docs/plot-window.md#first-break-overlay)
- **Find stations with trace problems.** Trace quality opens on problem stations, with the
  complete list one click away. The summary and CSV explain the noisy count.
  [Trace quality](docs/user/QUICKSTART.md#trace-quality)
- **See why a sweep failed.** Compare phase, force, frequency and distortion
  against the planned sweep. Followed phase tracks full turns and shows gaps in the
  measurement. The verdict names findings such as a late start, a wrong frequency band
  or reversed polarity. You can reverse either accelerometer for analysis.
  The project's sweep limits also apply to folder QC.
  [Vibrator signature QC](docs/user/signature-files.md) · [Window settings](docs/plot-window.md#new-plot)
- **Keep looking while jobs run.** Step through records while folder reports,
  survey imports or output run in the background. Check their progress and
  messages in the [Jobs window](docs/user/QUICKSTART.md#jobs). Panels keep their
  component filters when returning to the same file, and frozen plots keep their pictures.
  [Reopen with options](docs/user/QUICKSTART.md#reopen-with-options)
- **Keep the evidence.** Save the survey, references and trace edits in a
  project. What it finds it reports, and it never corrects your data by itself.
  No window writes into a source file; selected edits go into a separate
  SEG-Y or SEG-D copy of the shown file or files in a listed folder. SEG-Y Rev 2 conversions
  can keep the station names for a survey join.
  [Projects](docs/project.md) · [Output](docs/user/QUICKSTART.md#output)
- **Slice continuous recordings by shot log.** Start each record before, at or after the shot.
  [Slice by shot log](docs/user/slice-by-shot-log.md)
- On Linux, an AI assistant can drive it through its own local interface,
  within the level you set. [Agent control](docs/agent-control.md)

![Trace quality report beside the recorded fold map](docs/images/mapqc.png)

![Sweep phase, force, frequency and distortion in Vibrator QC](docs/images/vibrator.png)

Vibrator QC judges a folder of sweeps with the project's limits and says where to set up
missing checks, including when to select a trace and set the target force.
[Vibrator QC](docs/user/QUICKSTART.md#vibrator-qc-of-a-folder)

![FFT window of a shot trace: the recorded trace and its amplitude spectrum](docs/images/spectrum.png)

## Get it

Download the Linux or Windows archive and unpack it: one folder, no installer.
It is free and open source (MIT), with no licence server and no database
server, and it works without a network. Run `viewSEG` on Linux or
`viewSEG.exe` on Windows. You need a 64-bit PC with AVX2 and OpenGL 3.3.
[Releases](https://github.com/xrfez/viewSEG/releases) ·
[Help with OpenGL on Windows](docs/user/QUICKSTART.md#no-graphics-card-or-an-old-driver-windows)

## Open your first shot record

1. Download `shots.sgy` from the [synthetic land samples](https://github.com/xrfez/viewSEG/tree/devel/samples/land).
2. In viewSEG, choose **File > Open file...** and select `shots.sgy`.
   The Seismic window opens field record 1 of 6 with 96 traces. Move the pointer
   over a trace to see its source and receiver light up on the map.

![The land sample showing its source and receiver lines](docs/images/land-map.png)

## Documentation

Find the guide for the job you want to do or the code you want to change.
[Documentation index](docs/index.md) · [Building and testing](docs/building.md)

The Spectrogram opens on a single trace by default and averages several when selected.
[Spectrogram and other analysis plots](docs/plot-window.md#new-plot)

Pick a display size under **Window > Size**. In a narrow window, **»** opens the
remaining menus. Saved layouts adapt floating windows to the display scale.
[Windows and display scale](docs/windows.md)

For a container build, see [contrib/devcontainer](https://github.com/xrfez/viewSEG/tree/devel/contrib/devcontainer).
