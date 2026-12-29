// Product search matches every word, in any order, across fields — the user
// feedback was that `s22 120hz` could not find
// "Samsung Galaxy S22 5G OLED 120Hz Screen (TCGJ)".

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';

void main() {
  late AppDatabase db;
  const co = 'co';

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> product(
    String id,
    String key, {
    String notes = '',
    String custom1 = '',
    String payload = '{}',
  }) => db.productDao.upsertAll([
    ProductsCompanion.insert(
      id: id,
      companyId: co,
      productKey: key,
      notes: notes,
      price: '0',
      cost: '0',
      quantity: '1',
      updatedAt: 1,
      payload: payload,
      customValue1: Value(custom1),
    ),
  ]);

  Future<List<String>> search(String s, {bool rankSearch = false}) async {
    final rows = await db.productDao
        .watchPage(
          companyId: co,
          offset: 0,
          limit: 50,
          search: s,
          rankSearch: rankSearch,
        )
        .first;
    return rows.map((r) => r.id).toList();
  }

  setUp(() async {
    await product(
      's22',
      'Samsung Galaxy S22 5G OLED 120Hz Screen (TCGJ)',
      notes: 'Replacement display',
    );
    await product('s22-split', 'S22-SCR', notes: 'OLED 120Hz panel');
    await product('s23', 'Samsung Galaxy S23 OLED 120Hz Screen');
    await product('iphone', 'iPhone 13 Screen', custom1: 'Grade A');
  });

  test('the feedback search finds the product', () async {
    expect(await search('s22 120hz'), containsAll(['s22', 's22-split']));
    expect(await search('s22 120hz'), isNot(contains('s23')));
  });

  test('word order does not matter', () async {
    expect(
      (await search('120HZ s22'))..sort(),
      (await search('s22 120hz'))..sort(),
    );
  });

  test('different words may match different fields', () async {
    expect(await search('s22-scr panel'), ['s22-split']);
    expect(await search('iphone grade'), ['iphone']);
  });

  test('one word matching nothing excludes the row', () async {
    expect(await search('s22 iphone'), isEmpty);
  });

  test('a one-word search is unchanged', () async {
    expect((await search('oled'))..sort(), ['s22', 's22-split', 's23']);
    expect(await search('display'), ['s22']);
  });

  test('ranked: rows whose key holds every word come first', () async {
    // By key alone `S22-SCR` sorts after `Samsung…` — but only the Samsung
    // key holds both words; the S22-SCR row matches 120hz through its notes.
    final ranked = await search('s22 120hz', rankSearch: true);
    expect(ranked.first, 's22');
    final plainKeys = await search('screen');
    expect(await search('screen', rankSearch: true), plainKeys);
  });

  // A whitespace-only search has no words. It once threw sorting the const
  // empty list `searchWords` returned; it now matches every row.
  test(
    'a whitespace-only search matches everything, and never throws',
    () async {
      expect(await search('   '), hasLength(4));
      expect(await search('   ', rankSearch: true), hasLength(4));
    },
  );

  // invoiceninja/invoiceninja discussion 13369.
  group('tags', () {
    Future<void> tag(
      String id,
      String name, {
      String companyId = co,
      bool deleted = false,
    }) => db.tagDao.upsert(
      TagsCompanion.insert(
        id: id,
        companyId: companyId,
        name: Value(name),
        entityType: const Value('product'),
        updatedAt: 1,
        payload: '{}',
        isDeleted: Value(deleted),
      ),
    );

    setUp(() async {
      await tag('t1', 'Café supplies');
      await tag('t2', 'Seasonal', deleted: true);
      await tag('t3', 'Elsewhere', companyId: 'other');
      await product(
        'cup',
        'CUP-12',
        payload: '{"tags":[{"id":"t1","name":"Old name","color":""}]}',
      );
      await product('lid', 'LID-12', payload: '{"tags":["t1","t2","t3"]}');
      await product('broken', 'BRK-1', payload: 'not json');
    });

    test('the pickers find a product by the name of its tag', () async {
      expect(await search('cafe', rankSearch: true), ['cup', 'lid']);
      expect(await search('supplies cup', rankSearch: true), ['cup']);
    });

    test(
      'the tag is named as it is now, not as the product last saw it',
      () async {
        expect(await search('old name', rankSearch: true), isEmpty);
      },
    );

    test('a deleted tag and another company\'s find nothing', () async {
      expect(await search('seasonal', rankSearch: true), isEmpty);
      expect(await search('elsewhere', rankSearch: true), isEmpty);
    });

    test('a list does not: it has its own Tags filter', () async {
      expect(await search('cafe'), isEmpty);
    });

    test(
      'the tag row keeps the products with any of the chosen tags',
      () async {
        Future<List<String>> tagged(Set<String> ids, {String? search}) async =>
            [
              for (final row
                  in await db.productDao
                      .watchPage(
                        companyId: co,
                        offset: 0,
                        limit: 50,
                        search: search,
                        rankSearch: true,
                        tagIds: ids,
                      )
                      .first)
                row.id,
            ];
        expect(await tagged({'t1'}), ['cup', 'lid']);
        expect(await tagged({'t1'}, search: 'lid'), ['lid']);
        expect(await tagged({'t1', 'none'}), ['cup', 'lid']);
        expect(await tagged({'none'}), isEmpty);
      },
    );

    test('the ids asked for are the server\'s', () async {
      await tag('tmp_1', 'Cafe new');
      expect(await db.productDao.tagIdsNamed(companyId: co, search: 'cafe x'), {
        't1',
      });
    });
  });
}
