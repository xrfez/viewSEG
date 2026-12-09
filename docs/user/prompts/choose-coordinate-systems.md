# Choose the coordinate systems of a survey

Never invent a system. When a file does not say which one it is in, ask the user.

1. Read the project and the control level. `project.crsCode` and `project.crsName` are the
   project's system ("" when it has none), and `project.survey.state` says whether a survey is
   loaded. Setting the project's system needs `keep`; choosing a file's own system needs
   `change`. Say which the level lacks and stop.

   ```json
   {"name":"state","arguments":{"parts":["project","agent"]}}
   ```

2. To set the project's system, use the code the user gave, such as `EPSG:2278`. It is
   refused once the project has a survey. An empty `crsCode` takes the system away.

   ```json
   {"name":"command","arguments":{"kind":"project crs","crsCode":"EPSG:2278"}}
   ```

3. A survey file of latitude and longitude whose headers name no datum, loaded into a project
   that has a system, is refused until a system is chosen for it. Messages says so: read it.

   ```json
   {"name":"state","arguments":{"parts":["messages"]}}
   ```

   Ask the user which geographic system the file is in; name the file. Then choose it with
   the file's path and the code. `byHand` true says the code is the user's choice; `byHand`
   false goes back to what the headers say. The command stores the choice and loads
   nothing: load the survey again, as the Files window's Choose system... does.

   ```json
   {"name":"command","arguments":{"kind":"choose crs","crsChoice":{"path":"/data/survey/rcv.sps","code":"EPSG:4267","byHand":true}}}
   ```

   Use a geographic system for this choice only: a projected or other system is not what the
   file's headers hold.

4. A file already on the map is refused in the same way, and its system cannot be chosen
   or changed until the survey is cleared. Say that to the user. Do not clear the survey on
   your own: `clear survey` removes every imported file and each file's chosen system.
   Only when the user asks for it, clear, choose the system, and load the files again.

5. Check the result. Read Messages after the load: it says what each file was taken to be in,
   and when its coordinates were drawn as they are. Read the map's layers: a file that placed
   has a layer with `points`.

   ```json
   {"name":"state","arguments":{"parts":["map","messages"]}}
   ```

   The `system` and `systemFrom` of the map's `underlays` say which system an underlay is in
   and where that came from.
