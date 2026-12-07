# Find receivers whose header position disagrees with the survey

The program makes this check while the map filter `header position disagrees with the survey`
is on. Turning the filter on needs `keep` or `write`. `positionCheck.done` is true only while
that filter is on: what it shows is what the filter computed, including today's station moves.
Never report that the check ran, and never report `summary.positionDisagrees` or a row's
`positionError` as its result, unless `positionCheck.done` is true.

1. Read the panels, the survey and the control level. Use the ID of the panel whose `role` is
   `seismic` in the geometry queries, unless the user asks about another panel. The examples
   use panel 1.

   ```json
   {"name":"state","arguments":{"parts":["panels","survey","agent"]}}
   ```

2. Read one row of the geometry table. If `available` is false, quote its `why` and stop.
   If `positionCheck.done` is true, go to step 4.

   ```json
   {"name":"state","arguments":{"parts":["geometry"],"panel":1,"rows":1}}
   ```

3. The check has no result yet. Quote `positionCheck.why`, then read the map. The filter is on
   when `map.filters` has an entry named `header position disagrees with the survey`;
   `map.filters` is absent when no filter is on. That entry's `state` is `computing` while the
   check runs, and `not checked` when the check cannot run.

   ```json
   {"name":"state","arguments":{"parts":["map","agent"]}}
   ```

   Whenever that entry's `state` is `computing`, call `wait` and repeat the query of step 2.
   Do this in every case, including when you did not turn the filter on. Continue when `wait`
   returns `idle: true`. If it times out, report the outstanding work or request shown by the
   program. If `positionCheck.done` is then true, go to step 4. If the state is still
   `computing`, wait again. Stop only when the check cannot run: the filter is on, its `state`
   is not `computing`, and `positionCheck.done` is false. Quote `positionCheck.why` and stop.

   If the filter is off and the level is `look` or `change`, ask the user to turn the filter on
   in the map, or to grant `keep`, and stop.

   If the filter is off and the level is `keep` or `write`, turn it on. The command replaces
   the whole enabled set, so put every name `map.filters` has now into `mapFilters`, with the
   position filter added. The example is for a map with no other filter on. Tell the user that
   the filter is saved and stays on. The check is then `computing`: wait, as above.

   ```json
   {"name":"command","arguments":{"kind":"map filters","mapFilters":["header position disagrees with the survey"]}}
   ```

   Then call `wait`, the same call used whenever the state is `computing`.

   ```json
   {"name":"wait","arguments":{}}
   ```

4. Read the disagreeing rows. Report `summary.positionsJudged` (the traces compared),
   `summary.positionDisagrees` (those that disagree), the unit `unit.positionError` and the
   limit `positionCheck.tolerance`. Match each row to `columns` and give its receiver station
   (`rcvLine`, `rcvPoint`, `rcvIndex`) and its `positionError`. A count of zero is a result of
   the check; a check that did not run has no count. Follow `next` as the next `offset` only as
   far as needed. Restart at offset 0 if `revision` changes between pages.

   ```json
   {"name":"state","arguments":{"parts":["geometry"],"panel":1,"only":"disagree","rows":20}}
   ```

5. For a disputed trace, read its headers: put the row's survey-wide `trace` ID in place of
   the 0 of the example. Cite the receiver coordinate fields in `headers` (block, field, value
   and byte offset), which are as the file stores them. In SEG-Y these are `groupX` and
   `groupY`, scaled by `coordinateScalar` (a negative scalar divides). `keys` can hold the
   survey's positions after an import. Leave any edits to a separate user request.

   ```json
   {"name":"headers","arguments":{"trace":0}}
   ```
