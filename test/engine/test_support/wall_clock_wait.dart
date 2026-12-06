import 'dart:async';
import 'dart:io';

/// How long a test waits for engine work that runs in wall-clock time — a
/// sound joining the mix, a buffer message on the worker thread, a file read
/// — before it gives up (#604).
///
/// Generous on purpose: the wait ends as soon as the work is done, so the
/// deadline only matters when the machine is loaded (a parallel
/// `flutter test`, other jobs, a slow CI runner). A count of loop iterations
/// is no deadline: how much real time it buys depends on the machine, and on
/// a loaded one it runs out before a starved worker thread is done.
const wallClockDeadline = Duration(seconds: 20);

/// Runs [step] and then pauses for [pause], over and over, until [done] holds
/// or [deadline] of wall-clock time has passed. [done] is checked before each
/// step, so a wait that is already over costs nothing.
///
/// Returns without failing: the caller asserts on [done] with its own reason.
void waitUntil(
  bool Function() done, {
  void Function()? step,
  Duration pause = const Duration(milliseconds: 1),
  Duration deadline = wallClockDeadline,
}) {
  final clock = Stopwatch()..start();
  while (!done() && clock.elapsed < deadline) {
    step?.call();
    sleep(pause);
  }
}

/// [waitUntil] with the event loop running during each pause: for a wait on
/// work a Dart callback or the widget tree finishes. [step] may be async.
Future<void> waitUntilAsync(
  bool Function() done, {
  FutureOr<void> Function()? step,
  Duration pause = const Duration(milliseconds: 1),
  Duration deadline = wallClockDeadline,
}) async {
  final clock = Stopwatch()..start();
  while (!done() && clock.elapsed < deadline) {
    await step?.call();
    await Future<void>.delayed(pause);
  }
}
