import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/logging.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/models/value/parsing.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/views/advanced/email_settings/widgets/smtp_mail_driver_card.dart';
import 'package:admin/ui/features/settings/widgets/masked_value.dart';
import 'package:admin/ui/features/settings/widgets/overridable_text_field.dart';

import '../../../../_localization_helper.dart';

const _mask = '**********';

class _Host extends SettingsDraftHost {
  _Host(this._settings, this._company, {this.cascade = false});
  CompanySettings _settings;
  Company _company;
  final bool cascade;
  int edits = 0;

  void switchTo(Company company) {
    _company = company;
    notifyListeners();
  }

  @override
  CompanySettings get settings => _settings;
  @override
  CompanySettings get draftSettings =>
      cascade ? const CompanySettings() : _settings;
  @override
  Company? get draft => cascade ? null : _company;
  @override
  Company? get companyContext => _company;
  @override
  Map<String, List<String>> get fieldErrors => const {};
  @override
  void updateSettings(CompanySettings Function(CompanySettings) edit) {
    edits++;
    _settings = edit(_settings);
    notifyListeners();
  }

  @override
  void updateCompany(Company Function(Company) edit) {
    edits++;
    _company = edit(_company);
    notifyListeners();
  }

  String? enabledWith;
  @override
  bool isOverridden(String apiKey) => false;
  @override
  void setOverride({
    required String apiKey,
    required bool enabled,
    String? cascadedValue,
  }) => enabledWith = cascadedValue;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  bool get isLoaded => true;
  @override
  bool get isDirty => edits > 0;
  @override
  bool get isSaving => false;
  @override
  String? get loadError => null;
  @override
  String? get submitError => null;
  @override
  void reset() {}
  @override
  Future<Object?> save() async => null;
  @override
  Future<void> load() async {}
}

