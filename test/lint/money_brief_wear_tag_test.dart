import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Wear OS app lets one of the phone's notifications onto the watch, by a
/// tag set in one app and read in another (docs/money-brief.md § The morning
/// message). Were they to differ, the message would silently stay off the
/// watch; were the timer to carry it, the timer would show there twice.
void main() {
  String tag(String path, String name) => RegExp(
    '$name = "([^"]+)"',
  ).firstMatch(File(path).readAsStringSync())!.group(1)!;

  const phone = 'android/app/src/main/kotlin/com/invoiceninja/admin';

  test('the phone tags the message with what the watch lets through', () {
    expect(
      tag('$phone/moneybrief/MoneyBriefMessages.kt', 'BRIDGE_TAG'),
      tag(
        'wear/src/main/kotlin/com/invoiceninja/admin/wear/WearApp.kt',
        'MONEY_BRIEF_TAG',
      ),
    );
  });

  // A session can end in the timer notification's drain, which has an engine and
  // no activity: with the channel on the activity, the message stayed planned.
  test('its channel comes with the engine, not with the activity', () {
    String read(String name) => File('$phone/$name.kt').readAsStringSync();
    expect(read('AppEngine'), contains('    MoneyBriefChannel(context, '));
    expect(read('MainActivity'), isNot(contains('MoneyBriefChannel(this')));
  });

  test('nothing else on the phone sets a bridge tag', () {
    final tagged = [
      for (final f in Directory(
        'android/app/src/main',
      ).listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.kt') &&
            f.readAsStringSync().contains('setBridgeTag'))
          f.path,
    ];
    expect(tagged, ['$phone/moneybrief/MoneyBriefMessages.kt']);
  });
}
