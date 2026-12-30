import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/activity_recorder.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/domain/tasks/activity_recording.dart';
import 'package:admin/ui/features/shell/widgets/recording_sidebar_row.dart';
import 'package:admin/ui/features/shell/widgets/sidebar_nav_item.dart';

import '../../../_localization_helper.dart';

class _Recorder extends ValueNotifier<RecordingStatus>
    implements ActivityRecorder {
  _Recorder(super.value);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The recording row stands above the assistant and Settings, so its dot and
/// its label keep to the columns of their icons and labels.
void main() {
  Future<void> pump(
    WidgetTester tester,
    RecordingStatus status, {
    bool compact = false,
    bool touch = false,
    TextDirection direction = TextDirection.ltr,
  }) async {
    final recorder = _Recorder(status);
    addTearDown(recorder.dispose);
    await tester.pumpWidget(
      ListenableProvider<ActivityRecorder?>.value(
        value: recorder,
        child: MaterialApp(
          theme: buildInTheme(InTheme.dark),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Directionality(
            textDirection: direction,
            child: Scaffold(
              body: Align(
                alignment: AlignmentDirectional.topStart,
                child: SizedBox(
                  // The sidebar's width less its 12 at each side.
                  width: compact ? 40 : 208,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      RecordingSidebarRow(compact: compact, touch: touch),
                      SidebarNavItem(
                        label: 'Settings',
                        icon: Icons.settings_outlined,
                        active: false,
                        selection: SidebarNavSelection.neutral,
                        compact: compact,
                        touch: touch,
                        onTap: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder dot() => find.descendant(
    of: find.byType(RecordingSidebarRow),
    matching: find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration! as BoxDecoration).shape == BoxShape.circle,
    ),
  );
  final gear = find.byIcon(Icons.settings_outlined);

  const recording = RecordingStatus(RecordingMode.recording);
  const paused = RecordingStatus(RecordingMode.paused);

  for (final touch in [false, true]) {
    testWidgets('the dot and the label line up with the row below '
        '(touch: $touch)', (tester) async {
      await pump(tester, recording, touch: touch);
      expect(tester.getCenter(dot()).dx, tester.getCenter(gear).dx);
      expect(
        tester.getTopLeft(find.text('Recording')).dx,
        tester.getTopLeft(find.text('Settings')).dx,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('so do Paused and its mark', (tester) async {
    await pump(tester, paused);
    final mark = find.byIcon(Icons.pause);
    expect(tester.getCenter(mark).dx, tester.getCenter(gear).dx);
    expect(
      tester.getTopLeft(find.text('Paused')).dx,
      tester.getTopLeft(find.text('Settings')).dx,
    );
  });

  testWidgets('and right to left', (tester) async {
    await pump(tester, recording, direction: TextDirection.rtl);
    expect(tester.getCenter(dot()).dx, tester.getCenter(gear).dx);
    expect(
      tester.getTopRight(find.text('Recording')).dx,
      tester.getTopRight(find.text('Settings')).dx,
    );
  });

  testWidgets('the collapsed rail keeps the dot over the icons', (
    tester,
  ) async {
    await pump(tester, recording, compact: true);
    expect(tester.getCenter(dot()).dx, tester.getCenter(gear).dx);
  });
}
