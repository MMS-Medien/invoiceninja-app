import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/ui/features/billing_shared/line_item_picker/line_item_picker_body.dart';

import '../shell/_shell_test_helpers.dart';

/// The row of product tags in the Add Items picker (user feedback on the tag
/// search): a tap narrows the products to that tag, with the search.
void main() {
  Future<ShellFixture> pumpPicker(
    WidgetTester tester, {
    bool withTags = true,
    bool filterAtBottom = false,
  }) async {
    // Built and seeded in real time: a store opened in the test's fake zone
    // never finishes a write made outside it.
    final fixture = (await tester.runAsync(() async {
      final fixture = await buildFixture(
        companies: [
          FakeCompany(id: 'co1', name: 'Co', isAdmin: true, isOwner: true),
        ],
        closeStreamsSynchronously: true,
      );
      await _seed(fixture, withTags: withTags);
      return fixture;
    }))!;
    addTearDown(() => tester.runAsync(fixture.dispose));
    tester.view.physicalSize = filterAtBottom
        ? const Size(390, 844)
        : const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Scaffold(
          body: LineItemPickerBody(
            companyId: 'co1',
            clientId: '',
            showTasksAndExpenses: false,
            invoiceInclusive: false,
            excludedTaskIds: const {},
            excludedExpenseIds: const {},
            formatter: null,
            filterAtBottom: filterAtBottom,
          ),
        ),
      ),
    );
    await _settle(tester);
    return fixture;
  }

  Finder chip(String id) => find.byKey(ValueKey('picker_tag_$id'));

  List<String> listed() => [
    for (final key in ['Banner', 'Decal', 'Van wrap'])
      if (find.text(key).evaluate().isNotEmpty) key,
  ];

  testWidgets('a tag shows only its products, and a second tap all of them', (
    tester,
  ) async {
    await pumpPicker(tester);
    expect(listed(), ['Banner', 'Decal', 'Van wrap']);

    await tester.tap(chip('t1'));
    await _settle(tester);
    expect(listed(), ['Banner']);

    // Several are any of them, as the Products list's Tags filter.
    await tester.tap(chip('t2'));
    await _settle(tester);
    expect(listed(), ['Banner', 'Decal']);

    await tester.tap(chip('t1'));
    await _settle(tester);
    expect(listed(), ['Decal']);

    await tester.tap(find.byKey(const Key('picker_tags_clear')));
    await _settle(tester);
    expect(listed(), ['Banner', 'Decal', 'Van wrap']);
    expect(find.byKey(const Key('picker_tags_clear')), findsNothing);
    await _disposeTree(tester);
  });

  testWidgets('a tag and the search both apply, with the caret kept', (
    tester,
  ) async {
    await pumpPicker(tester);
    await tester.showKeyboard(find.byType(TextField).first);
    await tester.tap(chip('t2'));
    await _settle(tester);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .focusNode
          .hasFocus,
      isTrue,
    );

    await _search(tester, 'banner');
    expect(listed(), isEmpty);
    // The row stays, or there would be no way back; and Banner exists, only
    // without this tag, so it is not offered as new.
    expect(chip('t2'), findsOneWidget);
    expect(find.byKey(const Key('picker_create_product')), findsNothing);

    await tester.tap(chip('t2'));
    await _settle(tester);
    expect(listed(), ['Banner']);
    await _disposeTree(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a product ticked under one tag stays ticked under another', (
    tester,
  ) async {
    await pumpPicker(tester);
    await tester.tap(chip('t1'));
    await _settle(tester);
    await tester.tap(find.text('Banner'));
    await tester.tap(chip('t1'));
    await _settle(tester);

    CheckboxListTile row(String key) =>
        tester.widget(find.widgetWithText(CheckboxListTile, key));
    expect(row('Banner').value, isTrue);
    expect(row('Decal').value, isFalse);
    await _disposeTree(tester);
  });

  testWidgets('a chosen tag deleted meanwhile gives its products back', (
    tester,
  ) async {
    final fixture = await pumpPicker(tester);
    await tester.tap(chip('t1'));
    await _settle(tester);
    expect(listed(), ['Banner']);

    await tester.runAsync(() => _tag(fixture, 't1', 'Signs', deleted: true));
    await _settle(tester);
    expect(chip('t1'), findsNothing);
    expect(listed(), ['Banner', 'Decal', 'Van wrap']);
    await _disposeTree(tester);
  });

  testWidgets('no tags, no row', (tester) async {
    await pumpPicker(tester, withTags: false);
    expect(find.byKey(const Key('picker_tags')), findsNothing);
    await _disposeTree(tester);
  });

  testWidgets('on a phone it is beside the search, a full touch target', (
    tester,
  ) async {
    await pumpPicker(tester, filterAtBottom: true);
    final row = tester.getRect(find.byKey(const Key('picker_tags')));
    final field = tester.getRect(find.byType(TextField).first);
    expect(row.bottom, lessThanOrEqualTo(field.top));
    expect(field.top - row.bottom, lessThan(24));
    expect(tester.getSize(chip('t1')).height, greaterThanOrEqualTo(44));
    await _disposeTree(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a screen reader hears each tag and whether it is chosen', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpPicker(tester);
    await tester.tap(chip('t1'));
    await _settle(tester);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Signs')),
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
    handle.dispose();
    await _disposeTree(tester);
  });
}

Future<void> _tag(
  ShellFixture fixture,
  String id,
  String name, {
  bool deleted = false,
  String type = 'product',
}) => fixture.db.tagDao.upsert(
  TagsCompanion.insert(
    id: id,
    companyId: 'co1',
    name: Value(name),
    entityType: Value(type),
    updatedAt: 1,
    payload: jsonEncode({
      'id': id,
      'name': name,
      'entity_type': type,
      'color': '#3aa394',
      'is_deleted': deleted,
      'updated_at': 1,
    }),
    isDeleted: Value(deleted),
  ),
);

Future<void> _seed(ShellFixture fixture, {required bool withTags}) async {
  if (withTags) {
    await _tag(fixture, 't1', 'Signs');
    await _tag(fixture, 't2', 'Vehicles');
  }
  // A task's tag is no product's.
  await _tag(fixture, 't9', 'Errands', type: 'task');
  await fixture.db.productDao.upsertAll([
    for (final (key, tag) in [
      ('Banner', 't1'),
      ('Decal', 't2'),
      ('Van wrap', null),
    ])
      ProductsCompanion.insert(
        id: key,
        companyId: 'co1',
        productKey: key,
        notes: '',
        price: '0',
        cost: '0',
        quantity: '1',
        updatedAt: 1,
        payload: jsonEncode({
          'id': key,
          'product_key': key,
          'updated_at': 1,
          'tags': [
            if (tag != null) {'id': tag, 'name': tag, 'color': ''},
          ],
        }),
      ),
  ]);
}

Future<void> _search(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  // The product search is debounced.
  await tester.pump(const Duration(milliseconds: 500));
  await _settle(tester);
}

/// `pumpAndSettle` never settles over a live Drift watch stream — step the
/// clock instead, letting the real async work run between frames.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Tear the subtree down inside the test body so the Drift watches' close
/// timers fire before the binding's end-of-test `!timersPending` check.
Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}
