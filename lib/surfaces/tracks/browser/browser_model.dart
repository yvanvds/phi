import 'package:flutter/widgets.dart';

import '../../../domain/project/entity_address.dart';

/// What the browser of the Tracks surface shows: the text to search for, which
/// headings are closed, and what is being renamed. It outlives closing the browser.
class BrowserModel extends ChangeNotifier {
  BrowserModel() {
    search.addListener(notifyListeners);
  }

  static const String clips = 'CLIPS';
  static const String devices = 'DEVICES';
  static const String midiEffects = 'MIDI EFFECTS';
  static const String instruments = 'INSTRUMENTS';
  static const String audioEffects = 'AUDIO EFFECTS';
  static const String presets = 'PRESETS';
  static const String patches = 'PATCHES';

  final TextEditingController search = TextEditingController();

  /// The headings, by title, and the groups of clips, by address.
  final Set<Object> _closed = {midiEffects, instruments, audioEffects};

  EntityAddress? _renaming;

  bool get isSearching => search.text.trim().isNotEmpty;

  /// Whether [name] has the text to search for in it.
  bool matches(String name) =>
      name.toLowerCase().contains(search.text.trim().toLowerCase());

  /// Whether what is under [heading] shows. A search looks everywhere.
  bool isOpen(Object heading) => isSearching || !_closed.contains(heading);

  void toggle(Object heading) {
    if (!_closed.remove(heading)) _closed.add(heading);
    notifyListeners();
  }

  /// The clip, group or preset whose name is being edited, or `null`.
  EntityAddress? get renaming => _renaming;

  set renaming(EntityAddress? address) {
    if (address == _renaming) return;
    _renaming = address;
    notifyListeners();
  }

  /// Shows [address], new under [heading], and lets the user give it a name.
  void nameNew(EntityAddress address, {required String heading}) {
    _closed.remove(heading);
    search.clear();
    renaming = address;
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }
}
