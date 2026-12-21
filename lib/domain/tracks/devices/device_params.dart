import '../../fx/fx_kind.dart';
import '../../fx/fx_param_spec.dart';
import '../../midi/transform_param.dart';
import '../../synth/adsr_envelope.dart';
import '../../synth/fm_synth.dart';
import '../../synth/synth_definition.dart';
import '../../synth/va_oscillator.dart';
import '../../synth/va_synth.dart';
import 'device_names.dart';
import 'device_param.dart';
import 'effect_device.dart';
import 'instrument_device.dart';
import 'midi_transform_device.dart';
import 'track_device.dart';

/// The parameters live code finds on a device (design `docs/design/tracks.md`
/// §10): the numbers in its editor, and `active`, its on/off switch as 0 or 1.
///
/// Choices such as a waveform or a scale are not numbers and are left out. So are
/// a synth's voice count and an external channel, which cannot change without a
/// gap in the sound, and the operators of an FM synth.
abstract final class DeviceParams {
  static List<DeviceParam> of(TrackDevice device) => [
    DeviceParam(
      name: 'active',
      value: device.active ? 1 : 0,
      apply: (value) => device.copyWith(active: value != 0),
    ),
    ...switch (device) {
      final EffectDevice effect => _effect(effect),
      final InstrumentDevice instrument => _instrument(instrument),
      final MidiTransformDevice midi => _midi(midi),
      _ => const [],
    },
  ];

  /// The names and values of [of].
  static Map<String, double> valuesOf(TrackDevice device) => {
    for (final param in of(device)) param.name: param.value,
  };

  /// The parameter of [device] called [name], or `null`.
  static DeviceParam? named(TrackDevice device, String name) =>
      of(device).where((param) => param.name == name).firstOrNull;

  // Audio effects --------------------------------------------------------------

  static const FxParamSpec _impact = FxParamSpec(
    name: 'impact',
    label: 'impact',
    min: 0,
    max: 1,
    defaultValue: 1,
  );

  static List<DeviceParam> _effect(EffectDevice device) {
    final fx = device.fx;
    return [
      for (final spec in [_impact, ...fxParamsFor(fx.kind)])
        DeviceParam(
          name: _effectName(fx.kind, spec.name),
          value: fx.params[spec.name] ?? spec.defaultValue,
          min: spec.min,
          max: spec.max,
          apply: (value) => device.withFx(fx.withParam(spec.name, value)),
        ),
    ];
  }

  /// A filter's frequency is its cutoff, as on the VA synth.
  static String _effectName(FxKind kind, String key) => switch (kind) {
    FxKind.lowpass ||
    FxKind.highpass ||
    FxKind.bandpass when key == 'frequency' => 'cutoff',
    _ => DeviceNames.fromKind(key),
  };

  // Instruments ----------------------------------------------------------------

  static List<DeviceParam> _instrument(InstrumentDevice device) {
    DeviceParam param(
      String name,
      double value,
      double min,
      double max,
      SynthDefinition Function(double value) change,
    ) => DeviceParam(
      name: name,
      value: value,
      min: min,
      max: max,
      apply: (value) => device.withSynth(change(value)),
    );
    return switch (device.synth) {
      final VaSynth va => _va(va, param),
      final FmSynth fm => [
        param(
          'algorithm',
          (fm.algorithm ?? 0).toDouble(),
          0,
          31,
          (v) => fm.copyWith(algorithm: v.round()),
        ),
        param(
          'feedback',
          (fm.feedback ?? 0).toDouble(),
          0,
          7,
          (v) => fm.copyWith(feedback: v.round()),
        ),
        param(
          'transpose',
          (fm.transpose ?? 0).toDouble(),
          -24,
          24,
          (v) => fm.copyWith(transpose: v.round()),
        ),
      ],
      _ => const [],
    };
  }

