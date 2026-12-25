## SEG-D and SEG-2 files for the tests of "Reopen with options". Those written with
## `alsoSegy` also hold traces when they are read as SEG-Y, as a file detected wrongly does.

from parseSEG/seg2/headers import initSeg2File, Seg2Trace
from parseSEG/seg2/writer import openSeg2Writer, writeTrace, close
from parseSEG/segd/headers import SegdGeneralHeader1, SegdChannelSetDescriptor
from parseSEG/segd/blocks import encoded

proc addSegyFields(bytes: var string) =
  ## Writes the SEG-Y binary header's interval (2000 us), samples per trace (10) and format
  ## (1) over the samples that lie there, and the same into every SEG-Y trace header.
  const Stride = 240 + 10 * 4
  template put(at: int; value: uint8) =
    bytes[at] = '\0'
    bytes[at + 1] = char(value)
  put(3220, 10)
  put(3224, 1)
  bytes[3216] = '\x07'
  bytes[3217] = '\xD0'
  var trace = 3600
  while trace + Stride <= bytes.len:
    put(trace + 114, 10)
    trace += Stride

proc writeMux*(path: string; alsoSegy = false; lowBits = 0'u8) =
  ## A multiplexed Rev 0 SEG-D file of four channels with 20-bit samples (format 0015),
  ## 2 ms scans. `lowBits` is the low byte of every sample's fraction: files that differ in it
  ## differ in every sample and have the same size.
  let scans = if alsoSegy: 250 else: 8
  let gh = SegdGeneralHeader1(fileNumber: 12, formatCode: 15, year: 85, julianDay: 123,
    baseScanInterval16: 32, unused20: [0'u8, 0, 0x18], recordType: 8, recordLength: 1,
    scanTypesPerRecord: 1, channelSetsPerScanType: 1, skewBlocks: 1)
  let cs = SegdChannelSetDescriptor(scanTypeNumber: 1, channelSetNumber: 1,
    endTime: uint16(scans), channelCount: 4, channelType: 1, gainControl: 3)
  var bytes = @(gh.encoded)
  bytes.add cs.encoded
  bytes.setLen(bytes.len + 32)
  for scan in 0 ..< scans:
    bytes.add [0xFF'u8, 0xFF, 0xFF, 1, byte(scan * 2 shr 8), byte(scan * 2 and 0xFF), 0, 0]
    bytes.add [0'u8, 0, 0x10, lowBits, 0x20, lowBits, 0x30, lowBits, 0x40, lowBits]
  var data = newString(bytes.len)
  for i, b in bytes: data[i] = char(b)
  if alsoSegy: data.addSegyFields
  writeFile(path, data)

proc writeSeg2*(path: string; format: uint8; alsoSegy = false) =
  ## A SEG-2 file of one trace in sample format `format` (3: 20-bit floating point).
  var header = initSeg2File()
  header.traceCount = 1
  var samples = @[0.0, 0.125, -0.25, 0.5]
  if alsoSegy: samples.setLen(1600)
  var writer = openSeg2Writer(path, header)
  writer.writeTrace(Seg2Trace(formatCode: format), samples)
  writer.close()
  if alsoSegy:
    var data = readFile(path)
    data.addSegyFields
    writeFile(path, data)
