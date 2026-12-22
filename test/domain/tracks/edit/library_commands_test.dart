import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/device_preset.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/edit/library_commands.dart';
import 'package:phi/domain/tracks/preset_tree.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/domain/tracks/track_tree.dart';

import '../track_fixtures.dart';
import 'edit_session.dart';

/// [LibraryCommands] on the clips `intro` and `drums.kick`, `drums.fills.roll`,
/// of which `bass` has the first two, and the presets `lead` and `pad`.
/// [EditSession] checks the undo, the redo and the journal of every edit.
void main() {
  late EditSession edit;
  late LibraryCommands commands;

  setUp(() {
    edit = EditSession((registry) {
      final preset = DevicePreset(InstrumentDevice.synth(const VaSynth()));
      for (final clip in ['intro', 'drums.kick', 'drums.fills.roll']) {
        registry.createEntity(addr('clip.$clip'), payload: {'notes': clip});
      }
      registry
        ..createEntity(addr('preset.lead'), payload: preset)
        ..createEntity(addr('preset.pad'), payload: preset)
        ..createEntity(
          addr('track.bass'),
          payload: Track(
            slots: [
              TrackSlot(id: 's1', clip: addr('clip.intro')),
              TrackSlot(id: 's2', clip: addr('clip.drums.kick')),
            ],
          ),
        );
    });
    commands = LibraryCommands(edit.registry);
  });

  tearDown(() => edit.dispose());

  List<String> clips() => [
    for (final (address, _) in edit.registry.nodesOfKind('clip'))
      address.segments.join('.'),
  ];
  List<String> slots() => [
    for (final slot in TrackTree(
      edit.registry,
    ).trackAt(addr('track.bass'))!.slots)
      '${slot!.clip}',
  ];

  test('a new group gets a number when the name is taken', () {
    edit
      ..run(commands.addClipGroup())
      ..run(commands.addClipGroup());
    expect(clips().skip(5), ['group', 'group_2']);
  });

  test('a rename makes a valid free name, and the slots follow', () {
    edit.run(commands.rename(addr('clip.intro'), 'My Verse'));
    expect(slots(), ['clip.my_verse', 'clip.drums.kick']);
    edit.run(commands.rename(addr('clip.my_verse'), 'Drums'));
    expect(slots().first, 'clip.drums_2');

    edit.run(commands.rename(addr('clip.drums'), 'beats'));
    expect(slots().last, 'clip.beats.kick');

    edit.run(commands.rename(addr('preset.pad'), 'lead'));
    expect(
      [for (final (address, _) in PresetTree(edit.registry).all) '$address'],
      ['preset.lead', 'preset.lead_2'],
    );

    expect(commands.rename(addr('preset.lead'), ' '), isNull);
    expect(commands.rename(addr('preset.lead'), 'Lead'), isNull);
    expect(commands.rename(addr('preset.gone'), 'x'), isNull);
  });

  test('a clip or a group moves into a group and out again', () {
    final drums = addr('clip.drums');
    edit.run(commands.move(addr('clip.intro'), drums));
    expect(slots().first, 'clip.drums.intro');
    edit.run(commands.rename(addr('clip.drums.kick'), 'fills_2'));
    edit.run(commands.move(addr('clip.drums.fills'), null));
    edit.run(commands.rename(addr('clip.fills'), 'fills_2'));
    edit.run(commands.move(addr('clip.drums.fills_2'), null));
    expect(clips(), [
      'drums',
      'drums.intro',
      'fills_2',
      'fills_2.roll',
      'fills_2_2',
    ]);
    expect(slots().last, 'clip.fills_2_2');
  });

  test('a move that changes nothing or cannot be made is null', () {
    final drums = addr('clip.drums');
    expect(commands.move(addr('clip.intro'), null), isNull);
    expect(commands.move(addr('clip.drums.kick'), drums), isNull);
    expect(commands.move(drums, drums), isNull);
    expect(commands.move(drums, addr('clip.drums.fills')), isNull);
    expect(commands.move(drums, addr('clip.intro')), isNull);
    expect(commands.move(addr('clip.gone'), drums), isNull);
  });

  test('a delete takes a clip, a preset or a whole group', () {
    edit
      ..run(commands.delete(addr('clip.intro')))
      ..run(commands.delete(addr('preset.pad')))
      ..run(commands.delete(addr('clip.drums')));
    expect(clips(), isEmpty);
    expect(slots(), ['clip.intro', 'clip.drums.kick']);
    expect(PresetTree(edit.registry).all.single.$1, addr('preset.lead'));
    expect(commands.delete(addr('clip.gone')), isNull);
  });
}
