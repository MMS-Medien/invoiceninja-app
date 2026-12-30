// A client's or group's gateway list is a whitelist: the screen offers only the
// gateways it names, lists the rest as not offered, and saves what it shows, so
// a drag can't turn back on a gateway taken away from that client
// (`PaymentMethod::getGateways`). Taking the last one away saves '0': a blank
// would hand the client every inherited gateway back.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_gateway.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/value/gateway.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/company_gateway_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/group_setting_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/ui/features/gateways/views/gateway_reorder_screen.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';

import '../../../_localization_helper.dart';

class _FakeAuth implements AuthRepository {
  final ValueNotifier<AuthSession?> _session = ValueNotifier(
    const AuthSession(
      baseUrl: 'https://test',
      isHosted: false,
      accountId: 'a',
      currentCompanyId: 'co',
      companies: [
        AuthCompany(
          id: 'co',
          name: 'Co',
          displayName: 'Co',
          permissions: '',
          isAdmin: true,
          isOwner: true,
        ),
      ],
    ),
  );
  @override
  ValueListenable<AuthSession?> get session => _session;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeGateways implements CompanyGatewayRepository {
  _FakeGateways(this.rows);
  final List<CompanyGateway> rows;
  @override
  Stream<List<CompanyGateway>> watchPage({
    required String companyId,
    int loadedPages = 1,
    String? search,
    Set<EntityState> states = const {EntityState.active},
    String sortField = '',
    bool sortAscending = false,
  }) => Stream.value(rows);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeCompany implements CompanyRepository {
  @override
  Stream<Company?> watchCompany(String companyId) => Stream.value(null);
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeGroups implements GroupSettingRepository {
  _FakeGroups(this.group);
  GroupSetting group;
  final saved = <Object?>[];
  @override
  Stream<GroupSetting?> watchByRealId({
    required String companyId,
    required String id,
  }) => Stream.value(group);
  @override
  Future<SaveResult<GroupSetting>> save({
    required String companyId,
    required GroupSetting group,
    List<Map<String, dynamic>> designDefaultUpdates = const [],
  }) async {
    this.group = group;
    saved.add(group.settings?['company_gateway_ids']);
    return SaveResult(entity: group, outboxRowId: 1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeClients implements ClientRepository {
  _FakeClients(this.client);
  Client client;
  final saved = <Object?>[];
  @override
  Stream<Client?> watch({required String companyId, required String id}) =>
      Stream.value(client);
  @override
  Future<SaveResult<Client>> save({
    required String companyId,
    required Client client,
    List<Map<String, dynamic>> designDefaultUpdates = const [],
  }) async {
    this.client = client;
    saved.add(client.settings?['company_gateway_ids']);
    return SaveResult(entity: client, outboxRowId: 1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeStatics implements StaticsRepository {
  @override
  Gateway? gateway(String id) => null;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  _FakeServices({
    required this.companyGateways,
    required this.groupSettings,
    required this.clients,
  });
  @override
  final AuthRepository auth = _FakeAuth();
  @override
  final CompanyRepository company = _FakeCompany();
  @override
  final StaticsRepository statics = _FakeStatics();
  @override
  final CompanyGatewayRepository companyGateways;
  @override
  final GroupSettingRepository groupSettings;
  @override
  final ClientRepository clients;
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

GroupSetting _group(String? csv) => GroupSetting(
  id: 'grp',
  name: 'VIP',
  customValue1: '',
  customValue2: '',
  customValue3: '',
  customValue4: '',
  updatedAt: DateTime.utc(2026),
  createdAt: DateTime.utc(2026),
  archivedAt: null,
  isDeleted: false,
  settings: csv == null ? null : {'company_gateway_ids': csv},
);

void main() {
  const stripe = CompanyGateway(id: 'gs', gatewayKey: 'k1', label: 'Stripe');
  const paypal = CompanyGateway(id: 'gp', gatewayKey: 'k2', label: 'PayPal');
  const square = CompanyGateway(id: 'gq', gatewayKey: 'k3', label: 'Square');

  late _FakeGroups groups;
  late _FakeClients clients;

  /// [csv] is the group's own list, [clientCsv] the client's; the client is in
  /// the group. The screen is opened on the group, or on the client.
  Future<SettingsLevelController> pump(
    WidgetTester tester,
    String? csv, {
    bool client = false,
    String? clientCsv,
    bool settle = true,
  }) async {
    groups = _FakeGroups(_group(csv));
    clients = _FakeClients(
      Client.fromApi(
        ClientApi(
          id: 'c1',
          name: 'Acme',
          groupSettingsId: 'grp',
          settings: clientCsv == null
              ? null
              : {'company_gateway_ids': clientCsv},
        ),
      ),
    );
    final services = _FakeServices(
      companyGateways: _FakeGateways(const [stripe, paypal, square]),
      groupSettings: groups,
      clients: clients,
    );
    final scope = SettingsLevelController();
    addTearDown(scope.dispose);
    client
        ? scope.setLevel(
            SettingsLevel.client,
            targetId: 'c1',
            targetName: 'Acme',
          )
        : scope.setLevel(
            SettingsLevel.group,
            targetId: 'grp',
            targetName: 'VIP',
          );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<SettingsLevelController>.value(value: scope),
        ],
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: const GatewayReorderScreen(),
        ),
      ),
    );
    if (settle) {
      await tester.pump();
      await tester.pump();
    }
    return scope;
  }

  final noneOffered = find.text(
    "No gateways are offered, so invoices can't be paid online. Add one below.",
  );

  /// The button on [gateway]'s row, by what a screen reader hears.
  Finder action(String verb, String gateway) =>
      find.bySemanticsLabel('$verb $gateway');

  /// Past the save's debounce and its toast.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  }

  testWidgets('a group that names two gateways shows those two, in its '
      'order, not the one taken away from it', (tester) async {
    await pump(tester, 'gp,gs');
    expect(tester.takeException(), isNull);
    expect(find.text('PayPal'), findsOneWidget);
    expect(find.text('Stripe'), findsOneWidget);
    expect(action('Remove', 'Square'), findsNothing);
    expect(action('Add', 'Square'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('PayPal')).dy,
      lessThan(tester.getTopLeft(find.text('Stripe')).dy),
    );
    // Below its own heading.
    expect(
      tester.getTopLeft(find.text('Not offered')).dy,
      lessThan(tester.getTopLeft(find.text('Square')).dy),
    );
  });

  testWidgets("'0' (every gateway turned off) offers none", (tester) async {
    await pump(tester, '0');
    expect(tester.takeException(), isNull);
    expect(find.text('Remove'), findsNothing);
    expect(find.text('Add'), findsNWidgets(3));
    // The company has gateways; this group offers none of them. "No
    // gateways yet" would send the user off to add one.
    expect(find.text('No gateways yet'), findsNothing);
    expect(noneOffered, findsOneWidget);
  });

  testWidgets('with no order set anywhere, every gateway', (tester) async {
    await pump(tester, null);
    expect(tester.takeException(), isNull);
    expect(find.text('PayPal'), findsOneWidget);
    expect(find.text('Stripe'), findsOneWidget);
    expect(find.text('Square'), findsOneWidget);
    expect(find.text('Not offered'), findsNothing);
  });

  testWidgets('it says whose gateways these are, and for whom a change is', (
    tester,
  ) async {
    await pump(tester, null, client: true);
    expect(
      find.text(
        "Acme uses the company's gateways. Changes here apply only to Acme.",
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await pump(tester, 'gp', client: true);
    expect(
      find.text(
        'Acme uses the gateways of the group VIP. Changes here apply only to '
        'Acme.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('lists nothing before the list is known', (tester) async {
    await pump(tester, 'gp', settle: false);
    expect(find.text('Stripe'), findsNothing);
    expect(find.text('No gateways yet'), findsNothing);
    await tester.pumpAndSettle();
    expect(action('Remove', 'PayPal'), findsOneWidget);
    expect(action('Add', 'Stripe'), findsOneWidget);
  });

  testWidgets('a client drops one of the inherited gateways', (tester) async {
    await pump(tester, 'gp,gs', client: true);
    await tester.tap(action('Remove', 'PayPal'));
    await settle(tester);

    expect(clients.saved, ['gs']);
    expect(groups.saved, isEmpty, reason: "the group's list is not touched");
    expect(action('Add', 'PayPal'), findsOneWidget);
    expect(find.textContaining('Acme has its own list'), findsOneWidget);
  });

  testWidgets('a group drops one with nothing set above it', (tester) async {
    await pump(tester, null);
    await tester.tap(action('Remove', 'PayPal'));
    await settle(tester);
    expect(groups.saved, ['gs,gq']);
  });

  testWidgets("taking the last one away saves '0', never a blank", (
    tester,
  ) async {
    await pump(tester, 'gp', client: true, clientCsv: 'gs');
    await tester.tap(action('Remove', 'Stripe'));
    await tester.pump();
    expect(noneOffered, findsOneWidget);
    await settle(tester);
    expect(clients.saved, ['0']);
    expect(noneOffered, findsOneWidget);
    expect(find.text('Remove'), findsNothing);
  });

  testWidgets('one is added back, at the end', (tester) async {
    await pump(tester, 'gp', client: true, clientCsv: '0');
    await tester.tap(action('Add', 'Square'));
    await settle(tester);
    await tester.tap(action('Add', 'Stripe'));
    await settle(tester);
    expect(clients.saved, ['gq', 'gq,gs']);
  });

  testWidgets('Reset offers the inherited ones again, and a change still '
      'waiting to be saved does not undo it', (tester) async {
    await pump(tester, 'gp,gq', client: true, clientCsv: 'gs,gp');
    // A change made just before asking for the reset.
    await tester.tap(action('Remove', 'PayPal'));
    await tester.pump();
    await tester.tap(find.text('Reset'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Reset'),
      ),
    );
    await tester.pumpAndSettle();
    await settle(tester);
    expect(clients.saved, [null]);
    expect(action('Remove', 'PayPal'), findsOneWidget);
    expect(action('Remove', 'Square'), findsOneWidget);
    expect(action('Add', 'Stripe'), findsOneWidget);
  });

  testWidgets('leaving right after a change still saves it, to the client it '
      'was made for', (tester) async {
    final scope = await pump(tester, 'gp,gs', client: true);
    await tester.tap(action('Remove', 'PayPal'));
    await tester.pump(const Duration(milliseconds: 50));
    // The scope banner's close: the scope is gone before the screen is.
    scope.reset();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(clients.saved, ['gs']);
  });

  testWidgets('fits a phone at large text', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, 'gp,gs');
    expect(tester.takeException(), isNull);
  });
}
