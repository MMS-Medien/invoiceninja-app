import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/features/tasks/widgets/edit/time_entry_editor_sheet.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/edit_entry_form.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';

import '../../shell/_shell_test_helpers.dart';

const _day = Date(2026, 3, 17);
DateTime _at(int h, [int m = 0]) => DateTime(2026, 3, 17, h, m).toUtc();
int _s(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

final _nine = TimeEntry(start: _at(9), stop: _at(10), description: 'Sketch');
final _ten = TimeEntry(start: _at(10), stop: _at(11));

/// The form a click on a logged block opens (docs/timeline-lane.md § A click
/// edits the entry), saving through the real outbox.
void main() {
  late ShellFixture fixture;
  late BuildContext host;
  final laneShown = ValueNotifier(true);
  final laneHome = find.byKey(const Key('home'));

  Future<void> store(
    WidgetTester tester,
    List<TimeEntry> log, {
    int updatedAt = 1,
    String invoiceId = '',
  }) => tester.runAsync(
    () => fixture.services.tasks.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: TaskApi(
        id: 't1',
        description: 'Design',
        invoiceId: invoiceId,
        updatedAt: updatedAt,
        timeLog: jsonEncode([
          for (final e in log)
            [_s(e.start!), _s(e.stop!), e.description, e.billable],
        ]),
      ),
    ),
  );

  Future<List<TimeEntry>> log(WidgetTester tester) async =>
      (await tester.runAsync(
        () => fixture.services.tasks.getByIds(companyId: 'co1', ids: ['t1']),
      ))!.single.timeLog;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Opens the form on the 9 AM entry, at [size].
  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
    Rect anchor = const Rect.fromLTWH(60, 700, 500, 48),
    GoRouter Function(Widget home)? router,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fixture = (await tester.runAsync(
      () => buildFixture(
        companies: const [
          FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
        ],
        online: true,
        closeStreamsSynchronously: true,
        httpClient: MockClient((_) async => throw http.ClientException('x')),
      ),
    ))!;
    addTearDown(fixture.dispose);
    await tester.runAsync(() => fixture.services.auth.restore());
    await store(tester, [_nine, _ten]);
    laneShown.value = true;
    final home = ValueListenableBuilder(
      key: const Key('home'),
      valueListenable: laneShown,
      builder: (_, shown, _) => !shown
          ? const SizedBox.shrink()
          : Builder(
              builder: (c) {
                host = c;
                return const SizedBox.expand();
              },
            ),
    );
    await tester.pumpWidget(
      wrapWithShell(fixture.services, home, router: router?.call(home)),
    );
    await tester.pump();
    final tasks = await tester.runAsync(
      () => fixture.services.tasks.getByIds(companyId: 'co1', ids: ['t1']),
    );
    final block = laneBlocks(tasks!, _day, now: _at(20)).first;
    showEditEntryForm(
      host,
      companyId: 'co1',
      block: block,
      anchor: anchor,
      edits: TimelineEdits(services: fixture.services, companyId: 'co1'),
    ).ignore();
    await settle(tester);
    expect(find.byType(TimeEntryEditorSheet), findsOneWidget);
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
  }

  final note = find.byWidgetPredicate((w) => w is TextField && w.minLines == 3);
  final form = find.byType(TimeEntryEditorSheet);

  /// Types an end over the next entry.
  Future<void> overlap(WidgetTester tester) async {
    await tester.enterText(
      find.descendant(
        of: find.widgetWithText(LabeledField, 'Duration'),
        matching: find.byType(TextField),
      ),
      '1:30',
    );
    await tester.pump();
  }

  testWidgets('it sits whole beside the block, saves the entry and offers '
      'Undo', (tester) async {
    await open(tester);
    expect(find.text('Design'), findsOneWidget);
    // The block is at the foot of the window: the form still is all on it.
    final box = tester.getRect(form);
    expect(box.left, 572);
    expect(box.bottom, lessThanOrEqualTo(788));
    await tester.enterText(note, 'Sketch, second round');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(form, findsNothing);
    expect((await log(tester)).map((e) => e.description), [
      'Sketch, second round',
      '',
    ]);
    await tester.tap(find.text('UNDO'));
    await settle(tester);
    expect((await log(tester)).first.description, 'Sketch');
    await done(tester);
  });

  testWidgets('it still saves once the page under it dropped the timeline', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(note, 'Kept');
    // A tablet turned: the Day view shows its list instead.
    laneShown.value = false;
    await tester.pump();
    expect(host.mounted, isFalse);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(form, findsNothing);
    expect((await log(tester)).first.description, 'Kept');
    await done(tester);
  });

  testWidgets('Escape during a save closes nothing more than the form', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(note, 'Once');
    await tester.tap(find.text('Save'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(form, findsNothing);
    expect(laneHome, findsOneWidget);
    expect((await log(tester)).first.description, 'Once');
    await done(tester);
  });

  testWidgets('with room on neither side it leaves the block in view', (
    tester,
  ) async {
    await open(
      tester,
      size: const Size(1000, 900),
      anchor: const Rect.fromLTWH(300, 200, 500, 48),
    );
    final box = tester.getRect(form);
    expect(box.right, 988);
    expect(box.top, greaterThanOrEqualTo(248));
    await done(tester);
  });

  testWidgets('its fields line up, named', (tester) async {
    await open(tester);
    for (final label in ['Start Date', 'Start Time', 'End Time', 'Duration']) {
      expect(find.text(label), findsOneWidget);
    }
    Rect field(String label) => tester.getRect(
      find.descendant(
        of: find.widgetWithText(LabeledField, label),
        matching: find.byType(TextField),
      ),
    );
    expect(field('Duration').height, field('End Time').height);
    expect(field('Duration').top, field('End Time').top);
    expect(tester.testTextInput.hasAnyClients, isFalse);
    debugPrint(
      'FOCUS ${FocusManager.instance.primaryFocus} ${FocusManager.instance.primaryFocus?.context?.widget}',
    );
    await done(tester);
  });

  testWidgets('a time over the next entry is refused, and keeps the form and '
      'what was typed', (tester) async {
    await open(tester);
    await tester.enterText(note, 'Long note');
    await overlap(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(form, findsOneWidget);
    expect(find.byKey(const Key('time_entry_error')), findsOneWidget);
    expect(find.text('Long note'), findsOneWidget);
    // So does a click beside it, which saves too.
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    expect(form, findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(form, findsNothing);
    expect((await log(tester)).first.description, 'Sketch');
    await done(tester);
  });

  testWidgets('a click beside it saves; Esc does not', (tester) async {
    await open(tester);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(form, findsNothing);
    expect((await log(tester)).first.billable, isTrue);
    await done(tester);

    await open(tester);
    await tester.enterText(note, 'Kept');
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    expect(form, findsNothing);
    expect((await log(tester)).first.description, 'Kept');
    await done(tester);
  });

  testWidgets('an entry changed meanwhile is not written over', (tester) async {
    await open(tester);
    await tester.enterText(note, 'Mine');
    final theirs = _nine.copyWith(description: 'Theirs');
    await store(tester, [theirs, _ten], updatedAt: 2);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(form, findsOneWidget);
    expect(find.textContaining('changed elsewhere'), findsOneWidget);
    expect((await log(tester)).first.description, 'Theirs');
    await done(tester);
  });

  testWidgets('another entry of the task changed meanwhile is kept', (
    tester,
  ) async {
    await open(tester);
    await tester.enterText(note, 'Mine');
    final theirs = _ten.copyWith(description: 'Theirs');
    await store(tester, [_nine, theirs], updatedAt: 2);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(form, findsNothing);
    expect((await log(tester)).map((e) => e.description), ['Mine', 'Theirs']);
    await done(tester);
  });

  testWidgets('a task invoiced meanwhile says so', (tester) async {
    await open(tester);
    await tester.enterText(note, 'Mine');
    await store(tester, [_nine, _ten], updatedAt: 2, invoiceId: 'i1');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(find.textContaining('Invoiced'), findsOneWidget);
    await done(tester);
  });

  testWidgets('Remove takes the entry away', (tester) async {
    await open(tester);
    fixture.services.confirmActions.value = false;
    await tester.tap(find.text('Remove'));
    await settle(tester);
    expect(form, findsNothing);
    expect((await log(tester)).single.start!.isAtSameMomentAs(_at(10)), isTrue);
    await done(tester);
  });

  testWidgets('Open task saves what was changed, then opens it', (
    tester,
  ) async {
    await open(
      tester,
      router: (home) => GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(body: home),
          ),
          GoRoute(
            path: '/tasks/:id/edit',
            builder: (_, s) => Text('task ${s.pathParameters['id']}'),
          ),
        ],
      ),
    );
    await tester.enterText(note, 'Mine');
    await tester.tap(find.byKey(const Key('time_entry_open_task')));
    await settle(tester);
    expect(find.text('task t1'), findsOneWidget);
    expect((await log(tester)).first.description, 'Mine');
    await done(tester);
  });

  testWidgets('on a phone it is a sheet that a swipe cannot throw away', (
    tester,
  ) async {
    await open(tester, size: const Size(390, 844));
    await tester.enterText(note, 'Mine');
    await tester.fling(find.text('Design'), const Offset(0, 500), 2000);
    await settle(tester);
    expect(form, findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(form, findsNothing);
    expect((await log(tester)).first.description, 'Mine');
    await done(tester);
  });
}
