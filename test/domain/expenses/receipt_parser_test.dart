import 'dart:convert';
import 'dart:io';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/receipt_checks.dart';
import 'package:admin/domain/expenses/receipt_parser.dart';

/// Receipt OCR's rules, over what an engine really returns. The fixtures in
/// `test/fixtures/receipts/<engine>/` are receipts rendered and read by that
/// engine — Apple Vision on macOS so far — so the label and its amount arrive
/// as separate fragments, as they do on a device, and the rows are rebuilt
/// from the boxes. `docs/receipt-ocr.md`.
void main() {
  const today = Date(2026, 10, 25);

  Currency currency(String code, {int precision = 2, String symbol = ''}) =>
      Currency(
        id: code,
        name: code,
        code: code,
        symbol: symbol,
        precision: precision,
        thousandSeparator: ',',
        decimalSeparator: '.',
        swapCurrencySymbol: false,
        exchangeRate: Decimal.one,
      );

  final currencies = [
    currency('USD', symbol: r'$'),
    currency('EUR', symbol: '€'),
    currency('GBP', symbol: '£'),
    currency('CAD', symbol: r'$'),
    currency('AUD', symbol: r'$'),
    currency('SEK', symbol: 'kr'),
    currency('INR', symbol: '₹'),
    currency('KWD', precision: 3, symbol: 'KD'),
    currency('JPY', precision: 0, symbol: '¥'),
    // Codes that are also ordinary words a till prints — `ALL SALES FINAL`,
    // `LG CUP`, `TOP UP` — from the server's CurrenciesSeeder.
    for (final code in const [
      'ALL',
      'CUP',
      'TOP',
      'PEN',
      'MAD',
      'TRY',
      'SOS',
      'BOB',
      'BAM',
      'GEL',
      'MOP',
      'HUF',
      'RON',
      'AMD',
      'PHP',
    ])
      currency(code),
  ];

  DateOrder order(String s) => switch (s) {
    'dmy' => DateOrder.dmy,
    'ymd' => DateOrder.ymd,
    _ => DateOrder.mdy,
  };

  group('fixtures', () {
    for (final engine in Directory('test/fixtures/receipts').listSync()) {
      if (engine is! Directory) continue;
      final files = engine.listSync().whereType<File>().toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final file in files) {
        final name = file.uri.pathSegments.last.replaceAll('.json', '');
        test('${engine.uri.pathSegments.where((s) => s.isNotEmpty).last}/'
            '$name', () {
          final fixture =
              jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
          final ctxJson = fixture['context'] as Map<String, dynamic>;
          final expected = fixture['expected'] as Map<String, dynamic>;
          final fragments = [
            for (final f in fixture['fragments'] as List)
              ?OcrFragment.fromMap(f),
          ];
          final ctx = ReceiptParseContext(
            today: today,
            dateOrder: order(ctxJson['order'] as String),
            currencies: currencies,
            companyCurrency: currencies.firstWhere(
              (c) => c.code == ctxJson['company'],
            ),
          );

          final scan = parseReceiptText(fragments, ctx);

          expect(scan.total?.value.toString(), _decimal(expected['total']));
          expect(scan.total?.confidence.name, expected['totalConf']);
          expect(scan.date?.value.toIso(), expected['date']);
          if (expected.containsKey('dateConf')) {
            expect(scan.date?.confidence.name, expected['dateConf']);
          }
          expect(scan.vendorName, expected['vendor']);
          expect(scan.currencyCode, expected['currency']);
          expect(scan.receiptNumber, expected['number']);
          final taxes = expected['taxes'] as List;
          expect(
            [
              for (final t in scan.taxes)
                [t.rate?.toString(), t.amount?.toString()],
            ],
            [
              for (final t in taxes) [_decimal(t[0]), _decimal(t[1])],
            ],
          );
        });
      }
    }
  });

  group('the VAT table at the foot of a receipt', () {
    ReceiptScan read(
      List<String> lines, {
      String company = 'EUR',
      String order_ = 'dmy',
    }) => parseReceiptText(
      [
        for (final (i, line) in lines.indexed)
          for (final (j, part) in line.split('|').indexed)
            OcrFragment(
              part.trim(),
              0.05 + j * 0.2,
              0.02 + i * 0.03,
              0.15,
              0.02,
            ),
      ],
      ReceiptParseContext(
        today: today,
        dateOrder: order(order_),
        currencies: currencies,
        companyCurrency: currencies.firstWhere((c) => c.code == company),
      ),
    );
    List<List<String?>> taxesOf(ReceiptScan s) => [
      for (final t in s.taxes)
        [t.name, t.rate?.toString(), t.amount?.toString()],
    ];

    test('its own TOTAL line is not the receipt total', () {
      final s = read([
        'Loja Exemplo',
        'CADEIRA | 40,00',
        'TOTAL PAGO | 40,00',
        'RESUMO DO IVA',
        'TAXA | BASE | VALOR',
        '23,00% | 32,52 | 7,48',
        'TOTAL | 32,52 | 7,48',
      ]);
      expect(s.total?.value.toString(), '40');
      expect(s.total?.confidence, ReceiptConfidence.sure);
      expect(taxesOf(s), [
        ['IVA', '23', '7.48'],
      ]);
      expect(checkReceiptArithmetic(s).totalsMatch, isTrue);
    });

    test('a rate with no % is read beside the base, the tax and the sum', () {
      final s = read([
        'Pastelaria Exemplo',
        'Total | 10,00',
        'Taxa | Base | IVA | Total',
        '13.00 | 8,85 | 1,15 | 10,00',
      ]);
      expect(s.total?.value.toString(), '10');
      expect(taxesOf(s), [
        ['IVA', '13', '1.15'],
      ]);
    });

    // Receipts of every layout the table could be mistaken in. Each says the
    // total, its confidence, the taxes, and what the sums make of them
    // (null: nothing to check them against).
    void reads(
      String what,
      List<String> lines, {
      required String company,
      required String total,
      required List<String> taxes,
      bool? totalsMatch,
      ReceiptConfidence confidence = ReceiptConfidence.sure,
    }) => test(what, () {
      final s = read(lines, company: company);
      final precision = currencies
          .firstWhere((c) => c.code == company)
          .precision;
      expect(s.total?.value.toString(), total);
      expect(s.total?.confidence, confidence);
      expect([
        for (final t in s.taxes)
          '${t.name} ${t.rate == null ? '' : '${t.rate}% '}${t.amount}',
      ], taxes);
      expect(
        checkReceiptArithmetic(s, precision: precision).totalsMatch,
        totalsMatch,
      );
    });

    test('a rate with no % is found in whichever column it is', () {
      final s = read([
        'Loja Exemplo',
        'Total a pagar | 24,60',
        'Base | Taxa | Valor IVA | Valor total',
        '20,00 | 23,00 | 4,60 | 24,60',
      ]);
      expect(taxesOf(s), [
        ['IVA', '23', '4.6'],
      ]);
    });

    test('a price is no rate', () {
      expect(
        taxesOf(
          read([
            'TAX INVOICE',
            'Desk | 5.00 | 11.10 | 5.55 | 55.50 | 49.95',
            '5.00 | 11.10 | 5.55 | 55.50 | 49.95',
            'Total | 49.95',
          ]),
        ),
        isEmpty,
      );
    });

    test('a rate read in two pieces is one, and IMP is the tax', () {
      final s = read([
        'Loja Exemplo',
        'TOTAL | 230,60',
        'Taxa | Base | IVA | Total',
        '6 | ,00 | 100,00 | 6,00 | 106,00',
        '(C) IMP 23,00% | 101,30 | 23,30 | 124,60',
      ]);
      expect(taxesOf(s), [
        ['IVA', '6', '6'],
        ['IVA', '23', '23.3'],
      ]);
      expect(checkReceiptArithmetic(s).totalsMatch, isTrue);
    });

    group('the total that was paid', () {
      void total(
        List<String> lines,
        String value, {
        ReceiptCheckReason? why,
        String? other,
        String company = 'EUR',
      }) {
        final t = read(['Loja Exemplo', ...lines], company: company).total;
        expect(t?.value, Decimal.parse(value), reason: '$lines');
        expect(t?.reason, why, reason: '$lines');
        expect(
          t?.alternative,
          other == null ? null : Decimal.parse(other),
          reason: '$lines',
        );
      }

      test('is not how many articles there are', () {
        total(['TOTAL | 23,40', 'N. TOTAL DE ARTIGOS: | 12'], '23.4');
        total(['TOTAL 12 ARTIGOS | 23,40'], '23.4');
        total(
          ['Cafe | 3,40', 'N. TOTAL DE ARTIGOS: | 12'],
          '3.4',
          why: ReceiptCheckReason.largestAmount,
        );
        // A misread amount with no cents is no larger total.
        total(['2 Art. TOTAL DE | 75', 'TOTAL | 6,40'], '6.4');
      });

      test('is not what is saved on a card', () {
        total(['TOTAL | 19,50', 'Total em Cartao | 0,006'], '19.5');
        total(['TOTAL | 23,40', 'Total em Cartao | 0,08'], '23.4');
        total([
          'TOTAL | 23,40',
          'Visa | 23,40',
          'Saldo do cartao',
          'Ganho hoje | 0,40',
          'Total | 0,40',
        ], '23.4');
        total([
          'Total a pagar | 24,60',
          'IVA 23% | 20,00 | 4,60',
          'Ganho hoje | 0,40',
          'Total | 0,40',
        ], '24.6');
      });

      test('is the smaller one when what lies between them is printed', () {
        total([
          'Total | 40,00',
          'Vale | -10,00',
          'Total | 30,00',
          'MB | 30,00',
        ], '30');
        total(['Total | 40,00', 'Desconto | 5,00', 'Total | 35,00'], '35');
      });

      test('is to check when nothing says why a later one is smaller', () {
        total(
          ['Total | 40,00', 'Total | 0,85'],
          '0.85',
          why: ReceiptCheckReason.otherAmount,
          other: '40',
        );
        // A row that is passed over after it takes no doubt away.
        total(
          ['Total | 40,00', 'Total | 0,85', 'Total em cartao | 0,01'],
          '0.85',
          why: ReceiptCheckReason.otherAmount,
          other: '40',
        );
        // Printed again, but as the card's new balance.
        total([
          'TOTAL | 23,40',
          'Visa | 23,40',
          'Total | 0,40',
          'Novo saldo | 0,40',
        ], '23.4');
      });

      test('is not a row of the table under a heading that says Total', () {
        total([
          'TOTAL | 23,40',
          'Base | Quota | Total',
          '10,00 | 0,60 | 10,60',
        ], '23.4');
        // Its rows run together on a slanted photo.
        total([
          'TOTAL | 23,40',
          'Base | Quota | Total',
          '10,00 | 9,00 | 0,60 | 2,07 | 10,60 | 11,07',
        ], '23.4');
        total([
          'TOTAL | 24,60',
          'IVA INCLUIDO',
          'Base | Total',
          '23% | 20,00 | 4,60',
        ], '24.6');
      });

      test('is what the VAT table makes when its own row is lost', () {
        total(
          [
            'TOTAL | X-35',
            'NUMERARIO | 25,00',
            'TROCO | 0,40',
            'IVA INCLUIDO',
            'Base | Total',
            '23% | 20,00 | 4,60',
          ],
          '24.6',
          why: ReceiptCheckReason.largestAmount,
        );
      });

      test('is what every row of the VAT table makes, not its first', () {
        total(
          [
            for (final x in ['7,20', '8,00', '9,40', '5,60', '5,00'])
              'Artigo | $x',
            'TOTAL | X-35',
            'NUMERARIO | 40,00',
            'TROCO | 4,80',
            'IVA INCLUIDO',
            'Base | Total',
            '23% | 20,00 | 4,60 | 24,60',
            '6% | 10,00 | 0,60 | 10,60',
          ],
          '35.2',
          why: ReceiptCheckReason.largestAmount,
        );
      });

      test('is to check when more was paid under it', () {
        total(
          ['Artigo | 30,60', 'TOTAL | 0,60', 'CARTAO | 30,60 | EUR'],
          '0.6',
          why: ReceiptCheckReason.otherAmount,
          other: '30.6',
        );
        total(
          ['TOTAL | 0,60', '30,60 | EUR', 'CARTAO'],
          '0.6',
          why: ReceiptCheckReason.otherAmount,
          other: '30.6',
        );
        // Cash is often more, so it speaks only when another row says it too.
        total(
          [
            'TOTAL | 4,00',
            'Itens: 4',
            'DINHEIRO | 9,00',
            '0% | 0,00 | 9,00 | 9,00',
          ],
          '4',
          why: ReceiptCheckReason.otherAmount,
          other: '9',
        );
        // With its change or a tip between them, the payment agrees.
        total(['TOTAL | 12,60', 'MB | 20,00', 'Resto | 7,40'], '12.6');
        total(['TOTAL | 12,60', 'Tip | 2,40', 'Visa | 15,00'], '12.6');
        total(['TOTAL | 12,60', 'Em aberto | 12,60', 'MB | 20,00'], '12.6');
        total(['Menu | 12,60', 'TOTAL | 12,60', 'Visa | 15,10'], '12.6');
        total(['Totalt | 200 kr', 'Kort | 200 kr', 'Kort | 250.50'], '200');
        // Cash is rounded, and so its change is.
        total([
          'Totaal | 12,37',
          'Contant | 20,00',
          'Betaald | 20,00',
          'Terug | 7,65',
        ], '12.37');
        total(['Totaal | 12,37', 'Pin | 20,00', 'Terug | 7,65'], '12.37');
        total([
          'Totalt | 126,40',
          'Kontant | 200,00',
          'Mottatt | 200,00',
          'Tilbake | 74,00',
        ], '126.4');
      });

      test('is to check when the VAT is of more, and nothing says why', () {
        const table = ['IVA 23%', '23% | 20,00 | 4,60 | 24,60'];
        total(
          ['TOTAL | 3,60', ...table],
          '3.6',
          why: ReceiptCheckReason.otherAmount,
          other: '24.6',
        );
        for (final off in [
          'Desconto | 95%',
          'Vale | -5,00',
          'Artigos | 24,60',
          'Oferta | 21,00',
        ]) {
          total([off, 'TOTAL | 3,60', ...table], '3.6');
        }
        // Rounded for cash.
        total(['TOTAL | 24,55', ...table], '24.55');
        // Two deductions with no minus.
        total([
          'Gutschein | 5,00',
          'Gutschein | 3,00',
          'Summe | 32,00',
          'MwSt 19% | 33,61 | 6,39',
        ], '32');
        total([
          'Promo | -10,00',
          'Promo | -11,50',
          'TOTAL | 3,60',
          ...table,
        ], '3.6');
        // The lines of an invoice, with the table of them above the total.
        total([
          'TAX INVOICE',
          '20% | 100.00 | 20.00 | 120.00',
          '10% | 63.64 | 6.36 | 70.00',
          'VAT summary',
          '20% | 100.00 | 20.00',
          '10% | 63.64 | 6.36',
          'Total | 190.00',
        ], '190');
      });

      test('is not doubted for what is no payment', () {
        for (final row in [
          'Dinheiro | 50,00',
          'Paid | 50,00',
          'Saldo do cartao | 127,50',
          'Card limit | 5000,00',
          'Win a 1000,00 gift card',
          'Visa 05.12.2026 kl 14.30',
          'girocard gueltig bis 12.28',
          'Data used 512.50 MB',
          '512.50 MB used',
          'Contactless card up to 100.00',
          'Carte fidelite 15,20',
          'Capital Social | 50 000,00',
          '05.12.2026 kl 14.30',
          'Aberto 8.00 - 22.00',
          'POS v12.50',
          'Tel. 044.123.45.67',
          'USD | 58,50',
        ]) {
          total(['TOTAL | 4,50', row], '4.5');
        }
        total(['Total | 1,080', 'Card 48213'], '1080', company: 'JPY');
      });

      test('is the amount due, whatever came off the one above it', () {
        total([
          'Summe | 40,00',
          'Gutschein | -5,00',
          'Gutschein | -3,00',
          'Zu zahlen | 32,00',
          'EC | 32,00',
          'MwSt 19% | 33,61 | 6,39',
        ], '32');
        total([
          'Total TTC | 22,00',
          'Ticket | 9,00',
          'Ticket | 11,50',
          'Net a payer | 1,50',
          'TVA 10% | 20,00 | 2,00',
        ], '1.5');
        total([
          'Total | 40,00',
          'Vale | -38,00',
          'Total | 2,00',
          'IVA 23% | 32,52 | 7,48',
        ], '2');
        total([
          'Total | 50,00',
          'Coupon 95%',
          'Total | 2,50',
          'Visa | 2,50',
        ], '2.5');
        total(['Total | 50,00', 'Discount 10%', 'Total | 45,00'], '45');
        total([
          'Total TTC | 22,00',
          'Ticket resto',
          'Net a payer | 1,50',
          'TVA 10% | 20,00 | 2,00',
        ], '1.5');
        total([
          'Total | 40,00',
          'Vale | -38,00',
          'Saldo do vale | 12,00',
          'Total | 2,00',
          'IVA 23% | 32,52 | 7,48',
        ], '2');
        // Two gift cards, and no word for the amount due.
        total([
          'Total | 60,00',
          'Gift card | -30,00',
          'Gift card | -25,00',
          'Total | 5,00',
          'VAT 20% | 50,00 | 10,00',
        ], '5');
        // Nothing says why: the row that names what is due is enough.
        total([
          'Total TTC | 22,00',
          'Net a payer | 1,50',
          'TVA 10% | 20,00 | 2,00',
        ], '1.5');
        // What came off is printed, in one place or in parts.
        total([
          'Total | 40,00',
          'Total | 2,00',
          'Ja entregue | 38,00',
          'IVA 23% | 32,52 | 7,48',
        ], '2');
        total([
          'Total | 40,00',
          'Promo | 20,00',
          'Oferta | 17,50',
          'Total | 2,50',
          'IVA 23% | 32,52 | 7,48',
        ], '2.5');
        // A VAT table, a subtotal or a balance between them changes nothing.
        total([
          'Total | 1200,00',
          'IVA 20% | 1000,00 | 200,00',
          'Acconto | 600,00',
          'Acconto | 500,00',
          'Total em falta | 100,00',
        ], '100');
        total([
          'Total | 40,00',
          '90% staff discount',
          'Total | 4,00',
          'VAT 20% | 33,33 | 6,67',
        ], '4');
        // The larger one was paid, and a discount is only spoken of.
        total([
          'TOTAL | 23,40',
          'Visa | 23,40',
          'Desconto em cartao | 2,00',
          'Total | 0,40',
        ], '23.4');
        total(['Total litres | 52.30', 'Total | 45'], '45');
        total(['Totalt | 100,40', 'Avrundning', 'Totalt | 100 kr'], '100');
        total([
          'Totaal | 40,02',
          'Te betalen | 40,00',
          'Contant | 50,00',
          'Terug | 10,00',
        ], '40');
      });

      test('can be on a row that names the card, or counts what it is for', () {
        total(['Total | 40,00', 'Remise | -5,00', 'Total carte | 35,00'], '35');
        total([
          'Summe | 40,00',
          'Trinkgeld | 5,00',
          'Summe Karte | 45,00',
        ], '45');
        total(['Almoco | 45,00', 'Total 3 artigos | 45'], '45');
        total(['Totalt 3 varor | 200 kr'], '200', company: 'SEK');
        total(['TOTAL | 23,40 | 14 itens'], '23.4');
        total(['TOTAL | 3.00 UNIDADES | 45.000'], '45000');
        total(['Total unidades 3.00 | 45.000'], '45000');
        total(['Totalt antal 2,5 | 450 kr'], '450', company: 'SEK');
        total(['Total varer | 245 kr'], '245', company: 'SEK');
        total(['Total articulos | 45.000'], '45000');
        total(['Total | 45.000 articulos'], '45000');
        total(['Total | 45000 articulos'], '45000');
      });

      test('is not the table when a larger amount was no cash', () {
        total(
          [
            'Crisps | 12.00',
            'Milk | 3.00',
            'TO7AL | 15.00',
            'Visa | 15.00',
            'VAT',
            '20% | 10.00 | 2.00',
          ],
          '15',
          why: ReceiptCheckReason.largestAmount,
          company: 'GBP',
        );
      });

      test('is not the table when what was paid is no cash', () {
        total(
          [
            'Kaffee | 12,00',
            'Brot | 3,00',
            'SUMM3 | l5,O0',
            'Bezahlt | 15,00',
            'MwSt',
            '20% | 10,00 | 2,00',
          ],
          '15',
          why: ReceiptCheckReason.largestAmount,
        );
      });

      test('can stand under three headings', () {
        total(['Food | Drinks | Total', '30.00 | 12.00 | 42.00'], '42');
        total([
          'Total covers | 2.00',
          'Food | Drinks | Total',
          '30.00 | 12.00 | 42.00',
        ], '42');
        total([
          'Total covers | 2,00',
          'Base | Quota | Total',
          '30,00 | 6,00 | 36,00',
        ], '36');
        total([
          'Food | Drinks | Total',
          '30.00 | 12.00 | 42.00',
          'Adults | Kids | Total',
          '20.00 | 10.00 | 30.00',
        ], '30');
        total([
          'Total litres | 52.30',
          'Litres | Price | Total',
          '20.00 | 1.799 | 35.98',
        ], '35.98');
        total([
          'IVA',
          'Base | Cuota | Total',
          '21% | 100,00 | 21,00 | 121,00',
          'Efectivo | 150,00',
        ], '121');
      });

      test('keeps its decimals on a till that prints three', () {
        total([
          'Livro | 15,00',
          'IVA | 23,00% | 12,20 | 2,80',
          'Liquido | 12,200',
          'Imposto | 2,800',
          'Total a pagar | 15,000',
        ], '15');
        // Two coffees at a thousand each: a round quantity is no evidence.
        total([
          '1.00 | Pan | 1.000',
          '2.00 | Cafe | 2.000',
          'TOTAL | 12.500',
        ], '12500');
        // Thousands: nothing is printed both ways, or only one amount is.
        total(['Mesa | 10,000', 'Total | 10,000'], '10000');
        total(['Un. | 1,00', 'Mesa | 1,000', 'Total | 1,000'], '1000');
        total([
          'Pen | 1.00',
          'Ink | 2.00',
          'Desk | 1,000',
          'Lamp | 2,000',
          'Total | 3,003.00',
        ], '3003');
        // Nor where both separators are used for decimals.
        total([
          'Pen | 1,50',
          'Ink | 2,25',
          'Cap | 3.50',
          'Lamp | 1,500',
          'Total | 2,250',
        ], '2250');
        total(['A | 1.000', 'B | 2.000', 'Total | 3.000'], '3', company: 'KWD');
      });
    });

    group('what the tax lines say stands when the sums hold', () {
      reads(
        'CGST and SGST on one base',
        [
          'Subtotal | 100.00',
          'CGST 2.5% | 100.00 | 2.50',
          'SGST 2.5% | 100.00 | 2.50',
          'Total | 105.00',
        ],
        company: 'INR',
        total: '105',
        totalsMatch: true,
        taxes: ['CGST 2.5% 2.5', 'SGST 2.5% 2.5'],
      );
      reads(
        'GST and QST on one base',
        [
          'Subtotal | 100.00',
          'GST 5% | 100.00 | 5.00',
          'QST 9.975% | 100.00 | 9.98',
          'Total | 114.98',
        ],
        company: 'CAD',
        total: '114.98',
        totalsMatch: true,
        taxes: ['GST 5% 5', 'QST 9.975% 9.98'],
      );
      reads(
        'a PST with no rate beside a GST with its base',
        [
          'Subtotal | 100.00',
          'GST 5% | 100.00 | 5.00',
          'PST | 7.00',
          'Total | 112.00',
        ],
        company: 'CAD',
        total: '112',
        totalsMatch: true,
        taxes: ['GST 5% 5', 'PST 7'],
      );
      reads(
        'state and city tax on part of the bill',
        [
          'Subtotal | 50.00',
          'STATE TAX 6% | 40.00 | 2.40',
          'CITY TAX 2% | 40.00 | 0.80',
          'Total | 53.20',
        ],
        company: 'USD',
        total: '53.2',
        totalsMatch: true,
        taxes: ['TAX 6% 2.4', 'TAX 2% 0.8'],
      );
      reads(
        'the customer copy in the same photo',
        [
          'TOTAL | 24.00',
          'VAT 20% | 20.00 | 4.00',
          'CUSTOMER COPY',
          'TOTAL | 24.00',
          'VAT 20% | 20.00 | 4.00',
        ],
        company: 'GBP',
        total: '24',
        totalsMatch: true,
        taxes: ['VAT 20% 4'],
      );
      reads(
        'invoice lines with their own VAT',
        [
          'TAX INVOICE',
          'Item | VAT | Net | Tax | Gross',
          'Hosting | 20% | 100.00 | 20.00 | 120.00',
          'Domain | 20% | 100.00 | 20.00 | 120.00',
          'Subtotal | 200.00',
          'VAT 20% | 40.00',
          'Total | 240.00',
        ],
        company: 'GBP',
        total: '240',
        totalsMatch: true,
        taxes: ['VAT 20% 40'],
      );
      reads(
        'an invoice line at the rate CGST and SGST make together',
        [
          'TAX INVOICE',
          'Item | GST | Taxable | Tax | Total',
          'Widget | 18% | 100.00 | 18.00 | 118.00',
          'Subtotal | 100.00',
          'CGST 9% | 9.00',
          'SGST 9% | 9.00',
          'Total | 118.00',
        ],
        company: 'INR',
        total: '118',
        totalsMatch: true,
        taxes: ['CGST 9% 9', 'SGST 9% 9'],
      );
    });

    group('gross before net', () {
      // At a low rate the tax is as near to the rate of the gross.
      reads(
        'one low rate',
        [
          'Total CHF | 15.00',
          'Kreditkarte | 15.00',
          'Punktestand | 320.50',
          'MwSt | Brutto | Netto | Betrag',
          '2.6% | 15.00 | 14.62 | 0.38',
        ],
        company: 'EUR',
        total: '15',
        totalsMatch: true,
        taxes: ['MWST 2.6% 0.38'],
      );
      reads(
        'two rates',
        [
          'Total | 27.00',
          'MwSt | Brutto | Netto | Betrag',
          '2.6% | 5.00 | 4.87 | 0.13',
          '8.1% | 22.00 | 20.35 | 1.65',
        ],
        company: 'EUR',
        total: '27',
        totalsMatch: true,
        taxes: ['MWST 2.6% 0.13', 'MWST 8.1% 1.65'],
      );
    });

    reads(
      'a row per rate, the tax before the base, and a closing total a cent off',
      [
        'Markt Beispiel',
        'SUMME | 25,01',
        'MwSt | Betrag | Netto',
        'A 23% | 2,81 | 12,20',
        'B 13% | 1,15 | 8,85',
        'SUMME | 3,97 | 21,05',
      ],
      company: 'EUR',
      total: '25.01',
      totalsMatch: true,
      taxes: ['MWST 23% 2.81', 'MWST 13% 1.15'],
    );
    reads(
      'a 0% row, so its closing total is more than the taxed part',
      [
        'TOTAL | 17.00',
        'VAT rate | Net | VAT',
        '20% | 10.00 | 2.00',
        '0% | 5.00 | 0.00',
        'Total | 15.00 | 2.00',
      ],
      company: 'GBP',
      total: '17',
      taxes: ['VAT 20% 2'],
    );
    reads(
      'a city tax outside the VAT stays',
      [
        'Room | 120.00',
        'City tax | 4.50',
        'Total | 124.50',
        'VAT 20% | 100.00 | 20.00',
      ],
      company: 'EUR',
      total: '124.5',
      totalsMatch: true,
      taxes: ['TAX 4.5', 'VAT 20% 20'],
    );
    reads(
      'a cash rounding under the total is not a sum that fails',
      [
        'Totaal | 40,02',
        'Afronding | -0,02',
        'Te betalen | 40,00',
        'BTW 21% | 33,07 | 6,95',
      ],
      company: 'EUR',
      total: '40',
      taxes: ['BTW 21% 6.95'],
    );
    reads(
      'something untaxed on the receipt is not a sum that fails',
      ['TOTAL | 45,00', 'Taxa | Base | IVA', '23,00% | 32,52 | 7,48'],
      company: 'EUR',
      total: '45',
      taxes: ['IVA 23% 7.48'],
    );
    reads(
      'a rate printed again beside the total keeps the tax it had',
      ['IVA 23,00% | 7,48', 'SUBTOTAL IVA 23,00% | 40,00', 'TOTAL | 40,00'],
      company: 'EUR',
      total: '40',
      taxes: ['IVA 23% 7.48'],
    );

    group('a tax said more than once is one tax', () {
      reads(
        'a line per rate, and the table under another name',
        [
          'MwSt 19% | 1,90',
          'MwSt 7% | 0,70',
          'Summe | 22,60',
          'Satz | Netto | Steuer',
          '19% | 10,00 | 1,90',
          '7% | 10,00 | 0,70',
        ],
        company: 'EUR',
        total: '22.6',
        totalsMatch: true,
        taxes: ['MWST 19% 1.9', 'MWST 7% 0.7'],
      );
      reads(
        'CGST and SGST, and a summary at their rates together',
        [
          'Subtotal | 99.66',
          'CGST 9% | 8.97',
          'SGST 9% | 8.97',
          'Round off | 0.40',
          'Total | 118.00',
          'GST Summary',
          '18% | 99.66 | 17.94',
        ],
        company: 'INR',
        total: '118',
        totalsMatch: false,
        taxes: ['CGST 9% 8.97', 'SGST 9% 8.97'],
      );
      reads(
        'a line that sums the others',
        [
          'Subtotal | 20.00',
          'State tax | 1.20',
          'City tax | 0.60',
          'Total Taxes | 1.80',
          'Total | 21.80',
        ],
        company: 'USD',
        total: '21.8',
        totalsMatch: true,
        taxes: ['TAX 1.2', 'TAX 0.6'],
      );
      reads(
        'the same, named like them',
        [
          'Subtotal | 49.49',
          'IVA | 2,64',
          'IVA | 3,69',
          'Total IVA | 6,33',
          'TOTAL | 55,82',
        ],
        company: 'EUR',
        total: '55.82',
        totalsMatch: true,
        taxes: ['IVA 2.64', 'IVA 3.69'],
      );
      reads(
        'one tax and Total Taxes',
        ['VAT | 4.00', 'Total Taxes | 4.00', 'Total | 24.00'],
        company: 'GBP',
        total: '24',
        taxes: ['VAT 4'],
      );
    });

    group('two taxes that look like one and its sum', () {
      reads(
        'Total CGST and Total SGST, always equal',
        [
          'Taxable value | 100.00',
          'Total CGST | 9.00',
          'Total SGST | 9.00',
          'Grand Total | 118.00',
        ],
        company: 'INR',
        total: '118',
        taxes: ['CGST 9', 'SGST 9'],
      );
      reads(
        'the same with a subtotal',
        [
          'Subtotal | 100.00',
          'Total CGST | 9.00',
          'Total SGST | 9.00',
          'Grand Total | 118.00',
        ],
        company: 'INR',
        total: '118',
        totalsMatch: true,
        taxes: ['CGST 9', 'SGST 9'],
      );
      reads(
        'a state tax as large as the two under it',
        [
          'State tax | 2.00',
          'County tax | 1.50',
          'City tax | 0.50',
          'Total | 54.00',
        ],
        company: 'USD',
        total: '54',
        taxes: ['TAX 2', 'TAX 1.5', 'TAX 0.5'],
      );
      reads(
        'a line per tax that opens with the word for taxes',
        [
          'Impuesto IVA 21% | 21,00',
          'Impuesto IVA 10% | 1,00',
          'Total | 132,00',
        ],
        company: 'EUR',
        total: '132',
        taxes: ['IVA 21% 21', 'IVA 10% 1'],
      );
      reads(
        'the same with no other name',
        ['Impuesto 21% | 21,00', 'Impuesto 10% | 1,00', 'Total | 132,00'],
        company: 'EUR',
        total: '132',
        taxes: ['TAX 21% 21', 'TAX 10% 1'],
      );
    });

    group('a subtotal that holds the tax already is no sum that fails', () {
      reads(
        'a service charge over a VAT table',
        [
          'Subtotal | 48.00',
          'Service charge | 6.00',
          'Total | 54.00',
          'VAT rate | Net | VAT | Gross',
          '20% | 40.00 | 8.00 | 48.00',
        ],
        company: 'GBP',
        total: '54',
        taxes: ['VAT 20% 8'],
      );
      reads(
        'the tax printed under the total',
        [
          'Subtotal | 24,20',
          'Servicio | 2,00',
          'Total | 26,20',
          'Impuestos | 4,20',
        ],
        company: 'EUR',
        total: '26.2',
        taxes: ['TAX 4.2'],
      );
      reads(
        'but printed above it, it is checked',
        ['Subtotal | 40.00', 'Taxes | 8.00', 'Total | 45.00'],
        company: 'CAD',
        total: '45',
        totalsMatch: false,
        taxes: ['TAX 8'],
      );
    });

    reads(
      'two rates on a row are two taxes, and neither alone is read',
      [
        'Total | 21.00',
        'HSN | Taxable | CGST | SGST | Total',
        '9963 | 20.00 | 2.5% 0.50 | 2.5% 0.50 | 21.00',
      ],
      company: 'INR',
      total: '21',
      taxes: [],
    );
    reads(
      'two rows at one rate, for two taxes',
      [
        'Subtotal | 100.00',
        'TOTAL | 118.00',
        'GST | Net | Amount',
        '9% | 100.00 | 9.00',
        '9% | 100.00 | 9.00',
        'Total | 100.00 | 18.00',
      ],
      company: 'INR',
      total: '118',
      totalsMatch: true,
      taxes: ['GST 9% 18'],
    );
    reads(
      'a tax of a few cents counts beside a surer row',
      [
        'TOTAL | 13.08',
        'Rate | Net | VAT',
        'A 20% | 9.50 | 1.90',
        'B 5% | 1.60 | 0.08',
      ],
      company: 'GBP',
      total: '13.08',
      totalsMatch: true,
      taxes: ['VAT 20% 1.9', 'VAT 5% 0.08'],
    );

    // A surcharge, a discount and a tip are rates of an amount too.
    for (final line in [
      'Card surcharge 1.5% | 40.00 | 0.60',
      '10% OFF | 40.00 | 4.00',
      'Auto Grat 18% | 40.00 | 7.20',
      'Service 12.5% | 40.00 | 5.00',
      'Late fee 5% | 40.00 | 2.00',
    ]) {
      reads(
        'not a tax: $line',
        ['GST included | 3.64', line, 'Total | 40.00'],
        company: 'AUD',
        total: '40',
        taxes: ['GST 3.64'],
      );
    }
  });

  group('taxes, as a word', () {
    ReceiptScan read(List<String> lines, String company) => parseReceiptText(
      [
        for (final (i, line) in lines.indexed)
          for (final (j, part) in line.split('|').indexed)
            OcrFragment(
              part.trim(),
              0.05 + j * 0.2,
              0.02 + i * 0.05,
              0.15,
              0.02,
            ),
      ],
      ReceiptParseContext(
        today: today,
        currencies: currencies,
        companyCurrency: currencies.firstWhere((c) => c.code == company),
      ),
    );
    void check(
      List<String> lines,
      String company,
      String total,
      List<String> tax,
    ) {
      final s = read(lines, company);
      expect(s.total?.value.toString(), total, reason: '$lines');
      expect(s.total?.confidence, ReceiptConfidence.sure, reason: '$lines');
      expect([for (final t in s.taxes) '${t.amount}'], tax, reason: '$lines');
    }

    test('names a tax only where it is the tax', () {
      check(
        ['Subtotal | 20.00', 'Total Taxes | 1.80', 'Total | 21.80'],
        'USD',
        '21.8',
        ['1.8'],
      );
      check(
        ['Subtotal before taxes | 40.00', 'Taxes | 5.00', 'Total | 45.00'],
        'CAD',
        '45',
        ['5'],
      );
      check(
        [
          'Total antes de impuesto | 100,00',
          'Impuesto | 21,00',
          'Total | 121,00',
        ],
        'EUR',
        '121',
        ['21'],
      );
      check(
        ['TOTAL TAXES COMPRISES | 45,00', 'Especes | 50,00'],
        'EUR',
        '45',
        [],
      );
      check(['Total (includes all taxes) | 35.00'], 'USD', '35', []);
      check(['Total con impuesto | 121,00'], 'EUR', '121', []);
      check(
        ['Total room and taxes | 445.00', 'Visa | 445.00'],
        'USD',
        '445',
        [],
      );
    });

    test('a whole number is a tax where the receipt prints no cents, or the '
        'sums say so', () {
      check(
        ['TOTAL | 171.500', 'IVA 19% | 19.000', 'IVA 5% | 2.500'],
        'EUR',
        '171500',
        ['19000', '2500'],
      );
      check(
        ['CGST 9% | 90', 'SGST 9% | 90', 'Total | 1180'],
        'INR',
        '1180',
        ['90', '90'],
      );
      check(['Totalt | 100 kr', 'Moms | 20'], 'SEK', '100', ['20']);
      check(['Net | 20.00', 'VAT | 4', 'Total | 24.00'], 'GBP', '24', ['4']);
      // Two guests.
      check(
        ['Chk 2210 Gst 2', 'Subtotal | 20.00', 'Tax | 1.80', 'Total | 21.80'],
        'USD',
        '21.8',
        ['1.8'],
      );
    });
  });

  test('a short date with its year after an apostrophe', () {
    for (final line in ["Oct05'26 10:23AM", "Oct 5 '26", 'Oct05’26']) {
      final s = parseReceiptText([
        const OcrFragment('Diner', 0.1, 0.1, 0.2, 0.02),
        OcrFragment(line, 0.1, 0.2, 0.3, 0.02),
      ], ReceiptParseContext(today: today, currencies: currencies));
      expect(s.date?.value.toIso(), '2026-10-05', reason: line);
    }
  });

  test('an apostrophe year is a vintage when the receipt has a date', () {
    final s = parseReceiptText(const [
      OcrFragment("Rioja Set 3 '26", 0.1, 0.1, 0.3, 0.02),
      OcrFragment('21/10/2026', 0.1, 0.2, 0.3, 0.02),
    ], ReceiptParseContext(today: today, currencies: currencies));
    expect(s.date?.value.toIso(), '2026-10-21');
  });

  group('rebuildRows', () {
    test('a label and an amount on one printed line meet again, whatever '
        'order the engine returned them in', () {
      // ML Kit's shape: every label, then every amount.
      final rows = rebuildRows([
        const OcrFragment('SUBTOTAL', 0.05, 0.50, 0.2, 0.03),
        const OcrFragment('TOTAL', 0.05, 0.55, 0.2, 0.03),
        const OcrFragment('13.67', 0.80, 0.501, 0.1, 0.03),
        const OcrFragment('14.23', 0.80, 0.552, 0.1, 0.03),
      ]);
      expect(rows.map((r) => r.text), ['SUBTOTAL 13.67', 'TOTAL 14.23']);
    });

    test('a slanted line still forms one row', () {
      final rows = rebuildRows([
        const OcrFragment('TOTAL', 0.05, 0.50, 0.2, 0.03),
        const OcrFragment('14.23', 0.80, 0.512, 0.1, 0.03),
        const OcrFragment('VISA', 0.05, 0.56, 0.2, 0.03),
      ]);
      expect(rows.map((r) => r.text), ['TOTAL 14.23', 'VISA']);
    });
  });

  group('amounts', () {
    ReceiptScan parse(String total, {String company = 'USD'}) =>
        parseReceiptRows(
          [
            ReceiptRow([OcrFragment('Total $total', 0, 0, 1, 0.1)]),
          ],
          ReceiptParseContext(
            today: today,
            currencies: currencies,
            companyCurrency: currencies.firstWhere((c) => c.code == company),
          ),
        );

    test('both decimal styles, and every grouping a till prints', () {
      expect(parse('1,234.56').total?.value, Decimal.parse('1234.56'));
      expect(parse('1.234,56').total?.value, Decimal.parse('1234.56'));
      expect(parse('1 234,56').total?.value, Decimal.parse('1234.56'));
      expect(parse("1'234.56").total?.value, Decimal.parse('1234.56'));
      expect(parse('12,50').total?.value, Decimal.parse('12.5'));
      expect(parse('12').total?.value, Decimal.parse('12'));
    });

    test('the currency decides how many decimals there are', () {
      expect(
        parse('1,280', company: 'JPY').total?.value,
        Decimal.parse('1280'),
      );
      expect(
        parse('3.250', company: 'KWD').total?.value,
        Decimal.parse('3.25'),
      );
    });
  });

  group('rows that only look like something', () {
    ReceiptScan rows(List<String> lines, {String company = 'USD'}) =>
        parseReceiptRows(
          [
            for (var i = 0; i < lines.length; i++)
              ReceiptRow([OcrFragment(lines[i], 0, i * 0.1, 1, 0.05)]),
          ],
          ReceiptParseContext(
            today: today,
            currencies: currencies,
            companyCurrency: currencies.firstWhere((c) => c.code == company),
          ),
        );

    test('a quantity column is not a thousands group', () {
      expect(
        rows(['HOTEL', 'ROOM 2 189.00', 'BAR 1 12.00']).total?.value,
        Decimal.parse('189'),
      );
      // A comma decimal still takes a space as grouping.
      expect(
        rows(['Total 1 234,56'], company: 'EUR').total?.value,
        Decimal.parse('1234.56'),
      );
    });

    test('a refund total is left blank, not read as a positive', () {
      expect(rows(['RETURN', 'Total -49.99']).total, isNull);
    });

    test('a dotted phone number is no date', () {
      expect(rows(['Tel 01.02.25.67.89', 'Total 5.00']).date, isNull);
    });

    test('a tax heading or identifier is no tax', () {
      expect(rows(['TAX INVOICE 0042', 'Total 5.00']).taxes, isEmpty);
      expect(rows(['VAT: GB 220 4302 31', 'Total 95.00']).taxes, isEmpty);
    });

    test('the same unrated tax printed twice is one tax', () {
      expect(rows(['Tax 0.56', 'Total 14.23', 'Tax 0.56']).taxes, hasLength(1));
    });

    test('a Turkish %18 is a rate', () {
      expect(
        rows([
          'KDV %18 1,80',
          'Toplam 11,80',
        ], company: 'TRY').taxes.single.rate,
        Decimal.parse('18'),
      );
    });

    test('month abbreviations a till prints', () {
      for (final (line, month) in [
        ('Mar 15, 2026', 3),
        ('15 MAR 2026', 3),
        ('15/Mar/2026', 3),
        ('15MAR26', 3),
        ('3. Mär 2026', 3),
        ('12 janv. 2026', 1),
        ('5 dic 2025', 12),
      ]) {
        expect(rows([line]).date?.value.month, month, reason: line);
      }
    });
  });

  group('subtotal and why a value needs checking', () {
    ReceiptScan rows(List<String> lines, {String company = 'USD'}) =>
        parseReceiptRows(
          [
            for (var i = 0; i < lines.length; i++)
              ReceiptRow([OcrFragment(lines[i], 0, i * 0.1, 1, 0.05)]),
          ],
          ReceiptParseContext(
            today: today,
            currencies: currencies,
            companyCurrency: currencies.firstWhere((c) => c.code == company),
          ),
        );

    test('a SUBTOTAL or NET row is read, never above the total', () {
      final s = rows(['SUBTOTAL 13.10', 'TAX 8.625% 1.13', 'TOTAL 14.23']);
      expect(s.subtotal, Decimal.parse('13.10'));
      expect(
        rows(['Net 10.00', 'VAT 2.00', 'Total 12.00']).subtotal,
        Decimal.parse('10.00'),
      );
      // "Net à payer" is the total, not a net.
      expect(rows(['Net a payer 12.00']).subtotal, isNull);
      // A VAT summary row's tax is never the subtotal. What it was charged on
      // is, when the two make the total, and only then.
      expect(
        rows(['VAT 20% net 10.00 2.00', 'Total 12.00']).subtotal,
        Decimal.parse('10.00'),
      );
      expect(rows(['VAT 20% net 10.00 2.00', 'Total 15.00']).subtotal, isNull);
      expect(rows(['Subtotal 99.00', 'Total 12.00']).subtotal, isNull);
    });

    test('payment terms are not the subtotal', () {
      // `Net 30` is the terms: a whole number, and below the total.
      final s = rows([
        'Subtotal 100.00',
        'Tax 8% 8.00',
        'Total 108.00',
        'Terms: Net 30',
      ]);
      expect(s.subtotal, Decimal.parse('100.00'));
      expect(rows(['Tax 8% 8.00', 'Total 108.00', 'Net 30']).subtotal, isNull);
      // Nor is a NET row printed under the total.
      expect(rows(['Total 12.00', 'Net 10.00']).subtotal, isNull);
    });

    test('a guessed total says why', () {
      expect(
        rows(['COFFEE', 'LATTE 4.50', 'MUFFIN 3.25']).total?.reason,
        ReceiptCheckReason.largestAmount,
      );
      expect(
        rows(['TOTAL 14.23', 'TIP']).total?.reason,
        ReceiptCheckReason.emptyTip,
      );
      expect(rows(['TOTAL 14.23']).total?.reason, isNull);
    });

    test('a date that reads both ways keeps the other reading', () {
      final d = rows(['DATE 03/04/${today.year}', 'TOTAL 1.00']).date!;
      expect(d.reason, ReceiptCheckReason.ambiguousDate);
      expect(d.alternative, isNotNull);
      expect(d.alternative, isNot(d.value));
    });
  });

  // Every shop, street and number here is made up.
  group('the shop is named only by a row that can be its name:', () {
    String? shop(List<String> rows) {
      final fragments = <OcrFragment>[];
      for (final (i, row) in rows.indexed) {
        for (final (j, text) in row.split(' | ').indexed) {
          fragments.add(OcrFragment(text, j * .3, i * .03, .2, .02));
        }
      }
      return parseReceiptText(
        fragments,
        const ReceiptParseContext(
          today: Date(2026, 1, 5),
          dateOrder: DateOrder.dmy,
          currencies: [],
          companyCurrency: null,
        ),
      ).vendorName;
    }

    test('a town is not', () {
      expect(shop(['SPRINGFIELD, IL', 'Blue Heron']), isNull);
      expect(shop(['SPRINGFIELD, IL 627O1', 'Blue Heron']), isNull);
      expect(shop(['ROCCAVERDE (VR)', 'Sala Verde']), isNull);
      expect(shop(['*LISBOA*', 'Rua Azul 5', '1000-205 Lisboa']), isNull);
      // One letter misread.
      expect(shop(['LISBQA', 'Rua Azul 5, 1000-205 Lisboa']), isNull);
      expect(shop(['Berlin', '10115 Berlin']), isNull);
      // A short one a letter off is another word.
      expect(shop(['Pares', '75001 Paris']), 'Pares');
      expect(shop(['Springfield', 'Springfield, IL 62701']), isNull);
      // Nor the start of the street's name.
      expect(shop(['Harbour', '15200 Harbour View Rd']), isNull);
      // A name may hold one.
      expect(shop(['Lisboa Grill', '1000-205 Lisboa']), 'Lisboa Grill');
      expect(shop(['Berlin Döner', '10115 Berlin']), 'Berlin Döner');
      expect(shop(['Smith & Co, Ltd']), 'Smith & Co, Ltd');
      expect(shop(['Heron', 'Heron Falls, IL 62701']), 'Heron');
      expect(shop(['Markthalle', '10115 Markthalle Berlin']), 'Markthalle');
      expect(shop(['10115 Berlin', 'Green Door']), isNull);
      // An article's code is no postcode.
      expect(shop(['Heron', '10012 Heron | 3.50']), 'Heron');
    });

    test("a street without its number, and a floor, aren't", () {
      expect(shop(['Harbour Blvd', 'Dine In']), isNull);
      expect(shop(['Blue Heron Lda 7C R/C']), isNull);
      expect(shop(['Blue Heron | 27 Harbour Blvd']), 'Blue Heron');
      expect(shop(['Blue Heron | 01/02/2026']), 'Blue Heron');
      expect(shop(['Blue Heron | Springfield, IL']), 'Blue Heron');
      expect(shop(['BLUE HERON - SPRINGFIELD, IL']), 'Blue Heron');
      expect(shop(['CAFE', 'Via Verde 5']), isNull);
      expect(shop(['Avó Maria 24']), 'Avó Maria 24');
      expect(shop(['Plaza 24 Horas']), 'Plaza 24 Horas');
      // It may stand over the name.
      expect(shop(['1520 Harbour St', 'Blue Heron']), 'Blue Heron');
      expect(shop(['27 Harbour Street', 'Blue Heron']), 'Blue Heron');
    });

    test('a heading is not, and the name follows it', () {
      for (final heading in [
        'PURCHASE',
        'DUPLICADO',
        'Place your',
        'Card here',
        'RESTAURANTE BAR',
        'ORDER CONFIRMATION',
        'Order 45',
        'Order No. 45',
        'Table 6',
        '05.01.2026 18.45',
        'Kvitto 05.01.2026 12.30',
        r'$12.50',
        'EUR 12,50',
        'Tél. 01 23 45 67 89',
        'Telefon: 030 123 4567',
        'Tel. 555 010 1234',
        '(555) 010-1234',
        'ABN 12 345 678 901',
        '10412 Harbour Way',
      ]) {
        expect(shop([heading, 'Blue Heron']), 'Blue Heron', reason: heading);
      }
      expect(
        shop(['RECEIPT', 'Order 45', 'Table 6', 'Blue Heron']),
        'Blue Heron',
      );
      expect(shop(['Station 6 Diner']), 'Station 6 Diner');
      expect(shop(['The Bar']), 'The Bar');
      expect(shop(['Bar 21']), 'Bar 21');
      expect(shop(['Station Grill']), 'Station Grill');
    });

    test('letters no name has are not', () {
      for (final misread in ['Gr0ve', 'Bel1', '0 Heron', 'Blu|eron', 'B rkt']) {
        expect(shop([misread, 'Green Door']), isNull, reason: misread);
      }
      for (final name in [
        "Mrs Heron's",
        'Dr. Heron Ltd',
        'Ash Tree Inc',
        '7-Eleven',
        'Studio 54',
        'KFC',
        'Heron Bbq',
        'Mr BBQ',
        'Konoba Krk',
        'Blue Heron (UK)',
      ]) {
        expect(shop([name]), name, reason: name);
      }
    });

    test('nothing under the shop\'s rows is, unless it proves itself', () {
      expect(shop(['Bel1', 'Tel. 555 010 1234', 'Green Door']), isNull);
      expect(shop(['Bel1', '(555) 010-1234', 'Green Door']), isNull);
      expect(shop(['Bel1', 'Server: Kim', 'Green Door']), isNull);
      expect(shop(['Bel1', '10115 Berlin', 'Green Door']), isNull);
      expect(shop(['27 Harbour Street', 'Table 6', 'Green Door']), isNull);
      expect(shop(['Bel1', 'Green Door #12']), 'Green Door');
      expect(shop(['Bel1', 'Green Door #4']), 'Green Door');
      expect(shop(['Bel1', 'Clerk #4']), isNull);
      expect(shop(['Bel1', 'Patient Account #1234']), isNull);
      expect(shop(['Pho #1 Heron']), 'Pho Heron');
      expect(
        shop(['Bel1', 'Green Door', 'www.greendoor.example.com']),
        'Green Door',
      );
      expect(
        shop(['Bel1', 'Green Door', 'hi@greendoor.example']),
        'Green Door',
      );
      for (final row in ['Tel. 555 010 1234', '(555) 010-1234']) {
        expect(shop(['27 Harbour Street', row, 'Green Door']), isNull);
      }
      // Too short to be sure of, and an address that is its own proof.
      expect(shop(['Bel1', 'Kim', 'www.kimono.example.com']), isNull);
      expect(shop(['Bel1', 'hello@greendoor']), isNull);
      // What was bought, by its price.
      expect(shop(['Soup | 4.50', 'Green Door']), isNull);
      expect(shop(['02.03.26', 'Green Door']), 'Green Door');
    });

    test('its number is no part of it', () {
      expect(shop(['HILLTOP DELI 2200415']), 'Hilltop Deli');
      expect(shop(['Hilltop Deli #12 | Spr1ngfield']), 'Hilltop Deli');
      expect(shop(['Hilltop Deli Check 88']), 'Hilltop Deli');
      expect(shop(['Hilltop Deli Check 2200415']), 'Hilltop Deli');
      expect(shop(['TAX ID 2200415', 'Hilltop Deli']), 'Hilltop Deli');
    });
  });

  group('cleanVendorName', () {
    test('a till line becomes a name', () {
      expect(cleanVendorName('SQ *BLUE BOTTLE #102'), 'Blue Bottle');
      expect(cleanVendorName('TST* Joe\'s Pizza'), "Joe's Pizza");
      expect(cleanVendorName('WHOLEFDS MKT 10234'), 'Wholefds Mkt');
      expect(cleanVendorName('Café Roma'), 'Café Roma');
      expect(cleanVendorName('#1234'), isNull);
      // `no` / `nr` / `store` are words, not the end of `BRUNO`.
      expect(cleanVendorName('PIZZERIA DA BRUNO 2'), 'Pizzeria Da Bruno 2');
      expect(cleanVendorName('CAFE MILANO 3'), 'Cafe Milano 3');
    });
  });

  test('dateOrderOf reads the company pattern', () {
    expect(dateOrderOf('dd/MM/yyyy'), DateOrder.dmy);
    expect(dateOrderOf('M/d/yyyy'), DateOrder.mdy);
    expect(dateOrderOf('yyyy-MM-dd'), DateOrder.ymd);
    expect(dateOrderOf('d. MMM yyyy'), DateOrder.dmy);
    expect(dateOrderOf('MMM d, yyyy'), DateOrder.mdy);
  });

  test('a page with nothing on it reads as nothing', () {
    final scan = parseReceiptText(
      const [],
      const ReceiptParseContext(today: today),
    );
    expect(scan.isEmpty, isTrue);
  });
}

String? _decimal(Object? v) =>
    v == null ? null : Decimal.parse(v as String).toString();
