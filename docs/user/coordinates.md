# Coordinate systems

Two systems matter for a survey file: the **project's**, which the map is in, and the file's
**own**, which its numbers are written in. Where the two differ, viewSEG transforms the file's
points into the project's.

## The project's coordinate system

The **Project** window has a **Coordinate system** section. It shows the system's name, code and
unit, or says "Not set". **Choose...** (**Change...** once one is set) opens a list you can search
by code or by words of the name, the area or the unit. Pick a system and press **OK**.
**Clear** takes it away. **From the files' headers**, in the same chooser, shows what the headers
of the survey files on the map say, with a **Use** button where that gives a system.

The chooser keeps **OK**, **Cancel** and **Open project grids folder** in place while the
list loads, if the list is unavailable or empty, and when a search finds no matches.

With none set, survey coordinates are drawn as the files give them, latitude and longitude as
degrees, and nothing is asked.

The system is locked once a survey is imported into the project (**Project > Survey > Import survey**).
**Change...** and **Clear** are then dim: "The project's coordinate system cannot be changed
while the project has a survey: remove the survey files to change it." **Project > Survey > Clear survey**
does that.

Choose the system before you load survey files. Changing it does not move survey points already
on the map: open those files again. That does not place a file of latitude and longitude with
no datum already on the map: the load is refused until the survey is cleared
([below](#latitude-and-longitude-with-no-datum)).

## A survey file's own system

viewSEG takes it from the first of these that applies:

1. A system chosen for the file.
2. A code its headers state (OGP P1/11).
3. For a file of latitude and longitude, a datum its headers name that viewSEG recognises.
4. Otherwise a file of grid coordinates is taken to be in the project's system.

The fourth can put points in the wrong place. SPS headers that name a datum, a
projection or a zone do not set the file's system by themselves when the coordinates are grid
coordinates. Read **Messages** after loading:

- "... headers name no coordinate system: taken to be in ..." means nothing was transformed.
- "... headers name ...; the project is in ... The coordinates are drawn as they are, not
  converted" means the headers name a datum that was not matched to the project's.

In both cases check that the project's system is the one the file is in. The window asks for a
file's system only in the case below; for any other file an agent can choose one
([below](#what-an-agent-can-do)).

## Latitude and longitude with no datum

SPS headers whose grid units (H20) are degrees or arc seconds make a file one of latitude and
longitude.

When the project has a system, a file of latitude and longitude whose headers give no datum
viewSEG recognises is not placed on a guess. A file not yet on the map is refused and waits:
"... gives latitude and longitude, and its headers name no datum: use Choose system... in the
Files window." A file whose layer is already on the map (loaded before the project system was
set, then opened or imported again) does not wait: "... gives latitude and longitude, and its
headers name no datum: it is already on the map, so its system is not chosen until the survey
is cleared (Project > Survey > Clear survey)." Clear the survey and load it again.

The chooser does not open by itself. The Files window shows a line naming the waiting
files (at most 3, then a count), and its **Choose system...** button opens the chooser
on the geographic systems. Pick the system they are in and press **OK** to choose it
for the waiting files and request a load onto the map. At most 32 files keep a choice,
including files already loaded. **Messages** names the oldest choices dropped to make room.
A waiting file whose choice is dropped stays waiting. With 33 waiting files and no
other file with a choice, this happens to the first waiting file.
If survey work is running, the choice is recorded and the load is refused. Open
**Choose system...** and press **OK** again when the work ends. If **Import survey**
refused the files while a seismic file was open, run it again with that file open to
match the loaded survey to its traces.

**Cancel** closes the chooser and the files stay waiting on the Files window line. Nothing
is written to **Messages**.

To undo a wrong choice: **Project > Survey > Clear survey**, then load the survey files again: they are
refused again, and the Files window's line with **Choose system...** appears again. Clear survey removes the whole imported survey and every file's chosen
system. It has no undo, and the files on disk are not touched.

## Seismic files and underlays in another system

Trace positions in a seismic file are **never transformed**. When the file's headers state
coordinate system codes and none is the project's, **Messages** warns once for that file, and
its coordinates are used as they are. If the project's system is the wrong one, change it.

[Underlays](../plot-window.md#underlays) in another system are placed into the project's.

## Datum-shift grids

Some changes of datum need a grid file to be accurate. viewSEG ships one,
`us_noaa_conus.tif` (NAD27 to NAD83, conterminous United States), and downloads nothing. When a
better transformation needs a grid that is not there, **Messages** names it, with its download
address when one is known.

Put the file in one of these folders, searched in this order:

1. the project's `grids` folder (**Open project grids folder** in the chooser makes and opens it);
2. `grids` in the viewSEG settings folder;
3. `grids` beside the program;
4. `grids` one folder above the program.

The chooser lists the folders with the number of grid files in each. After adding a grid, import
the survey again with a seismic file open, or clear the survey and load it again. While the system
is locked, a **Datum grids...** button appears when the project's survey is missing a grid.

## The status bar's coordinates and unit

With the pointer on the map, the **status bar** shows **E** and **N** at the pointer: `m`
(metres), `ft` (international feet), `ftUS` (US survey feet) or `°` (degrees). The unit is the
first one known of:

1. the project's coordinate system;
2. an imported survey: the unit you confirmed, or the one taken from its headers;
3. the survey files' headers;
4. the open seismic files.

With none, it says "(units not given)". When the unit is not the one you expect, check the
project's system first. The label converts nothing: the unit of a seismic file's own header
coordinates may differ, and **Messages** says when the units named by what is loaded disagree.

## What an agent can do

Through [agent control](../agent-control.md):

- `project crs` sets the project's system from a code such as `EPSG:2278`, or takes it away with
  an empty one. It needs the **keep** level, and the lock above applies.
- `choose crs` chooses one survey file's own system from a code, or goes back to what its headers
  say. It needs the **change** level. It is refused once the file is loaded: clear the survey,
  choose, then load again.
