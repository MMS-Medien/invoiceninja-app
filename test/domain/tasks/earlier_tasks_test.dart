// What a new task can be copied from: newest first, one row per description,
// client and project.

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/tasks/earlier_tasks.dart';

Task _task(
  String id,
  String description,
  int updatedAt, {
  String client = '',
  String project = '',
}) => Task.fromApi(
  TaskApi(
    id: id,
    description: description,
    clientId: client,
    projectId: project,
    updatedAt: updatedAt,
  ),
);

void main() {
  List<String> ids(List<Task> tasks) => [
    for (final t in earlierTasks(tasks)) t.id,
  ];

  test('newest first, a task not sent yet before them all', () {
    expect(
      ids([_task('a', 'A', 1), _task('c', 'C', 3), _task('tmp_1', 'T', 0)]),
      ['tmp_1', 'c', 'a'],
    );
  });

  test('repeats of one description, client and project are one row, the '
      'newest', () {
    expect(
      ids([
        _task('old', 'Weekly call', 1, client: 'c1', project: 'p1'),
        _task('new', ' Weekly  call\n', 9, client: 'c1', project: 'p1'),
        _task('other client', 'Weekly call', 5, client: 'c2'),
        _task('no project', 'Weekly call', 4, client: 'c1'),
      ]),
      ['new', 'other client', 'no project'],
    );
  });

  test('a task with nothing written in it is not offered', () {
    expect(ids([_task('a', '  ', 1, client: 'c1')]), isEmpty);
  });
}
