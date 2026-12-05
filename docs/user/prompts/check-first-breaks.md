# Check first-break picks against the model on the displayed record

1. Read the panels and control level. For the record the user wants to check, use the panel
   whose `role` is `seismic`, even if the user selected Aux. Read that Seismic panel's
   `display.firstBreaks`. Use its ID in the display command, picks queries, and pick strip.
   The examples use panel 1.

   ```json
   {"name":"state","arguments":{"parts":["panels","agent"]}}
   ```

2. If the first-break overlay is off, turn it on at `change`, `keep`, or `write`. At `look`,
   tell the user to turn on the first-break overlay and stop. If the overlay is already on,
   read the picks at the current level.

   ```json
   {"name":"command","arguments":{"kind":"display","panel":1,"display":{"firstBreaks":true}}}
   ```

   After turning on the overlay, call `wait`. Continue when it returns `idle: true`.
   If it times out, report the outstanding work or request shown by the program.

   ```json
   {"name":"wait","arguments":{}}
   ```

3. Read the flagged rows. If the table is unavailable, quote its `why`. Otherwise report
   `summary.flaggedTraces` and the model limit `summary.limitMs` when available. Match each
   row to `columns` and report `residualMs` in milliseconds of file time where available.
   To explain a missing pick, repeat the picks query with `only: "skipped"` for traces the
   picker left out, such as killed traces or traces with a different sample interval, or
   `only: "unpicked"` for traces the picker searched without finding a break. Use the
   matching row's `why`. Follow `next` as the next `offset` only as far as needed. Restart
   at offset 0 if `revision` changes between pages.

   ```json
   {"name":"state","arguments":{"parts":["picks"],"panel":1,"only":"flagged","rows":20}}
   ```

4. For a visual check, read the Seismic panel's current display with the `state` call from
   step 1. If `display.breakShowPicks` is false, report the table's results and stop.
   When the pick marks are visible, request a strip with 100 ms on either side of the range
   of drawn pick times. To focus on a group, set `strip.traces` to two survey-wide IDs from
   the table's `trace` column, in increasing order. The IDs bound the requested range.
   Describe the strip in plot time, using `drawnPickMs` when relating the image to the
   table. Leave any edits to a separate user request.

   ```json
   {"name":"screenshot","arguments":{"strip":{"panel":1,"windowMs":100}}}
   ```
