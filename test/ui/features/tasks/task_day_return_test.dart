import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/tasks/tasks_view_mode.dart';
import 'package:admin/ui/core/list/list_entry_signal.dart';
import 'package:admin/ui/features/tasks/views/task_calendar_screen.dart';
import 'package:admin/ui/features/tasks/views/task_daily_screen.dart';
import 'package:admin/ui/features/tasks/views/task_weekly_screen.dart';
import 'package:admin/ui/features/tasks/widgets/task_day_return.dart';

import '../shell/_shell_test_helpers.dart';

/// Back from a task returns to the day it was opened from.
void main() {
  Future<GoRouter> pump(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co1', name: 'Acme')],
    );
    addTearDown(fixture.dispose);
    final router = GoRouter(
      initialLocation: '/tasks',
      routes: [
        GoRoute(
          path: '/tasks',
          builder: (_, _) => Scaffold(body: screen),
        ),
        GoRoute(path: '/tasks/:id/edit', builder: (_, _) => const Text('task')),
        GoRoute(path: '/clients', builder: (_, _) => const Text('clients')),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      wrapWithShell(fixture.services, const SizedBox(), router: router),
    );
    await _frames(tester);
    return router;
  }

  Future<void> away(WidgetTester tester, GoRouter router, String to) async {
    router.go(to);
    await _frames(tester);
    router.go('/tasks');
    await _frames(tester);
  }

  for (final (name, screen) in [
    ('Daily', const TaskDailyScreen()),
    ('Weekly', const TaskWeeklyScreen()),
    ('Calendar', const TaskCalendarScreen()),
  ]) {
    testWidgets('$name: Back from a task is on the same day, the side menu on '
        'today', (tester) async {
      final router = await pump(tester, screen);
      String shown() => tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
          .join('|');
      final today = shown();
      await tester.tap(find.byIcon(Icons.chevron_left).first);
      await _frames(tester);
      final before = shown();
      expect(before, isNot(today));
      await away(tester, router, '/tasks/t1/edit');
      expect(shown(), before);
      router.go('/tasks/t1/edit');
      await _frames(tester);
      // Tasks in the side menu, from the task itself.
      router.go('/tasks');
      ListEntrySignal.announce(EntityType.task);
      await _frames(tester);
      expect(shown(), today);
      await tester.tap(find.byIcon(Icons.chevron_left).first);
      await _frames(tester);
      await away(tester, router, '/clients');
      expect(shown(), today);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    });
  }

  test('another company or view never takes it', () {
    TaskDayReturn.leave(
      null,
      view: TasksViewMode.daily,
      companyId: 'a',
      day: const Date(2026, 1, 5),
    );
    expect(
      TaskDayReturn.take(view: TasksViewMode.daily, companyId: 'a'),
      isNull,
    );
  });
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
