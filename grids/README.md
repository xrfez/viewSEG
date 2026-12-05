# Grid files

A grid file is a shift model a coordinate transformation uses when a formula is not
enough on its own, for example to move positions from one geodetic datum to another.
viewSEG does not download grid files. This folder ships one: `us_noaa_conus.tif`, the
NAD27 to NAD83 shift for the conterminous United States, so that transformation uses
it out of the box.

Grids for Canada and Alaska are not shipped. For the basic NAD27 to NAD83 shift there,
fetch `ca_nrc_ntv2_0.tif` (Canada) and `us_noaa_alaska.tif` (Alaska) from the PROJ-data
project, <https://cdn.proj.org/>, and put them where the next section says.

## Where to put a grid file

viewSEG looks for a grid file by name in these folders, in order. The first one that
has the file is the one that is used, so the project's folder wins:

1. the open project's `grids` folder (this project only; make the folder if it is not
   there);
2. `grids` inside your viewSEG settings folder (`viewSEG --paths` prints where that is;
   make the folder if it is not there);
3. this folder, `grids/`, next to the program (every project).
4. `grids/` one directory above the program.

A file you add is used by the next import or the next time a project opens. Import the
survey again after you add one. Many files published for use with the coordinate
library are at <https://cdn.proj.org>.

## Licences of the files in this folder

`us_noaa_conus.tif` is public domain: its source is NOAA's National Geodetic Survey, and
it is distributed by the PROJ-data project. A file you add keeps the licence its
publisher gave it. That licence is not viewSEG's MIT licence. Read it before you copy the
file into a grids folder.
