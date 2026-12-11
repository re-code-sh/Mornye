import 'dart:async';

import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How long after the first frame nonessential startup work waits before it
/// may begin, so Home and the Library warmup go first.
const startupSettledDelay = Duration(seconds: 6);

/// The longest that work then waits for the app to go idle: a screen that
/// animates for as long as it is open must not hold it back for good.
const startupSettledIdleTimeout = Duration(seconds: 20);

/// Whether startup has settled enough for nonessential work to begin: a few
/// seconds after the first frame, once no animation runs (or after
/// [startupSettledIdleTimeout] more). Until then Home shows cached shelves
/// only and background checks stay out of the cold-start crush of shader
/// compilation, Library scanning and extension requests.
final startupSettledProvider = NotifierProvider<StartupSettled, bool>(
  StartupSettled.new,
);

class StartupSettled extends Notifier<bool> {
  @override
  bool build() {
    Timer? delay, idle;
    ref.onDispose(() {
      delay?.cancel();
      idle?.cancel();
    });

    // A pause after the first frame, then, as idle-priority work does, no
    // start while an animation runs. A scheduler task would spin through
    // the event loop for as long as one runs, so the check repeats each
    // second instead.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!ref.mounted) return;
      delay = Timer(startupSettledDelay, () {
        idle = Timer.periodic(const Duration(seconds: 1), (timer) {
          if (SchedulerBinding.instance.transientCallbackCount > 0 &&
              timer.tick < startupSettledIdleTimeout.inSeconds) {
            return;
          }
          timer.cancel();
          if (ref.mounted) state = true;
        });
      });
    });
    return false;
  }
}
