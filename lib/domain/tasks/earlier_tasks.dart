import 'package:admin/data/models/domain/task.dart';

final _spaces = RegExp(r'\s+');

/// What a new task can be started from: [tasks] with something written in
/// their description, newest first, and one row for each description, client
/// and project — the newest of them, whose rate and custom fields are the
/// ones in use now.
///
/// A task still on this device alone has no `updated_at` of the server's, so
/// it counts as the newest.
List<Task> earlierTasks(Iterable<Task> tasks) {
  final byRecency = tasks.toList()
    ..sort((a, b) {
      final aLocal = a.id.startsWith('tmp_');
      if (aLocal != b.id.startsWith('tmp_')) return aLocal ? -1 : 1;
      final byTime = b.updatedAt.compareTo(a.updatedAt);
      return byTime != 0 ? byTime : b.id.compareTo(a.id);
    });
  final seen = <(String, String, String)>{};
  return [
    for (final t in byRecency)
      if (t.description.replaceAll(_spaces, ' ').trim() case final text
          when text.isNotEmpty && seen.add((text, t.clientId, t.projectId)))
        t,
  ];
}