  static List<DeviceParam> _va(VaSynth va, _SynthParam param) {
    final filter = va.filter;
    final lfo = va.lfo;
    return [
      param(
        'cutoff',
        filter.cutoff,
        20,
        20000,
        (v) => va.copyWith(filter: filter.copyWith(cutoff: v)),
      ),
      param(
        'resonance',
        filter.resonance,
        0,
        1,
        (v) => va.copyWith(filter: filter.copyWith(resonance: v)),
      ),
      param(
        'key_tracking',
        filter.keyTracking,
        0,
        1,
        (v) => va.copyWith(filter: filter.copyWith(keyTracking: v)),
      ),
      param(
        'env_amount',
        filter.envAmount,
        -4,
        4,
        (v) => va.copyWith(filter: filter.copyWith(envAmount: v)),
      ),
      param(
        'vel_amount',
        filter.velAmount,
        -4,
        4,
        (v) => va.copyWith(filter: filter.copyWith(velAmount: v)),
      ),
      ..._envelope(
        '',
        va.ampEnvelope,
        (e) => va.copyWith(ampEnvelope: e),
        param,
      ),
      param(
        'amp_vel_amount',
        va.ampVelAmount,
        0,
        1,
        (v) => va.copyWith(ampVelAmount: v),
      ),
      ..._envelope(
        'filter_',
        va.filterEnvelope,
        (e) => va.copyWith(filterEnvelope: e),
        param,
      ),
      param(
        'lfo_rate',
        lfo.rate,
        0,
        20,
        (v) => va.copyWith(lfo: lfo.copyWith(rate: v)),
      ),
      param(
        'lfo_to_pitch',
        lfo.toPitch,
        -24,
        24,
        (v) => va.copyWith(lfo: lfo.copyWith(toPitch: v)),
      ),
      param(
        'lfo_to_cutoff',
        lfo.toCutoff,
        -4,
        4,
        (v) => va.copyWith(lfo: lfo.copyWith(toCutoff: v)),
      ),
      param(
        'lfo_to_wavetable',
        lfo.toWavetable,
        0,
        1,
        (v) => va.copyWith(lfo: lfo.copyWith(toWavetable: v)),
      ),
      param(
        'wavetable_position',
        va.wavetablePosition,
        0,
        1,
        (v) => va.copyWith(wavetablePosition: v),
      ),
      param('gain', va.gain, 0, 1, (v) => va.copyWith(gain: v)),
      for (final (index, osc) in va.oscillators.indexed) ...[
        param(
          'osc${index + 1}_detune',
          osc.detune,
          -24,
          24,
          (v) => _withOscillator(va, index, osc.copyWith(detune: v)),
        ),
        param(
          'osc${index + 1}_level',
          osc.level,
          0,
          1,
          (v) => _withOscillator(va, index, osc.copyWith(level: v)),
        ),
        param(
          'osc${index + 1}_pulse_width',
          osc.pulseWidth,
          0,
          1,
          (v) => _withOscillator(va, index, osc.copyWith(pulseWidth: v)),
        ),
      ],
    ];
  }

  static List<DeviceParam> _envelope(
    String prefix,
    AdsrEnvelope envelope,
    VaSynth Function(AdsrEnvelope envelope) change,
    _SynthParam param,
  ) => [
    param(
      '${prefix}attack',
      envelope.attack,
      0,
      4,
      (v) => change(envelope.copyWith(attack: v)),
    ),
    param(
      '${prefix}decay',
      envelope.decay,
      0,
      4,
      (v) => change(envelope.copyWith(decay: v)),
    ),
    param(
      '${prefix}sustain',
      envelope.sustain,
      0,
      1,
      (v) => change(envelope.copyWith(sustain: v)),
    ),
    param(
      '${prefix}release',
      envelope.release,
      0,
      4,
      (v) => change(envelope.copyWith(release: v)),
    ),
  ];

  static VaSynth _withOscillator(VaSynth va, int index, VaOscillator osc) =>
      va.copyWith(oscillators: [...va.oscillators]..[index] = osc);

  // MIDI effects ---------------------------------------------------------------

  static List<DeviceParam> _midi(MidiTransformDevice device) {
    final transform = device.transform;
    return [
      for (final param in transform.params)
        switch (param) {
          IntParam(:final value, :final min, :final max) => DeviceParam(
            name: _midiName(param),
            value: value.toDouble(),
            min: min?.toDouble(),
            max: max?.toDouble(),
            apply: (value) => device.withTransform(
              transform.withParam(param.name, value.round()),
            ),
          ),
          DoubleParam(:final value, :final min, :final max) => DeviceParam(
            name: _midiName(param),
            value: value,
            min: min,
            max: max,
            apply: (value) =>
                device.withTransform(transform.withParam(param.name, value)),
          ),
        },
    ];
  }

  /// `time ±` as `time`.
  static String _midiName(TransformParam param) => param.name
      .replaceAll(RegExp('[^a-z0-9]+'), ' ')
      .trim()
      .replaceAll(' ', '_');
}

/// Makes the parameter of one synth setting.
typedef _SynthParam = DeviceParam Function(
  String name,
  double value,
  double min,
  double max,
  SynthDefinition Function(double value) change,
);
