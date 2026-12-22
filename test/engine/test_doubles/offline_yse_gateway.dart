import 'package:phi/domain/project/app_settings/speaker_layout.dart';
import 'package:phi/engine/bridge/audio_device_descriptor.dart';
import 'package:phi/engine/bridge/bus_tap.dart';
import 'package:phi/engine/bridge/real_bus_tap.dart';
import 'package:phi/engine/bridge/real_yse_gateway.dart';
import 'package:yse/yse.dart';

/// The real engine on an offline session, for a `PhiEngine` whose sound a test
/// renders and measures. It opens no audio device and, unlike its parent, none
/// of the machine's MIDI inputs. Nothing updates the engine but [render].
class OfflineYseGateway extends RealYseGateway {
  bool _isOpen = false;

  @override
  void initOffline() {
    System.instance.initOffline();
    _isOpen = true;
  }

  @override
  void close() {
    _isOpen = false;
    super.close();
  }

  /// As in the parent, which does not know that the session is open.
  @override
  BusTap get busTap => _offlineTap;
  late final BusTap _offlineTap = RealBusTap(sessionOpen: () => _isOpen);

  @override
  set masterVolume(double value) => Channel.master.volume = value;

  @override
  void startUpdateTimer([
    Duration interval = const Duration(milliseconds: 16),
  ]) {}

  @override
  bool refreshDevices() => false;

  @override
  List<AudioDeviceDescriptor> audioDevices() => const [];

  @override
  AudioDeviceDescriptor? defaultAudioDevice() => null;

  @override
  void openAudioDevice(
    AudioDeviceDescriptor? descriptor, {
    double? rate,
    int? buffer,
    SpeakerLayout layout = SpeakerLayout.auto,
  }) {}

  /// Whether the channel [channelId] has insert effects.
  bool hasInsert(int channelId) => busResolver()(channelId)?.dsp != null;

  /// Renders [blocks] blocks, calling [onBlock] after each.
  void render(int blocks, {void Function()? onBlock}) {
    for (var i = 0; i < blocks; i++) {
      System.instance
        ..renderOffline(1)
        ..update();
      onBlock?.call();
    }
  }
}
