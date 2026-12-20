# Release notes

## Unreleased

Opening an older project restores the survey held in its database. An interrupted
survey import is no longer resumed, and the next save drops its file list.

The job tables now store SNR totals and the sum of absolute dB for SNR errors.
The Trace quality Database tab, its CSV and the agent's job counts show each row's
SNR sum, measured units and mean SNR. The CSV and agent rows include the sum and
count errors. The tab calculates the mean error from those five figures as
`(sum error + |mean| × count error) / count`.
A held survey file keeps the kind it was told at import (by its extension, its records,
or for a file neither tells, the read-as it was imported with) in its own column.
**A writable open sets the entire older records database aside and starts empty**,
even for schema 5 without all the SNR columns or the survey files' told kind.
Messages shows where to find the old file. Nothing carries over, including the survey,
shot log, job counts and fold, edits and kills, Treat as choices, station moves, trace
rules and first-break picks. Reimport the survey and shot log, then recount the files.
Read-only opens and incompatible backups leave the old files untouched.
See [Records database upgrade](docs/project.md#records-database-upgrade).
