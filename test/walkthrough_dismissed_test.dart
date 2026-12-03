import 'package:flutter_test/flutter_test.dart';
import 'package:pinpoint/services/walkthrough_service.dart';

import 'support/project_source.dart';

/// A24, Dec 2026: the widget offer opened on top of the first-run tour,
/// because the tour's show() returns as soon as its overlay is up.
void main() {
  test('whenDismissed completes at once when no tour is showing', () async {
    expect(WalkthroughService().isShowing, isFalse);
    await WalkthroughService()
        .whenDismissed()
        .timeout(const Duration(milliseconds: 100));
  });

  test('the shell waits for the tour before any after-save prompt', () {
    final shell = readProjectFile(
        'lib/navigation/bottom-navigation/bottom_navigation_layout.dart');
    final show = shell.indexOf('showWalkthroughIfNeeded(context)');
    final wait = shell.indexOf('WalkthroughService().whenDismissed()');
    final done = shell.indexOf('_introsFinished = true;');
    expect(show, greaterThan(0));
    expect(wait, greaterThan(show));
    expect(done, greaterThan(wait));
    expect(shell, contains('if (WalkthroughService().isShowing) return;'));
  });
}
