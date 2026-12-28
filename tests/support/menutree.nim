## Labels in drawing order for the menu walk and for checking paths in prose.
## User files, saved layouts and other variable entries have no fixed label.

const
  OverflowMenu* = "»" ## The last title when the bar cannot show every menu.
  Menus* = [
    ("File", @["Open file...", "Open files...", "Open folder...", "Open recent", "Close",
      "Reopen with options...", "Follow the latest file", "Prepare the next file", "Output...",
      "Slice by shot log...", "Quit"]),
    ("Project", @["New project...", "Open project...", "Recent projects", "Project settings...",
      "Vendor map", "Database", "Survey", "Shot log", "Generate a reference...",
      "Clear job counts...", "Close project", "Program settings...", "Import settings...",
      "Export settings...", "Reset the settings"]),
    ("Edit", @["Undo", "Redo", "Select all traces",
      "Import trace edits...", "Export trace edits...",
      "Clear all edits for this file", "File memory..."]),
    ("View", @["Windows", "Grids", "Analysis", "Template only", "First-break overlay"]),
    ("Process", @["CMP gather..."]),
    ("Tools", @["Reload vendor maps", "Leap seconds...", "Export messages...",
      "Agent control"]),
    ("Window", @["Reset the windows", "Bring all windows onto this screen",
      "Layouts", "Plot and map", "Side by side", "Wide plot", "Load",
      "Save layout as...", "Import layout...", "Export layout...", "Size", "Theme", "Light / dark",
      "Draw less often when idle", "Icon in the tray",
      "Minimize to the tray"]),
    ("Help", @["Keyboard shortcuts", "About viewSEG"])]
    ## The bar titles and their rows, including the shipped layout presets.
  Submenus* = [
    ("File", "Open recent", @["Clear the list"]),
    ("Project", "Database", @["Backup", "Import", "Project databases..."]),
    ("Project", "Survey", @["Import survey...", "Clear survey"]),
    ("Project", "Shot log", @["Import shot log...", "Clear shot log..."]),
    ("View", "Windows", @["Seismic", "Files", "Records", "Map", "Headers", "Jobs", "Messages",
      "Spectrum", "Aux"]),
    ("View", "Grids", @["Shot log", "Imported Survey", "Trace rules", "Reference archive",
      "Missing traces", "Trace quality", "Vibrator QC"]),
    ("View", "Analysis", @["Spectrogram", "Envelope and instantaneous frequency",
      "Cross-correlation", "Vibrator signature", "f-k", "Node orientation",
      "Compare two traces"])]
    ## Submenus with fixed entries in the open file.
  VariableSubmenus* = [("Project", "Recent projects"), ("Project", "Vendor map"),
    ("Window", "Size"), ("Window", "Theme"), ("Window", "Load")]
    ## Submenus whose choices depend on the current lists.
  StationMenu* = @["Move this station", "To the position in this trace's headers",
    "To a position you type...", "Remove the move of this station"]
    ## The Seismic context menu row followed by its choices, before any move.
