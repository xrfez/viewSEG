## A `Statement` has one owner: copying it is a compile error.
## Expect: =copy
import viewSEG/core/store/db

var a = Statement()
var b = a
discard b
