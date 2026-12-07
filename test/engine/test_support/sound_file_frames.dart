import 'dart:io';
import 'dart:typed_data';

/// The frames per channel of the sound file [file] once the engine has
/// finished writing it; `null` while it is missing, still being written or
/// not a WAV or FLAC file.
///
/// The condition to wait on after a patch writes a sound file (a `~buffer`'s
/// `write`, an `~sfrecord` recording), as `fileHolds` is for text (#610): the
/// file exists, and is truncated, before its samples are in it, and libsndfile
/// fills in the sizes in its header only when it closes the file. So a WAV is
/// done when its RIFF header counts every byte after it and its `data` chunk
/// is all there, and a FLAC when its STREAMINFO block counts its frames. A
/// read the OS refuses while the engine still has the file open counts as not
/// yet.
int? soundFileFrames(File file) {
  final Uint8List bytes;
  try {
    if (!file.existsSync()) return null;
    bytes = file.readAsBytesSync();
  } on FileSystemException {
    return null;
  }
  if (bytes.length < 12) return null;
  final data = ByteData.sublistView(bytes);
  String tag(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));
  if (tag(0) == 'fLaC') {
    // STREAMINFO: 18 bytes in, 20 bits of rate, 3 of channels, 5 of bits per
    // sample, then 36 bits of frames.
    if (bytes.length < 26) return null;
    final frames =
        ((data.getUint8(21) & 0x0f) << 32) | data.getUint32(22, Endian.big);
    return frames > 0 ? frames : null;
  }
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
  if (data.getUint32(4, Endian.little) != bytes.length - 8) return null;
  int? blockAlign;
  var at = 12;
  while (at + 8 <= bytes.length) {
    final size = data.getUint32(at + 4, Endian.little);
    if (tag(at) == 'fmt ' && at + 22 <= bytes.length) {
      blockAlign = data.getUint16(at + 20, Endian.little);
    } else if (tag(at) == 'data') {
      if (blockAlign == null || blockAlign == 0) return null;
      if (at + 8 + size > bytes.length) return null;
      return size ~/ blockAlign;
    }
    at += 8 + size + (size & 1);
  }
  return null;
}
