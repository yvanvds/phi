import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_audio_switch.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../domain/patcher/patch_object_types.dart';
import '../../../engine/state/patcher_controller.dart';
import 'gui_value_link.dart';

/// Body for the `~ezdac` and `~ezadc` nodes — the patch's audio switch as a
/// live [PatchAudioSwitch] (issue #624).
///
/// The objects are `~dac` and `~adc` with a GUI value, `on` or `off`: the
/// patcher's one audio switch, which every `~dac`, `~adc`, `~ezdac` and
/// `~ezadc` in the patch turns. A [GuiValueLink] keeps the button on it, so a
/// `stop` sent to any of them, or a click on another button, shows here too.
///
/// The GUI value is read-only: a click sends the **opposite** as a number into
/// inlet 0 ([PatcherController.setControlInt]) — `0` while it shows `on`, `1`
/// while it shows `off` — as the engine reference asks of a host drawing it.
/// Inlet 0 also carries the signal (or, on `~ezadc`, takes the switch
/// messages); the body only draws the button, and the ports come from the
/// engine.
///
/// Like the `.t` toggle it flips optimistically and then sends, so the button
/// never lags the finger; the poll after the write re-reads the object and
/// overrules the guess if the engine disagreed.
class AudioSwitchNodeBody extends StatefulWidget {
  const AudioSwitchNodeBody({
    required this.node,
    required this.controller,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  @override
  State<AudioSwitchNodeBody> createState() => _AudioSwitchNodeBodyState();
}

class _AudioSwitchNodeBodyState extends State<AudioSwitchNodeBody> {
  late final GuiValueLink _gui;
  late bool _on;

  @override
  void initState() {
    super.initState();
    _gui = GuiValueLink(
      node: widget.node,
      controller: widget.controller,
      onInbound: _follow,
    );
    _on = _parse(_gui.value);
  }

  @override
  void didUpdateWidget(AudioSwitchNodeBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _gui.rebind(widget.node);
  }

  @override
  void dispose() {
    _gui.dispose();
    super.dispose();
  }

  void _follow(String raw) {
    final on = _parse(raw);
    if (on == _on) return;
    setState(() => _on = on);
  }

  /// The engine reports `on` or `off`. A patcher starts with its audio on, so
  /// an object that has not reported yet — an empty value — shows on.
  static bool _parse(String raw) => raw.trim() != 'off';

  void _click() {
    final next = !_on;
    setState(() => _on = next);
    widget.controller.setControlInt(
      widget.node.id,
      inlet: 0,
      value: next ? 1 : 0,
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _click,
      child: PatchAudioSwitch(
        on: _on,
        voice: widget.node.voice,
        input: widget.node.type == PatchObjectTypes.dEzadc,
      ),
    );
  }
}
