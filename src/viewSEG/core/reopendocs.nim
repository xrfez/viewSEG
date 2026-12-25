## Labels, tooltips and values for Reopen with options. The dialog borrows the
## wording from this table. The named `reopenOptions` read adds the current values.
## The option list follows the selected standard and what the last open found in the file.

from std/strutils import removeSuffix
from parseSEG import faMapped, faUnmapped, skSeg2, skSegd, skSegy, skUnknown
from app/reopenchoices import ReopenField, rfTwos, rfDemux
import optiondocs, state
from reads/survey import chosenSignature

type
  ReopenOption* = enum ## A control or choice in one of the Reopen dialog's layouts.
    roStandard
    roDetect
    roSegy
    roSegd
    roSeg2
    roVerify
    roTwos
    roReading
    roAuto
    roMapped
    roUnmapped
    roDemux
    roDatInterval
    roSwap
    roDatAll
    roVibInterval
    roFirstFrame
    roVibAll
    roReopen
    roDefaults
    roCancel
    roDecode
    roSignatureDefaults
    roSignatureCancel

const
  ReopenStandards*: array[StandardChoice, ReopenOption] = [roDetect, roSegy, roSegd, roSeg2]
    ## The standard radio buttons in draw order.
  ReopenAccess*: array[AccessChoice, ReopenOption] = [roAuto, roMapped, roUnmapped]
    ## The reading radio buttons in draw order.
  ReopenDemuxHint* = "the system's temporary folder" ## The hint when the folder box is empty.
  NoReopenFile = "No file is shown"
  ReopenCommand = "command \"" & $ckReopen & "\": reopenPath (the file to open again)"
  HeadingRefused = "A heading: it holds no control"
  CloseRefused = "It closes the dialog; no command does"
  DemuxRefused = "The reopen command refuses a folder for a demultiplexed copy"

  Layouts: array[SignatureKind, seq[ReopenOption]] = [
    @[roStandard, roDetect, roSegy, roSegd, roSeg2, roVerify, roTwos, roReading, roAuto,
      roMapped, roUnmapped, roDemux, roReopen, roDefaults, roCancel],
    @[roDatInterval, roSwap, roDatAll, roDecode, roSignatureDefaults, roSignatureCancel],
    @[roVibInterval, roFirstFrame, roVibAll, roDecode, roSignatureDefaults, roSignatureCancel]]

func intervalTip(kind: SignatureKind; ext: string): string =
  "The file does not state its sample interval: " & $defaultIntervalUs(kind) &
    " us is assumed for a " & ext & ". Type the interval the controller was set to."

func allTip(ext: string): string =
  "For this run only, and while the folder listed stays: every " & ext & " file shown " &
    "from the list opens with these options. Not saved."

const Words: array[ReopenOption, OptionDoc] = block:
  template row(key, name: string; tip = ""): OptionDoc =
    OptionDoc(id: "reopen." & key, label: name, explain: tip)
  [
    roStandard: row("standard", "Standard"),
    roDetect: row("standard.detect", "Detect",
      "Recognise the standard from the file's first bytes (the default)"),
    roSegy: row("standard.seg-y", $scSegy,
      "Read the file as SEG-Y (a textual header, a binary header, then traces), " &
      "whatever its first bytes look like"),
    roSegd: row("standard.seg-d", $scSegd,
      "Read the file as SEG-D (general headers, channel sets, then traces)"),
    roSeg2: row("standard.seg-2", $scSeg2,
      "Read the file as SEG-2 (a file descriptor block, then trace descriptors)"),
    roVerify: row("verify", "Check every trace header",
      "Read every trace header at the open and report those " &
      "that disagree with the binary header. A fixed-length SEG-Y file is otherwise indexed " &
      "from its size and 64 of its headers. Slower on a large file"),
    roTwos: row("twos", "Two's-complement mantissas",
      "Tick this if a 20-bit SEG-D (0015 or 8015) or SEG-2 (format 3) file from a recorder " &
      "that writes two's-complement mantissas shows noise with spikes"),
    roReading: row("reading", "Reading"),
    roAuto: row("access.auto", "Automatic",
      "Choose this for everyday use. viewSEG uses reads for network shares and on " &
      "Windows for drives that can be unplugged or whose type is unknown"),
    roMapped: row("access.mapped", "Through memory (fastest)",
      "Choose this for a local disk that stays connected and a file you will keep in place. " &
      "If its disk goes away, on Windows viewSEG can close without a message when it " &
      "next reads the file. On Linux and macOS, Retry opens the file again"),
    roUnmapped: row("access.unmapped", "By reads (network or USB drive; the file can be replaced)",
      "Choose this for a network share, a USB drive, or a file another program will replace. " &
      "If a read fails, Retry or moving the plot reads again. On Windows, close the file " &
      "before another is renamed over it."),
    roDemux: row("demux", "Folder of a demultiplexed copy",
      "A multiplexed SEG-D file is read from a demultiplexed copy, written here and " &
      "deleted when the file is closed. Empty: " & ReopenDemuxHint),
    roDatInterval: row("interval", "Sample interval (us)", intervalTip(sgDat, ".dat")),
    roSwap: row("swap", "This unit's force channels are wired the other way round",
      "Swaps which force channel is the reaction mass and which the baseplate. The trace " &
      "codes follow, so the Vibrator window's roles follow too. No sign is changed."),
    roDatAll: row("all", "Use these for every .dat file of this listing", allTip(".dat")),
    roVibInterval: row("interval", "Sample interval (us)", intervalTip(sgVib, ".vib")),
    roFirstFrame: row("first-frame", "t = 0 at the first frame",
      "For when the trigger estimated from the reference is wrong: time zero is then the " &
      "first frame of the file, not the trigger."),
    roVibAll: row("all", "Use these for every .vib file of this listing", allTip(".vib")),
    roReopen: row("reopen", "Reopen", "Close the file and open it again with these options"),
    roDefaults: row("defaults", "Defaults",
      "Reset the choices shown for this file. Hidden format-specific choices are kept"),
    roCancel: row("cancel", "Cancel", "Close this box without reopening the file (Escape)"),
    roDecode: row("reopen", "Reopen", "Decode the file again with these options"),
    roSignatureDefaults: row("defaults", "Defaults", "Every option back to its default"),
    roSignatureCancel: row("cancel", "Cancel")]

