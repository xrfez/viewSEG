## Labels in drawing order for the menu walk and for checking paths in prose.
## User files, saved layouts and other variable entries have no fixed label.

const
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
    ("View", @["Windows", "Seismic", "Files", "Records", "Map", "Headers", "Jobs", "Messages",
      "Spectrum", "Aux", "Missing traces", "Trace quality", "Vibrator QC", "Output",
      "Shot log", "Trace rules", "Imported Survey",
      "Only traces in the template"]),
    ("Analysis", @["New plot", "Compare two traces", "First-break overlay",
      "References", "Reference archive..."]),
    ("Reports", @["Missing traces...", "Trace quality", "Vibrator QC of a folder"]),
    ("Tools", @["Reload vendor maps", "Leap seconds...", "Export messages...",
      "Agent control"]),
    ("Window", @["Reset the windows", "Bring all windows onto this screen",
      "Layouts", "Plot and map", "Side by side", "Wide plot", "Load",
      "Save layout as...", "Import layout...", "Export layout...", "Theme", "Light / dark",
      "Draw less often when idle", "Icon in the tray",
      "Minimize to the tray"]),
    ("Help", @["Keyboard shortcuts", "About viewSEG"])]
    ## The bar titles and their rows, including the shipped layout presets.
  Submenus* = [
    ("File", "Open recent", @["Clear the list"]),
    ("Project", "Database", @["Backup", "Import", "Project databases..."]),
    ("Project", "Survey", @["Import survey...", "Clear survey"]),
    ("Project", "Shot log", @["Import shot log...", "Clear shot log..."]),
    ("Analysis", "New plot", @["Spectrogram", "Envelope and instantaneous phase",
      "Phase spectrum", "Cross-correlation", "Vibrator signature", "f-k", "Node orientation"])]
    ## Submenus with fixed entries in the open file.
  VariableSubmenus* = [("Project", "Recent projects"), ("Project", "Vendor map"),
    ("Window", "Theme"), ("Window", "Load")]
    ## Submenus whose choices depend on the current lists.
  StationMenu* = @["Move this station", "To the position in this trace's headers",
    "To a position you type...", "Remove the move of this station"]
    ## The Seismic context menu row followed by its choices, before any move.
