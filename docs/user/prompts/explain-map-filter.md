# Explain a map filter and apply a requested change

1. Read the map and the control level. Find the filter the user names in `map.options`: its `id`
   is `map.filter.` followed by the filter's name in lower case with dashes for spaces. Give its
   `label` (the name, with what it found when it is on), `value` (`on` or `off`) and `explain`.
   If `available` is false, include the program's reason, `whyNot`.

   ```json
   {"name":"state","arguments":{"parts":["map","agent"]}}
   ```

2. If the user asked only for an explanation, stop here.

   A change needs `keep` or `write`. At `look` or `change`, say that it needs `keep` and stop.
   Do not turn on a filter whose `available` is false: report `whyNot` and stop.

   The command replaces the whole enabled set. Start from the names `map.filters` has now
   (`map.filters` is absent when no filter is on), add or remove only the filter asked for, and
   send all of them in `mapFilters`. The names are those the command's schema offers, such as
   `noisy`, not the option's `id`. The example is for a map that has `noisy` on when the user
   asks for `killed` too. An empty array turns every filter off. The choice is saved, as a click
   in the map is.

   ```json
   {"name":"command","arguments":{"kind":"map filters","mapFilters":["noisy","killed"]}}
   ```

3. Call `wait`. Continue when it returns `idle: true`. If it times out, report the outstanding
   work or request shown by the program.

   ```json
   {"name":"wait","arguments":{}}
   ```

4. Read the map again. Report the filter's `value` and, when it is on, the `state`, `count` and
   `note` of its entry in `map.filters`. A `state` of `not checked` is not a count of zero: give
   the `note` in the program's own words.

   ```json
   {"name":"state","arguments":{"parts":["map"]}}
   ```
