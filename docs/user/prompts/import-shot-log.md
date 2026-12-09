# Import a shot log into the project

The shot log lives in the project's database, as the shot table. Importing needs `keep`. The
import never changes the user's log file. Clear the table only when the user asks for that.

1. Read the project, the shot table and the control level. If `project.open` is false, say
   that a project must be open and stop: with none, the file is held for this run only, or
   refused. If `agent.level` is `look` or `change`, say the import needs `keep` and stop.
   Note `table.total`, the shots the table holds now.

   ```json
   {"name":"state","arguments":{"parts":["project","shotLog","agent"],"rows":5}}
   ```

2. Import the file from its absolute path in `logPath`. The agent's import has no dialog: it
   takes the column map given, else the last one when it fits, else a guess, and is refused
   at once when that map has no GPSTB and no Time (UTC). Put the answer to the question about
   shots in `logAnswer`: the table holds shots the file lacks, and `remove` deletes them with
   their results, `keep` leaves them. Ask the user which. Never pick `remove` yourself, and
   never send `cancel`: it is refused. Without `logAnswer`, such an import waits for the
   user's own answer in the program, and `wait` does not wait for it.

   ```json
   {"name":"command","arguments":{"kind":"import shot log","logPath":"/data/shots.csv","logAnswer":"keep"}}
   ```

3. Call `wait`, then read Messages. It says how many shots the import removed or kept, then
   how many are new, in the table and removed. Quote it. A refusal is quoted as it stands.

   ```json
   {"name":"wait","arguments":{}}
   ```

   ```json
   {"name":"state","arguments":{"parts":["messages"]}}
   ```

4. Read the result in the shot table. `table.total` is the shots now held, `table.columns`
   gives each column's `col` and `name`, and each row has its `row` number, `time`, `cells`
   in the order of `columns`, and `problems` (the window's status text for that shot, empty
   when it flags none). Follow `next` as the next `offset` only as far as needed, and
   restart at offset 0 if `table.revision` changes between pages. An empty table has a
   `notes` that says so.

   ```json
   {"name":"state","arguments":{"parts":["shotLog"],"rows":20}}
   ```

5. Importing the same log again brings in only what is new: no second copy of a shot. It
   overwrites edits in the columns the file supplies, so tell the user before you repeat it
   after cell edits.

6. To fix a cell with `edit shot log cell`, only when the user asks: take `row` from the table of step 4 and `col` from
   `table.columns`, and give the new text. A time column is not edited: the time is the
   shot's key, so correct it in the log file and import again. Read the table again after.
   `undo shot log edit` takes the last edit back.

   ```json
   {"name":"command","arguments":{"kind":"edit shot log cell","logRow":0,"logCol":2,"logCell":"101"}}
   ```

   ```json
   {"name":"command","arguments":{"kind":"undo shot log edit"}}
   ```

Never run `clear shot log` unless the user asks: it empties the project's table. Leave the
user's log files where they are.
