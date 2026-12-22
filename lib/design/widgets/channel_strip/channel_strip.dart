import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../gestures/phi_drag_devices.dart';
import '../../listenable/stepped_listenable.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_radii.dart';
import '../../tokens/phi_spacing.dart';
import '../../tokens/phi_type.dart';
import '../fader/fader_semantics.dart';
import '../inline_editable_text/inline_editable_text.dart';
import 'fader_meter_painter.dart';
import 'level_readout.dart';
import 'output_meters.dart';

/// Single mixer channel strip — voice-swatch dot, name, fader with an
/// overlaid peak meter, mute/solo buttons, and a numeric readout.
///
/// Stateless. The strip is a presentation: callers feed it the current
/// volume / mute / solo and receive callbacks to mutate them.
///
/// The levels move all the time, so the strip listens to them itself. A new level
/// is painted: it does not build or lay out the strip again, and does not update
/// the semantics tree (issue #748).
///
/// `isMaster` flips the strip to its accent treatment (voice-coloured
/// border with a soft halo) and hides the mute/solo buttons — the master
/// has nothing to mute against.
///
/// When [onRename] is wired the header name becomes inline-editable (tap to
/// edit, commit on Enter/blur); when [onRemove] is wired a compact remove
/// control appears in the header. Both are left null on the master strip — it
/// is neither renamed nor removed.
class ChannelStrip extends StatelessWidget {
  const ChannelStrip({
    required this.name,
    required this.volume,
    required this.peak,
    required this.muted,
    required this.soloed,
    required this.voiceColor,
    required this.voiceGlow,
    required this.onVolumeChanged,
    this.onVolumeChangeStart,
    this.onVolumeChangeEnd,
    this.onVolumeChangeCancel,
    this.onMuteToggle,
    this.onSoloToggle,
    this.armed = false,
    this.onArmToggle,
    this.onRename,
    this.onRemove,
    this.removeKey,
    this.dragHandle,
    this.isMaster = false,
    this.showHeader = true,
    this.soloable = true,
    this.outputPeaks,
    super.key,
  });

  /// Channel name shown in the header row.
  final String name;

  /// User-set volume in `[0.0, 1.0]`.
  final double volume;

  /// The post-volume peak in `[0.0, 1.0+]`.
  final ValueListenable<double> peak;

  final bool muted;
  final bool soloed;

  /// Saturated swatch for the voice dot, fader fill and master glow.
  final Color voiceColor;

  /// Soft halo variant used for the master strip's outer glow.
  final Color voiceGlow;

  /// Whether this is the master strip — gets the accent border and hides
  /// the mute/solo buttons.
  final bool isMaster;

  /// Whether the strip has its own name row. The Tracks surface leaves it out:
  /// there the name is at the top of the column.
  final bool showHeader;

  /// Whether the strip offers a **solo** button. Returns are exempt from solo
  /// (design `docs/design/mix.md` §5, §10 decision 3), so a return strip passes
  /// `false` to render only the mute control. Ignored on the master, which shows
  /// neither button. Defaults to `true` for ordinary channels and group buses.
  final bool soloable;

  final ValueChanged<double> onVolumeChanged;

  /// Fired when a fader interaction begins (drag start or a click-to-set). The
  /// mix surface uses it to open a gesture the engine coalesces, so a drag emits
  /// one persisted command instead of one per tick. Optional — a strip without
  /// coalescing (a plain widget test) leaves it null.
  final VoidCallback? onVolumeChangeStart;

  /// Fired when a fader interaction ends (drag end/cancel or the tap releasing),
  /// closing the coalesced gesture so the engine flushes one command. Optional.
  final VoidCallback? onVolumeChangeEnd;

  /// Fired when a press on the fader turns out to be something else, such as a
  /// sideways swipe, after [onVolumeChanged] already reported a value. A drag of
  /// the fader itself also starts with this, before its [onVolumeChangeStart].
  /// Optional.
  final VoidCallback? onVolumeChangeCancel;

  final VoidCallback? onMuteToggle;
  final VoidCallback? onSoloToggle;

