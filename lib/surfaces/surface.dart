import 'package:flutter/widgets.dart';

/// Marker interface for the performer surfaces. Each concrete surface (Scene,
/// Patcher, Code, State, MIDI, Racks, Mix, Tracks) implements this so the
/// workstation chrome can swap them generically.
abstract class Surface extends StatelessWidget {
  const Surface({super.key});
}
