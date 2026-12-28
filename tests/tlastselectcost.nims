# The compiler calls `nimProfile` in every loop and at every proc's start: the test counts
# those calls. The hook needs stack traces.
switch("profiler", "on")
switch("stackTrace", "on")
