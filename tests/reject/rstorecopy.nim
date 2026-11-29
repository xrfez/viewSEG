## A `Database` has one owner: copying it is a compile error.
## Expect: =copy
import viewSEG/core/store/db

var a = open("never-opened.db", 1, [])
var b = a
discard b
