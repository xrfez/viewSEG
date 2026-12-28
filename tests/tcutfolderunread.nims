# The folder slice opens each file itself, with the access the build gives: unmapped here,
# as on a network share, so that a read can fail in earnest.
switch("define", "parseSegUnmapped")