  /// Whether the strip plays from the MIDI input.
  final bool armed;

  /// Called for a press on the arm button. Without it there is no such button.
  final VoidCallback? onArmToggle;

  /// Fired with the edited name when the performer renames the strip inline.
  /// When null the header name is a plain, non-editable label (the master
  /// strip, or a plain widget test).
  final ValueChanged<String>? onRename;

  /// Fired when the performer triggers the header remove control. When null no
  /// remove control is shown (the master strip is never removed).
  final VoidCallback? onRemove;

  /// Optional key for the header remove control, overriding the shared
  /// [removeButtonKey] default. A rack shows several strips at once — each with
  /// its own remove control under the same default key — so a caller that needs
  /// to target one specific strip's control (a return, to open the delete-impact
  /// dialog) passes a distinct key here. Ignored when [onRemove] is null.
  final Key? removeKey;

  /// The post-fader peak of each speaker output — the master strip's layout-aware
  /// meter (design `docs/design/mix.md` §6): stereo renders two bars, 5.1 renders
  /// six. Null (the default) on ordinary strips, which keep their single overlaid
  /// peak meter. Each bar is keyed by [outputMeterKey] so tests can assert the count
  /// derived from the live output count.
  final ValueListenable<List<double>>? outputPeaks;

  /// An optional drag affordance placed at the start of the header row (before
  /// the voice dot) — the Mix surface fills it with a `Draggable` grip so a strip
  /// can be dragged into / out of a group or reordered (design §7). Left null on
  /// the master, group buses, and plain widget tests, which are not draggable.
  final Widget? dragHandle;

