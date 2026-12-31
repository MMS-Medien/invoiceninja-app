// "Copy from a task" on the new-task form (docs/tasks-views.md § A new task
// can be filled in from an earlier one). The rules are tested on the view
// model; the form against a real `Services` graph and local database.

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/project_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/services/tasks_api.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';
import 'package:admin/ui/features/tasks/views/task_edit_screen.dart';
import 'package:admin/ui/features/tasks/widgets/edit/copy_from_task.dart';
import 'package:admin/ui/features/tasks/widgets/edit/task_edit_timer_card.dart';

import '../../../_support/record_screen_harness.dart';

class _NoApi implements TasksApi {
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('network: ${i.memberName}');
}

const _call = TaskApi(
  id: 't1',
  number: '0042',
  description: 'Weekly call',
  rate: '75',
  clientId: 'c1',
  projectId: 'p1',
  assignedUserId: 'u1',
  statusId: 's9',
  statusOrder: 4,
  invoiceId: 'inv1',
  timeLog: '[[1710000000,1710003600,"notes",true]]',
  dueDate: '2026-05-01',
  estimatedDuration: 3600,
  customValue1: 'red',
  customValue3: 'blue',
  updatedAt: 1710000000,
  createdAt: 1700000000,
);

Future<void> _seed(Services services) async {
  await services.clients.applyUpdateResponse(
    companyId: 'co1',
    serverResponse: const ClientApi(
      id: 'c1',
      name: 'Acme Corporation',
      displayName: 'Acme Corporation',
      updatedAt: 1710000000,
      createdAt: 1700000000,
    ),
  );
  await services.projects.applyUpdateResponse(
    companyId: 'co1',
    serverResponse: const ProjectApi(
      id: 'p1',
      name: 'Website',
      clientId: 'c1',
      updatedAt: 1710000000,
      createdAt: 1700000000,
    ),
  );
  for (final t in [
    _call,
    _call.copyWith(id: 't0', rate: '10', updatedAt: 1700000000),
    _call.copyWith(
      id: 't2',
      description: 'Server upkeep',
      clientId: '',
      projectId: '',
      updatedAt: 1709000000,
    ),
  ]) {
    await services.tasks.applyUpdateResponse(
      companyId: 'co1',
      serverResponse: t,
    );
  }
}

void main() {
  group('fillFrom', () {
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() async => db.close());

    TaskEditViewModel form({Task? draft, Task? existing}) {
      final vm = TaskEditViewModel(
        repo: TaskRepository(db: db, api: _NoApi()),
        companyId: 'co',
        now: DateTime.now,
        cloneFrom: draft,
        existing: existing,
      );
      addTearDown(vm.dispose);
      return vm;
    }

    final source = Task.fromApi(_call).copyWith(tagIds: ['tag1']);

    test('fills a blank form, and nothing that belongs to the old task', () {
      final vm = form()..fillFrom(source);
      expect(
        vm.draft,
        emptyTask().copyWith(
          description: 'Weekly call',
          clientId: 'c1',
          projectId: 'p1',
          rate: Decimal.parse('75'),
          assignedUserId: 'u1',
          customValue1: 'red',
          customValue3: 'blue',
          tagIds: ['tag1'],
        ),
      );
    });

    test('never replaces what the user entered', () {
      final mine = emptyTask().copyWith(
        description: 'Mine',
        clientId: 'c9',
        rate: Decimal.parse('5'),
        assignedUserId: 'u9',
        customValue1: 'green',
        tagIds: ['tag9'],
        dueDate: const Date(2026, 1, 2),
      );
      final vm = form(draft: mine)..fillFrom(source);
      // Only the blank custom field; the project is another client's.
      expect(vm.draft, mine.copyWith(customValue3: 'blue'));
    });

    test('takes the project under the client already picked, and leaves out '
        'a deleted one', () {
      final vm = form(draft: emptyTask().copyWith(clientId: 'c1'))
        ..fillFrom(source);
      expect(vm.draft.projectId, 'p1');

      final noProject = form()..fillFrom(source, withProject: false);
      expect(noProject.draft.clientId, 'c1');
      expect(noProject.draft.projectId, isEmpty);

      final noClient = form()..fillFrom(source, withClient: false);
      expect(noClient.draft.clientId, isEmpty);
      expect(noClient.draft.projectId, isEmpty);
    });

    test('a second pick replaces the first, but not what was typed since', () {
      final vm = form()
        ..fillFrom(source)
        ..setCustomValue1('typed')
        ..fillFrom(
          emptyTask().copyWith(
            description: 'Server upkeep',
            customValue1: 'black',
          ),
        );
      expect(
        vm.draft,
        emptyTask().copyWith(
          description: 'Server upkeep',
          customValue1: 'typed',
        ),
      );
    });

    test('replaces the default description', () {
      final vm = form()
        ..seedDefaultDescription('Steps taken:', companyLevel: true)
        ..fillFrom(source);
      expect(vm.draft.description, 'Weekly call');
      expect(vm.canSeedDescription, isFalse);
    });

    test('does nothing on an edit form', () {
      final existing = emptyTask().copyWith(id: 't5');
      final vm = form(existing: existing)..fillFrom(source);
      expect(vm.draft, existing);
    });
  });

  final requests = <Uri>[];
  recordScreenTest(
    'a new task: pick an earlier one by any word, and the form shows it',
    seed: _seed,
    online: true,
    httpClient: MockClient((req) async {
      requests.add(req.url);
      if (req.url.path.endsWith('/tasks')) {
        return jsonOk({'data': <Object>[]});
      }
      return http.Response('{}', 404);
    }),
    screen: () => const TaskEditScreen(),
    ready: () => find.byType(CopyFromTaskButton),
    body: (tester, screen) async {
      await screen.quiet();
      Iterable<Uri> pages() => requests.where((u) => u.path.endsWith('/tasks'));
      final before = pages().length;
      await tester.tap(find.byType(CopyFromTaskButton));
      await screen.untilFound(find.text('Server upkeep'), 'the list');
      // Its repeat is one row, and whose it is is said.
      expect(find.text('Weekly call'), findsOneWidget);
      expect(find.text('Acme Corporation · Website'), findsOneWidget);
      await screen.quiet();
      expect(pages().length - before, 1, reason: 'one page, never more');

      await tester.enterText(
        find.descendant(
          of: find.byType(CopyFromTaskDialog),
          matching: find.byType(TextField),
        ),
        'website call',
      );
      await screen.quiet();
      expect(find.text('Server upkeep'), findsNothing);
      await tester.tap(find.text('Weekly call'));
      await screen.until(
        () => find.byType(CopyFromTaskDialog).evaluate().isEmpty,
        'the dialog to close',
      );
      await screen.quiet();

      final vm = tester
          .widget<TaskEditTimerCard>(find.byType(TaskEditTimerCard))
          .vm;
      expect(vm.draft.rate, Decimal.parse('75'), reason: 'the newest of two');
      expect(vm.draft.timeLog, isEmpty);
      // On screen too, not only in the draft.
      expect(find.widgetWithText(TextField, 'Weekly call'), findsOneWidget);
      expect(find.widgetWithText(TextField, '75'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Website'), findsOneWidget);
      expect(find.text('Acme Corporation'), findsOneWidget);
    },
  );

  recordScreenTest(
    'not on an edit form',
    seed: _seed,
    screen: () => const TaskEditScreen(existingId: 't2'),
    ready: () => find.byType(TaskEditTimerCard),
    body: (tester, screen) async {
      await screen.quiet();
      expect(find.byType(CopyFromTaskButton), findsNothing);
    },
  );
}
