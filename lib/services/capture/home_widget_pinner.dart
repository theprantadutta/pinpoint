import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Asks the launcher to pin the quick-capture widget
/// (`android/.../QuickCaptureWidget.kt`) to the home screen, through
/// `AppWidgetManager.requestPinAppWidget` on the `com.pranta.pinpoint/widget`
/// channel in `MainActivity`.
///
/// Android 8+ only, and only where the launcher supports pinning; iOS has no
/// such API (and no widget yet), so every call there answers "unsupported".
/// Every failure reads as unsupported too: a widget offer is never worth an
/// error.
class HomeWidgetPinner {
  const HomeWidgetPinner();

  static const MethodChannel _channel = MethodChannel('com.pranta.pinpoint/widget');

  /// Whether the launcher can pin the widget from inside the app.
  Future<bool> isPinSupported() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('isPinSupported') ?? false;
    } catch (e) {
      debugPrint('⚠️ [HomeWidgetPinner] isPinSupported failed: $e');
      return false;
    }
  }

  /// How many quick-capture widgets are on the home screen now.
  Future<int> widgetCount() async {
    if (!Platform.isAndroid) return 0;
    try {
      return await _channel.invokeMethod<int>('widgetCount') ?? 0;
    } catch (e) {
      debugPrint('⚠️ [HomeWidgetPinner] widgetCount failed: $e');
      return 0;
    }
  }

  /// Shows the launcher's "Add to home screen" dialog. False if the launcher
  /// refused to show it.
  Future<bool> requestPin() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('requestPin') ?? false;
    } catch (e) {
      debugPrint('⚠️ [HomeWidgetPinner] requestPin failed: $e');
      return false;
    }
  }

  /// Completes when the launcher's dialog has gone and the app is in front
  /// again (the dialog pauses the activity), or after [timeout].
  Future<void> waitForReturn({
    Duration timeout = const Duration(minutes: 2),
  }) {
    final done = Completer<void>();
    var leftApp = false;
    late final AppLifecycleListener listener;
    listener = AppLifecycleListener(onStateChange: (state) {
      if (state != AppLifecycleState.resumed) {
        leftApp = true;
      } else if (leftApp && !done.isCompleted) {
        done.complete();
      }
    });
    return done.future
        .timeout(timeout, onTimeout: () {})
        .whenComplete(listener.dispose);
  }

  /// Requests the pin and reports what happened: [PinOutcome.added] once a
  /// new widget is on the home screen, [PinOutcome.dismissed] if the person
  /// closed the dialog without adding it, [PinOutcome.unsupported] if the
  /// launcher would not show the dialog at all.
  Future<PinOutcome> pin() async {
    final before = await widgetCount();
    if (!await requestPin()) return PinOutcome.unsupported;
    await waitForReturn();
    // Some launchers place the widget a moment after their dialog closes.
    for (var i = 0; i < 6; i++) {
      if (await widgetCount() > before) return PinOutcome.added;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return PinOutcome.dismissed;
  }
}

enum PinOutcome { added, dismissed, unsupported }