  static const double width = 86;
  static const double _faderHeight = 160;
  static const double _faderTrackWidth = 14;
  static const double _faderThumbOverhang = 4;
  static const double _faderThumbHeight = 12;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(PhiSpacing.s2),
      decoration: BoxDecoration(
        color: PhiColors.bg1,
        border: Border.all(color: isMaster ? voiceGlow : PhiColors.line1),
        borderRadius: PhiRadii.all1,
        boxShadow: isMaster
            ? [BoxShadow(color: voiceGlow, blurRadius: 16)]
            : null,
      ),
      // When the strip is docked in a pane shorter than its natural height
      // (issue #287), the fader — the tallest, most elastic element — yields
      // its height so the header, readout and mute/solo controls stay visible
      // rather than the Column asserting a `RenderFlex overflowed`. With
      // unbounded height (the isolated widget host) the fader keeps its full
      // `_faderHeight`, so nothing changes when there is room to spare.
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fader = FaderSemantics(
            label: '$name volume',
            value: volume,
            onStep: _setVolume,
            child: _faderWithMeter(),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showHeader) ...[
                _header(),
                const SizedBox(height: PhiSpacing.s2),
              ],
              // `Flexible` only lays out with a bounded height; under unbounded
              // constraints a flex child would assert, so keep the fader rigid
              // there and let it flex only when the pane actually constrains it.
              if (constraints.maxHeight.isFinite)
                Flexible(child: fader)
              else
                fader,
              const SizedBox(height: PhiSpacing.s2),
              _readout(),
              if (outputPeaks case final peaks?) OutputMeters(peaks: peaks),
              if (!isMaster) ...[
                const SizedBox(height: PhiSpacing.s2),
                _muteSoloButtons(),
              ],
            ],
          );
        },
      ),
    );
  }

  /// On the arm button.
  static const Key armButtonKey = Key('ChannelStrip.armButton');

  /// Key on the header's remove control — exposed so widget tests can trigger
  /// removal without depending on the glyph or layout.
  static const Key removeButtonKey = Key('ChannelStrip.removeButton');

  /// Key on the [index]th per-output meter bar (design §6) — exposed so widget
  /// tests can assert the bar count the strip derived from the live output count
  /// (two on stereo, six on 5.1) without depending on layout offsets.
  static Key outputMeterKey(int index) => OutputMeters.keyFor(index);

  Widget _header() {
    return Row(
      children: [
        if (dragHandle != null) ...[
          dragHandle!,
          const SizedBox(width: PhiSpacing.s1),
        ],
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: voiceColor,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: voiceGlow, blurRadius: 4)],
          ),
        ),
        const SizedBox(width: PhiSpacing.s1),
        Expanded(child: _name()),
        if (onRemove != null) ...[
          const SizedBox(width: PhiSpacing.s1),
          _RemoveButton(
            onPressed: onRemove!,
            buttonKey: removeKey ?? removeButtonKey,
          ),
        ],
      ],
    );
  }

  Widget _name() {
    final style = PhiType.monoS().copyWith(
      color: muted ? PhiColors.fg3 : PhiColors.fg0,
    );
    final rename = onRename;
    if (rename != null) {
      return InlineEditableText(
        value: name,
        onChanged: rename,
        style: style,
        maxWidth: width,
        overflow: TextOverflow.ellipsis,
      );
    }
    return Text(name, overflow: TextOverflow.ellipsis, style: style);
  }

  /// Key on the fader's hit-area — exposed so widget tests can locate the
  /// fader without depending on layout offsets.
  static const Key faderHitAreaKey = Key('ChannelStrip.faderHitArea');

  /// Sets the volume as one edit, like a click on the fader.
  void _setVolume(double volume) {
    onVolumeChangeStart?.call();
    onVolumeChanged(volume);
    onVolumeChangeEnd?.call();
  }

  Widget _faderWithMeter() {
    final clampedVolume = volume.clamp(0.0, 1.0);
    // Read the height actually granted (capped at `_faderHeight`, so the fader
    // never grows past its design size in a tall pane) and drive the fader
    // geometry — thumb, peak fill and the y→value mapping — from it, so a
    // shrunk fader (issue #287) stays internally consistent.
    return LayoutBuilder(
      builder: (context, constraints) {
        final faderHeight = constraints.maxHeight.isFinite
            ? math.min(constraints.maxHeight, _faderHeight)
            : _faderHeight;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          supportedDevices: PhiDragDevices.editing,
          // A fader interaction opens a coalescing gesture on pointer-down and
          // closes it when the interaction ends, so the engine journals one
          // command per drag rather than one per tick. A click-to-set uses the
          // tap recognizer (down → up); a drag uses the vertical-drag
          // recognizer (start → end). The two are disjoint here, so each
          // interaction fires exactly one start / end pair.
          // (`onVerticalDragCancel` is intentionally unwired: it fires whenever
          // the drag recognizer merely loses the arena to a tap, so it is not a
          // reliable "gesture ended" signal — a started drag always ends via
          // `onVerticalDragEnd`, and any stray unclosed gesture self-heals on
          // the next `begin`.)
          onTapDown: (d) {
            onVolumeChangeStart?.call();
            onVolumeChanged(_yToValue(d.localPosition.dy, faderHeight));
          },
          onTapUp: (_) => onVolumeChangeEnd?.call(),
          onTapCancel: onVolumeChangeCancel,
          onVerticalDragStart: (d) {
            onVolumeChangeStart?.call();
            onVolumeChanged(_yToValue(d.localPosition.dy, faderHeight));
          },
          onVerticalDragUpdate: (d) =>
              onVolumeChanged(_yToValue(d.localPosition.dy, faderHeight)),
          onVerticalDragEnd: (_) => onVolumeChangeEnd?.call(),
          child: SizedBox(
            key: faderHitAreaKey,
            height: faderHeight,
            child: Center(
              child: SizedBox(
                width: _faderTrackWidth + _faderThumbOverhang * 2,
                height: faderHeight,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    _trackBackground(),
                    if (!muted) _meter(context, faderHeight),
                    _thumb(clampedVolume, faderHeight),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _trackBackground() {
    return Container(
      width: _faderTrackWidth,
      decoration: BoxDecoration(
        color: PhiColors.bg0,
        border: Border.all(color: PhiColors.line1),
        borderRadius: PhiRadii.all1,
      ),
    );
  }

  Widget _meter(BuildContext context, double faderHeight) {
    double level() => peak.value.clamp(0.0, 1.0);
    final pixels = faderHeight * MediaQuery.devicePixelRatioOf(context);
    return Positioned(
      left: _faderThumbOverhang + 1,
      right: _faderThumbOverhang + 1,
      top: 1,
      bottom: 1,
      child: CustomPaint(
        painter: FaderMeterPainter(
          level: level,
          repaint: Visibility.of(context)
              ? SteppedListenable(peak, () => (level() * pixels).round())
              : null,
        ),
      ),
    );
  }

  Widget _thumb(double volume, double faderHeight) {
    final thumbBottom = faderHeight * volume - _faderThumbHeight / 2;
    // A fader squeezed shorter than the thumb (a very small dock pane) has no
    // travel: pin the thumb at the bottom rather than passing an inverted
    // `clamp` range, which would throw.
    final maxBottom = math.max(0.0, faderHeight - _faderThumbHeight);
    return Positioned(
      left: 0,
      right: 0,
      bottom: thumbBottom.clamp(0.0, maxBottom),
      height: _faderThumbHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: PhiColors.bg3,
          border: Border.all(
            color: isMaster ? PhiColors.lineHot : PhiColors.line2,
          ),
          borderRadius: PhiRadii.all1,
          boxShadow: isMaster
              ? [BoxShadow(color: voiceGlow, blurRadius: 8)]
              : null,
        ),
      ),
    );
  }

  Widget _readout() {
    if (muted) {
      return Text(
        'muted',
        textAlign: TextAlign.center,
        style: PhiType.monoS().copyWith(color: PhiColors.fg3),
      );
    }
    return LevelReadout(peak: peak);
  }

  Widget _muteSoloButtons() {
    return Row(
      children: [
        Expanded(
          child: _StripButton(
            label: 'M',
            active: muted,
            activeColor: PhiColors.hot,
            onPressed: onMuteToggle,
          ),
        ),
        if (soloable) ...[
          const SizedBox(width: PhiSpacing.s0),
          Expanded(
            child: _StripButton(
              label: 'S',
              active: soloed,
              activeColor: PhiColors.voice3,
              onPressed: onSoloToggle,
            ),
          ),
        ],
        if (onArmToggle != null) ...[
          const SizedBox(width: PhiSpacing.s0),
          Expanded(
            child: Tooltip(
              message: armed ? 'Disarm' : 'Arm: play from MIDI input',
              waitDuration: const Duration(milliseconds: 600),
              child: _StripButton(
                key: armButtonKey,
                label: '●',
                active: armed,
                activeColor: PhiColors.hot,
                onPressed: onArmToggle,
              ),
            ),
          ),
        ],
      ],
    );
  }

  double _yToValue(double localY, double faderHeight) {
    if (faderHeight <= 0) return volume.clamp(0.0, 1.0);
    final clamped = localY.clamp(0.0, faderHeight);
    return 1.0 - (clamped / faderHeight);
  }
}

class _StripButton extends StatelessWidget {
  const _StripButton({
    required this.label,
    required this.active,
    required this.activeColor,
    required this.onPressed,
    super.key,
  });

  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Container(
          height: 18,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? PhiColors.bg3 : PhiColors.bg0,
            border: Border.all(color: active ? activeColor : PhiColors.line1),
            borderRadius: PhiRadii.all1,
            boxShadow: active
                ? [
                    BoxShadow(
                      color: activeColor.withValues(alpha: 0.4),
                      blurRadius: 6,
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: PhiType.monoS().copyWith(
              color: active ? activeColor : PhiColors.fg2,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact header affordance to remove a user strip — a small `×` box that
/// mirrors the mix header's `+` add control.
class _RemoveButton extends StatelessWidget {
  const _RemoveButton({required this.onPressed, required this.buttonKey});

  final VoidCallback onPressed;
  final Key buttonKey;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Container(
          key: buttonKey,
          width: 16,
          height: 16,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: PhiColors.bg0,
            border: Border.all(color: PhiColors.line1),
            borderRadius: PhiRadii.all1,
          ),
          child: Text(
            '×',
            style: PhiType.monoS().copyWith(color: PhiColors.fg2, height: 1),
          ),
        ),
      ),
    );
  }
}
