import 'package:flutter/foundation.dart';

import '../../../domain/midi/smf/smf_exception.dart';
import '../../../domain/midi/smf/smf_writer.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/edit/slot_cell.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../../midi/midi_file_io.dart';

/// Brings MIDI files into slots, and saves clips as MIDI files.
class ClipFiles {
  const ClipFiles({required this.controller, required this.io, this.onNotice});

  final TracksController controller;
  final MidiFileIo io;

  /// Tells the user that a file could not be imported.
  final ValueChanged<String>? onNotice;

  /// Lets the user pick a file for [cell].
  Future<void> pickInto(SlotCell cell) async {
    final picked = await io.openSmf();
    if (picked != null) importInto(cell, picked.bytes, picked.name);
  }

  /// Makes a new clip of the file [bytes], called [name], in [cell].
  void importInto(SlotCell cell, Uint8List bytes, String name) {
    try {
      controller.importClip(cell, bytes, fileName: name);
    } on SmfFormatException catch (e) {
      onNotice?.call('Could not import $name: ${e.message}');
    }
  }

  /// Lets the user save the notes of [clip] as they were written, without what a
  /// slot or a track makes of them.
  Future<void> export(EntityAddress clip) async {
    final source = controller.clipAt(clip);
    if (source == null) return;
    await io.saveSmf(
      '${clip.name}.mid',
      const SmfWriter().write(source, name: clip.name),
    );
  }
}