template reopenWords*(o: ReopenOption): untyped =
  ## The ID, label and tooltip for a control, read in place from the static table.
  Words[o]

func reopenStandardNow*(now: OpenFacts): string =
  ## The Standard section's line about the last open.
  "Read as " & standardName(now.kind) & " now" &
    (if now.choice.standard != scDetect: ", as chosen" else: ", detected") & "."

func reopenReadingNow*(now: OpenFacts): string =
  ## The Reading section's line about the last open.
  case now.access
  of faMapped: "Reading through memory now."
  of faUnmapped: "Using direct reads now."
  else: "Not read now."

func hiddenReopenFields*(standard: StandardChoice; now: OpenFacts;
    twosMantissas: bool): set[ReopenField] =
  ## The format-specific options to hide while `standard` is selected. The last open's facts
  ## decide for the standard it read the file as. The file's format under any other standard
  ## is not known, so every option that standard can have stays shown.
  let selected = if standard == scDetect: now.detected else: kindOf(standard)
  result = {rfTwos, rfDemux}
  if selected == now.kind:
    if twosMantissas: result.excl rfTwos
    if now.demuxed: result.excl rfDemux
  else:
    case selected
    of skSegd: result = {}
    of skSeg2: result.excl rfTwos
    of skSegy, skUnknown: discard

func reopenIntervalText*(us: float64): string =
  ## The initial text of the signature interval box, before any edits.
  ## Nonpositive or NaN values give a blank box. Whole values omit a trailing `.0`.
  if not (us > 0): return ""
  result = $us
  result.removeSuffix(".0")

func onOff(on: bool): string =
  if on: "on" else: "off"

func reopenCommand(o: ReopenOption): (string, string) =
  # The command that sets the control, or the reason it has no command.
  let field = case o
    of roDetect..roSeg2: "openChoice.standard"
    of roVerify: "openChoice.verifyAll"
    of roTwos: "openChoice.twosComplement"
    of roAuto..roUnmapped: "openChoice.access"
    of roDatInterval, roVibInterval: "openChoice.signature.intervalUs"
    of roSwap: "openChoice.signature.swapForces"
    of roFirstFrame: "openChoice.signature.fromFirstFrame"
    of roDatAll, roVibAll: "reopenAll"
    else: ""
  if field.len > 0:
    return ("command \"" & $ckReopen & "\": reopenPath, " & field, "")
  case o
  of roStandard, roReading: result = ("", HeadingRefused)
  of roDemux: result = ("", DemuxRefused)
  of roCancel, roSignatureCancel: result = ("", CloseRefused)
  of roReopen, roDecode: result = (ReopenCommand, "")
  else:
    result = ("command \"" & $ckReopen & "\": reopenPath, with openChoice " &
      "left out (every option at its default)", "")

proc reopenDocs*(choice: OpenChoice; now: OpenFacts; kind: SignatureKind; interval: string;
    all: bool; unavailable = ""; twosMantissas = false): seq[OptionDoc] =
  ## Lists the file kind's controls in draw order. `interval` is the text in its input box.
  ## `twosMantissas`: the last open found a format whose mantissas can be two's complement.
  ## `unavailable` applies to the whole layout.
  let hidden = hiddenReopenFields(choice.standard, now, twosMantissas)
  result = newSeqOfCap[OptionDoc](Layouts[kind].len)
  for o in Layouts[kind]:
    let hiddenRow = (o == roTwos and rfTwos in hidden) or (o == roDemux and rfDemux in hidden)
    if not hiddenRow:
      var doc = reopenWords(o)
      doc.whyNot = unavailable
      doc.available = doc.whyNot.len == 0
      (doc.change, doc.refused) = reopenCommand(o)
      doc.value = case o
        of roStandard: reopenStandardNow(now)
        of roReading: reopenReadingNow(now)
        of roDetect..roSeg2: onOff(ReopenStandards[choice.standard] == o)
        of roAuto..roUnmapped: onOff(ReopenAccess[choice.access] == o)
        of roVerify: onOff(choice.verifyAll)
        of roTwos: onOff(choice.twosComplement)
        of roDemux: choice.demuxDir
        of roDatInterval, roVibInterval: interval
        of roSwap: onOff(choice.signature.swapForces)
        of roFirstFrame: onOff(choice.signature.fromFirstFrame)
        of roDatAll, roVibAll: onOff(all)
        else: ""
      result.add doc

proc reopenDocs*(state: AppState): seq[OptionDoc] =
  ## The options the dialog would start with for the file shown in Seismic.
  let i = state.shownFile(state.findPanel(MainPanel))
  if i < 0:
    return reopenDocs(OpenChoice(), OpenFacts(), sgNone, "", false, NoReopenFile)
  let s = state.sessions[i]
  if s.gathered:
    return reopenDocs(OpenChoice(), OpenFacts(), sgNone, "", false, GatherNoReopen)
  let choice = state.reopenChoiceOf(s.path)
  let kind = s.signature.kind
  let interval = reopenIntervalText(choice.signature.chosenSignature(kind).intervalUs)
  result = reopenDocs(choice, s.facts.opened, kind, interval, false,
    twosMantissas = s.facts.twosMantissas)