class _Company implements CompanyRepository {
  _Company(this.reveal);
  final Future<Map<String, String>> Function(String id) reveal;
  @override
  Future<Map<String, String>> revealMaskedValues(String companyId) =>
      reveal(companyId);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Auth implements AuthRepository {
  _Auth({required bool admin})
    : session = ValueNotifier(
        AuthSession(
          baseUrl: 'https://example.test',
          isHosted: false,
          accountId: 'acct',
          companies: [
            AuthCompany(
              id: 'co',
              name: 'Co',
              displayName: 'Co',
              isAdmin: admin,
              isOwner: false,
              permissions: '',
            ),
          ],
          currentCompanyId: 'co',
        ),
      );
  @override
  final ValueListenable<AuthSession?> session;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Services implements Services {
  _Services(this.company, {bool admin = true}) : auth = _Auth(admin: admin);
  @override
  final CompanyRepository company;
  @override
  final AuthRepository auth;
  @override
  final PasswordCache passwordCache = PasswordCache();
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Future<void> _pump(
  WidgetTester tester,
  _Host host,
  Services services, {
  Widget child = const OverridableTextField(
    label: 'API key',
    apiKey: 'mailgun_secret',
    obscureToggle: true,
  ),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      builder: (context, navigator) => MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider(
            create: (_) {
              final level = SettingsLevelController();
              if (host.cascade) {
                level.setLevel(SettingsLevel.group, targetId: 'g1');
              }
              return level;
            },
          ),
          ChangeNotifierProvider<SettingsDraftHost>.value(value: host),
        ],
        child: navigator,
      ),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, [int at = 0]) =>
    tester.widget<TextField>(find.byType(TextField).at(at)).controller!.text;

void main() {
  test('only asterisks, eight or more, is a mask', () {
    expect(isMaskedValue('********'), isTrue);
    expect(isMaskedValue(_mask), isTrue);
    for (final v in ['', '***', '**********a', 'secret', null, 3]) {
      expect(isMaskedValue(v), isFalse, reason: '$v');
    }
  });

  test('a create carries no mask, and everything else', () {
    expect(
      withoutMaskedSettings({
        'name': 'A',
        'settings': <String, dynamic>{'mailgun_secret': _mask, 'x': '1'},
      }),
      {
        'name': 'A',
        'settings': {'x': '1'},
      },
    );
    expect(withoutMaskedSettings({'name': 'A'}), {'name': 'A'});
  });

  test('editing a mask replaces all of it', () {
    String edit(String after) => const MaskedValueFormatter()
        .formatEditUpdate(
          const TextEditingValue(text: _mask),
          TextEditingValue(text: after),
        )
        .text;
    expect(edit('${_mask}a'), 'a');
    expect(edit('a$_mask'), 'a');
    expect(edit('*****new*****'), 'new');
    expect(edit('key-1'), 'key-1', reason: 'pasted over a full selection');
    expect(edit('*********'), '', reason: 'backspace');
    expect(edit(_mask), _mask);
    expect(
      const MaskedValueFormatter()
          .formatEditUpdate(
            const TextEditingValue(text: 'a'),
            const TextEditingValue(text: 'ab'),
          )
          .text,
      'ab',
    );
  });

  test('a shared log holds no service key and no gateway config', () {
    final out = redact(
      r'{"mailgun_secret":"AAA","ses_access_key":"BBB","smtp_password":"CCC",'
      r'"postmark_webhook_signing_key":"DDD",'
      r'"config":"{\"apiKey\":\"EEE\",\"n\":1}","label":"Stripe"}',
    );
    for (final v in ['AAA', 'BBB', 'CCC', 'DDD', 'EEE']) {
      expect(out, isNot(contains(v)));
    }
    expect(out, contains('"label":"Stripe"'));
  });

  group('a masked setting', () {
    const settings = CompanySettings(mailgunSecret: _mask);
    const company = Company(id: 'co');

    testWidgets('typing replaces the mask in the draft', (tester) async {
      final host = _Host(settings, company);
      await _pump(tester, host, _Services(_Company((_) async => const {})));
      await tester.enterText(find.byType(TextField), '${_mask}new');
      expect(host.settings.mailgunSecret, 'new');
      expect(_text(tester), 'new');
    });

    testWidgets('Show asks for the password, shows it, and edits nothing', (
      tester,
    ) async {
      final host = _Host(settings, company);
      late _Services services;
      services = _Services(
        _Company((id) async {
          expect(id, 'co');
          if (services.passwordCache.read() != 'pw') {
            throw const PasswordRequiredException();
          }
          return {'mailgun_secret': 'key-real'};
        }),
      );
      await _pump(tester, host, services);
      await tester.tap(find.byTooltip('Show'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'pw',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(_text(tester), 'key-real');
      expect(
        tester.widget<TextField>(find.byType(TextField)).obscureText,
        isFalse,
      );
      expect(host.edits, 0);
      expect(host.settings.mailgunSecret, _mask);

      await tester.tap(find.byTooltip('Hide'));
      await tester.pumpAndSettle();
      expect(_text(tester), _mask);

      // Shown again, then edited: the edit is what the draft gets.
      await tester.tap(find.byTooltip('Show'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'key-real2');
      expect(host.settings.mailgunSecret, 'key-real2');
    });

    testWidgets("another company never shows this one's value", (tester) async {
      final host = _Host(settings, company);
      await _pump(
        tester,
        host,
        _Services(_Company((_) async => {'mailgun_secret': 'key-real'})),
      );
      await tester.tap(find.byTooltip('Show'));
      await tester.pumpAndSettle();
      expect(_text(tester), 'key-real');
      host.switchTo(const Company(id: 'other'));
      await tester.pumpAndSettle();
      expect(_text(tester), _mask);
    });

    testWidgets('no Show for a group or client, whose override starts empty', (
      tester,
    ) async {
      final host = _Host(settings, company, cascade: true);
      await _pump(tester, host, _Services(_Company((_) async => const {})));
      expect(find.byTooltip('Show'), findsNothing);
      await tester.tap(find.byType(Checkbox));
      expect(host.enabledWith, '');
    });

    testWidgets('no Show for someone who is not an admin', (tester) async {
      await _pump(
        tester,
        _Host(settings, company),
        _Services(_Company((_) async => const {}), admin: false),
      );
      expect(find.byTooltip('Show'), findsNothing);
    });

    testWidgets('a server without the route leaves the mask', (tester) async {
      await _pump(
        tester,
        _Host(settings, company),
        _Services(
          _Company(
            (_) async =>
                throw const ServerException(404, 'Route does not exist'),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Show'));
      await tester.pumpAndSettle();
      expect(_text(tester), _mask);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the SMTP login has no Show: no server ever sends it', (
    tester,
  ) async {
    final host = _Host(
      const CompanySettings(),
      const Company(
        id: 'co',
        smtpUsername: '********',
        smtpPassword: '********',
      ),
    );
    await _pump(
      tester,
      host,
      _Services(_Company((_) async => fail('nothing to ask for'))),
      child: const SmtpMailDriverCard(),
    );
    final masks = find.byWidgetPredicate(
      (w) => w is TextField && w.controller?.text == '********',
    );
    expect(masks, findsNWidgets(2));
    expect(find.byTooltip('Show'), findsNothing);

    await tester.enterText(masks.first, '********new@x.test');
    await tester.pump();
    expect(host.draft!.smtpUsername, 'new@x.test');
    expect(host.draft!.smtpPassword, '********');

    // A password being typed can be shown.
    await tester.enterText(masks, '********pw1');
    await tester.pump();
    expect(host.draft!.smtpPassword, 'pw1');
    await tester.tap(find.byTooltip('Show'));
    await tester.pump();
    expect(find.byTooltip('Hide'), findsOneWidget);
  });
}
