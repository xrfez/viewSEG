# Shared switches for every test in tests/ (the project's config.nims still
# applies: outdir, CPU target).
switch("path", "$projectdir/../src")
switch("path", "$projectdir")
# Stop at a queue boundary to exercise both orders of a file close and a panel read.
switch("define", "testJobOrder")
# Read the Map's widget arguments in the frame that drew them.
switch("define", "testMapWords")
# Count the Hilbert plans a sweep measurement builds (tvibsweepplan).
switch("define", "testPlanCount")
# Count source resolutions and request comparisons in the stored marks follow.
switch("define", "testPickCount")

# `-d:addressSanitizer` (the `nim asan` task): ASan with C malloc, so every
# allocation is tracked, and no Nim signal handler, so ASan reports directly.
# gcc and clang (Linux, macOS) or MSVC (`--cc:vcc`); MinGW has no ASan.
when defined(addressSanitizer):
  switch("debugger", "native")
  switch("define", "noSignalHandler")
  switch("define", "useMalloc")
  when defined(vcc):
    switch("passC", "/fsanitize=address")
  elif defined(windows):
    {.error: "nim asan needs gcc/clang on Linux or macOS, or MSVC (--cc:vcc)".}
  else:
    switch("passC", "-fsanitize=address -fno-omit-frame-pointer")
    switch("passL", "-fsanitize=address -fno-omit-frame-pointer")

# Allocation counting: a test can check that a steady state allocates nothing.
switch("define", "nimAllocStats")
