import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/ensure_loaded_outcome.dart';
import 'package:admin/data/services/templates_api.dart';
import 'package:admin/domain/billing/draft_date.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_type.dart';
import 'package:admin/ui/features/billing_shared/email/billing_doc_email_screen.dart';
import 'package:admin/ui/features/billing_shared/email/draft_date_check.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart'
    show emptyInvoice;
import 'package:admin/ui/features/quotes/view_models/quote_edit_view_model.dart'
    show emptyQuote;
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';
import '../../shell/_shell_test_helpers.dart';

class _FakeTemplatesApi implements TemplatesApi {
  @override
  Future<TemplatePreview> render({
    required String template,
    required String subject,
    required String body,
    String entity = '',
    String entityId = '',
  }) async => TemplatePreview(
    subject: subject,
    body: body,
    wrapper: '',
    rawSubject: subject,
    rawBody: body,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeClients implements ClientRepository {
  _FakeClients(this.client);

  final Client? client;

  @override
  Future<EnsureLoadedOutcome> ensureLoaded({
    required String companyId,
    required String id,
  }) async => EnsureLoadedOutcome.cached;

  @override
  Stream<Client?> watch({required String companyId, required String id}) =>
      Stream.value(client);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _FakeServices implements Services {
  _FakeServices(this.clients);

  @override
  final TemplatesApi templates = _FakeTemplatesApi();

  @override
  final ClientRepository clients;

  @override
  final ToastController toasts = ToastController();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Formatter _formatter() => Formatter(
  settings: const CompanyFormatSettings(
    currencyId: '1',
    countryId: '840',
    dateFormatId: '5',
    useCommaAsDecimalPlace: false,
    showCurrencyCode: false,
    enableMilitaryTime: false,
    locale: '',
  ),
  currencies: const {},
  countries: const {},
  dateFormats: const {},
);

const _title = 'Send with these dates?';

/// What the screen did, in order.
Future<List<String>> _pump(
  WidgetTester tester, {
  required DraftDateProblem? problem,
  BillingDocType type = BillingDocType.invoice,
  bool? useToday,
}) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final services = _FakeServices(_FakeClients(null));
  addTearDown(services.toasts.dispose);
  final calls = <String>[];
  await tester.pumpWidget(
    ChangeNotifierProvider<ToastController>.value(
      value: services.toasts,
      child: MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: BillingDocEmailScreen(
          services: services,
          companyId: 'co',
          type: type,
          entityId: 'inv1',
          entityNumber: '0012',
          invitations: const [],
          isDirty: false,
          clientId: 'cl1',
          vendorId: '',
          isHosted: true,
          canCcEmail: true,
          canCustomizeEmail: true,
          formatter: _formatter(),
          dateProblem: problem,
          onUseToday: useToday == null
              ? null
              : () async {
                  calls.add('today');
                  return useToday;
                },
          onSend: ({required template, subject, body, ccEmail}) async =>
              calls.add('sent'),
          onSchedule:
              ({
                required template,
                required sendAt,
                subject,
                body,
                ccEmail,
              }) async => calls.add('scheduled'),
          onReactivate: (_) async => 0,
          pdfFetcher: ({designId, required deliveryNote}) async => Uint8List(0),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return calls;
}

Future<void> _send(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Send').first);
  await tester.pumpAndSettle();
}

/// A source over plain strings: 'old', 'locked' (old, may not be changed),
/// 'due' (only its due date has passed) and anything else, which is fine.
class _Source extends DraftDatesSource<String> {
  _Source({this.fails = false});
  final bool fails;
  final dated = <String>[];

  @override
  DraftDateProblem? problemOf(String doc) => switch (doc) {
    'old' || 'locked' => (oldDate: const Date(2026, 1, 1), passedDue: null),
    'due' => (oldDate: null, passedDue: const Date(2026, 1, 1)),
    _ => null,
  };

  @override
  Future<bool> canUseToday(String doc) async => doc == 'old';

  @override
  Future<void> useToday(String doc) async {
    if (fails) throw StateError('no');
    dated.add(doc);
  }
}

/// invoiceninja/app#282: an invoice made from a quote weeks ago went out with
/// the dates it was given then.
void main() {
  const old = (oldDate: Date(2026, 1, 5), passedDue: Date(2026, 2, 4));

  group('Send Email', () {
    testWidgets('dates in order go straight out', (tester) async {
      final calls = await _pump(tester, problem: null, useToday: true);
      await _send(tester);
      expect(find.text(_title), findsNothing);
      expect(calls, ['sent']);
    });

    testWidgets('old ones ask, and Cancel sends nothing', (tester) async {
      final calls = await _pump(tester, problem: old, useToday: true);
      await _send(tester);
      expect(find.text(_title), findsOneWidget);
      expect(find.text('This draft is dated 2026-01-05'), findsWidgets);
      expect(find.text('The due date, 2026-02-04, has passed'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      // And it can be asked again: Send is not left disabled.
      await _send(tester);
      expect(find.text(_title), findsOneWidget);
    });

    testWidgets('Send anyway sends it as it is', (tester) async {
      final calls = await _pump(tester, problem: old, useToday: true);
      await _send(tester);
      await tester.tap(find.text('Send anyway'));
      await tester.pumpAndSettle();
      expect(calls, ['sent']);
    });

    testWidgets("Use today's date changes it first, then sends", (
      tester,
    ) async {
      final calls = await _pump(tester, problem: old, useToday: true);
      await _send(tester);
      await tester.tap(find.widgetWithText(FilledButton, "Use today's date"));
      await tester.pumpAndSettle();
      expect(calls, ['today', 'sent']);
    });

    testWidgets('a date that could not be changed sends nothing', (
      tester,
    ) async {
      final calls = await _pump(tester, problem: old, useToday: false);
      await _send(tester);
      await tester.tap(find.widgetWithText(FilledButton, "Use today's date"));
      await tester.pumpAndSettle();
      expect(calls, ['today']);
    });

    testWidgets('only the due date passed: today would not help', (
      tester,
    ) async {
      final calls = await _pump(
        tester,
        problem: (oldDate: null, passedDue: const Date(2026, 2, 4)),
        type: BillingDocType.quote,
      );
      await _send(tester);
      expect(
        find.text('Quote valid until date is in the past.'),
        findsOneWidget,
      );
      expect(find.text("Use today's date"), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Send anyway'));
      await tester.pumpAndSettle();
      expect(calls, ['sent']);
    });
  });

  group('a list selection', () {
    /// Starts both steps as the list does; the future is null when either
    /// cancelled. Wrapped in a list, or awaiting this would await that too.
    Future<List<Future<String?>>> start(
      WidgetTester tester,
      _Source source,
      List<Object?> docs, {
      String? composed = 'email',
    }) async {
      final toasts = ToastController();
      addTearDown(toasts.dispose);
      late BuildContext context;
      await tester.pumpWidget(
        ChangeNotifierProvider<ToastController>.value(
          value: toasts,
          child: MaterialApp(
            theme: buildInTheme(InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            home: Builder(
              builder: (c) {
                context = c;
                return const Scaffold();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final check = DraftDatesBulkCheck<String>((_) => source);
      Future<String?> run() async {
        final kept = await check.preflight(context, docs);
        if (kept == null || !context.mounted) return null;
        // Runs while a tap is under way, where `expect` may not.
        expectSync(kept, docs, reason: 'the question drops nobody');
        return check.prepare(context, (_) async => composed);
      }

      final result = run();
      await tester.pumpAndSettle();
      return [result];
    }

    testWidgets('asks once, with how many', (tester) async {
      final source = _Source();
      final [result] = await start(tester, source, [
        'old',
        'fine',
        'old',
        'due',
      ]);
      expect(
        find.text('Drafts with an old date or a passed due date: 3'),
        findsOneWidget,
      );
      await tester.tap(find.text("Use today's date"));
      await tester.pumpAndSettle();
      expect(await result, 'email');
      expect(source.dated, ['old', 'old', 'due']);
    });

    testWidgets('nothing changes until the email is written', (tester) async {
      final source = _Source();
      final [result] = await start(tester, source, ['old'], composed: null);
      await tester.tap(find.text("Use today's date"));
      await tester.pumpAndSettle();
      expect(await result, isNull);
      expect(source.dated, isEmpty);
    });

    testWidgets('one that may not be changed: only Send anyway', (
      tester,
    ) async {
      final source = _Source();
      final [result] = await start(tester, source, ['old', 'locked']);
      expect(find.text("Use today's date"), findsNothing);
      await tester.tap(find.text('Send anyway'));
      await tester.pumpAndSettle();
      expect(await result, 'email');
      expect(source.dated, isEmpty);
    });

    testWidgets('a change that failed emails nobody', (tester) async {
      final [result] = await start(tester, _Source(fails: true), ['old']);
      await tester.tap(find.text("Use today's date"));
      await tester.pumpAndSettle();
      expect(await result, isNull);
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets('dates in order ask nothing', (tester) async {
      final [result] = await start(tester, _Source(), ['fine']);
      expect(find.text(_title), findsNothing);
      expect(await result, 'email');
    });
  });

  testWidgets('only drafts have a problem, and today keeps the terms', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final fixture = await buildFixture(
        closeStreamsSynchronously: true,
        companies: const [FakeCompany(id: 'co', name: 'Co')],
      );
      final services = fixture.services;
      final source = InvoiceDraftDates(services, 'co');
      final today = Date.today();
      final invoice = emptyInvoice().copyWith(
        clientId: 'c1',
        date: today.addDays(-40),
        dueDate: today.addDays(-10),
      );
      expect(source.problemOf(invoice), (
        oldDate: today.addDays(-40),
        passedDue: today.addDays(-10),
      ));
      expect(
        source.problemOf(invoice.copyWith(statusId: InvoiceStatus.sent)),
        isNull,
        reason: 'a reminder for a sent invoice asks nothing',
      );
      expect(
        QuoteDraftDates(
          services,
          'co',
        ).problemOf(emptyQuote().copyWith(date: today.addDays(-3))),
        (oldDate: today.addDays(-3), passedDue: null),
      );

      final saved = await services.invoices.create(
        companyId: 'co',
        draft: invoice,
      );
      expect(await source.canUseToday(saved.entity), isTrue);
      await source.useToday(saved.entity);
      final after = await services.invoices
          .watch(companyId: 'co', id: saved.entity.id)
          .first;
      expect(after!.date, today);
      expect(after.dueDate, today.addDays(30));
      expect(source.problemOf(after), isNull);
      await fixture.dispose();
    });
  });
}
