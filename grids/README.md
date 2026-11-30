# Grid files

A grid file is a shift model a coordinate transformation uses when a formula is not
enough on its own, for example to move positions from one geodetic datum to another.
viewSEG does not download grid files. This folder ships none.

## Where to put a grid file

viewSEG looks for a grid file by name in these folders, in order. The first one that
has the file is the one that is used, so the project's folder wins:

1. the open project's `grids` folder (this project only; make the folder if it is not
   there);
2. `grids` inside your viewSEG settings folder (`viewSEG --paths` prints where that is;
   make the folder if it is not there);
3. this folder, `grids/`, next to the program (every project).

A file you add is used by the next import or the next time a project opens. Import the
survey again after you add one. Many files published for use with the coordinate
library are at <https://cdn.proj.org>.

## Licences of the files in this folder

No grid file is shipped here, so there is none to list. A file you add keeps the
licence its publisher gave it. That licence is not viewSEG's MIT licence. Read it
before you copy the file into a grids folder.
