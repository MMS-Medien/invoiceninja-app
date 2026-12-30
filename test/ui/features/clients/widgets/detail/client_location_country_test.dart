import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/location.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart'
    show emptyClient;
import 'package:admin/ui/features/clients/widgets/detail/client_locations_tab.dart';
import 'package:admin/ui/features/clients/widgets/edit/client_edit_country_field.dart';

import '../../../../../_localization_helper.dart';
import '../../../shell/_shell_test_helpers.dart';

/// The server can't draw the PDF of a document at a location with no country,
/// so nothing at it can be opened or emailed: the form offers one.
void main() {
  /// Opens the form — a new location, or [location]'s — and gives the country
  /// it opened on.
  Future<String> countryOnOpening(
    WidgetTester tester, {
    String client = '',
    String company = '',
    String? location,
  }) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = (await tester.runAsync(
      () => buildFixture(
        closeStreamsSynchronously: true,
        companies: [
          FakeCompany(
            id: 'co',
            name: 'Co',
            settings: {if (company.isNotEmpty) 'country_id': company},
          ),
        ],
      ),
    ))!;
    addTearDown(() => tester.runAsync(fixture.dispose));
    await tester.runAsync(
      () => fixture.services.statics.applyStatic(<String, dynamic>{
        'countries': [
          {'id': '124', 'name': 'Canada', 'iso_3166_2': 'CA'},
          {'id': '840', 'name': 'United States', 'iso_3166_2': 'US'},
          {'id': '276', 'name': 'Germany', 'iso_3166_2': 'DE'},
        ],
      }),
    );
    await tester.pumpWidget(
      Provider<Services>.value(
        value: fixture.services,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: ClientLocationsTab(
                client: emptyClient().copyWith(
                  id: 'c1',
                  countryId: client,
                  locations: [
                    if (location != null)
                      Location(
                        id: 'l1',
                        clientId: 'c1',
                        name: 'North site',
                        address1: '',
                        address2: '',
                        city: '',
                        state: '',
                        postalCode: '',
                        isShippingLocation: false,
                        countryId: location,
                        updatedAt: DateTime.utc(2026),
                        isDeleted: false,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      location == null
          ? find.text('Add Location')
          : find.textContaining('North site').first,
    );
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (find.byType(ClientEditCountryField).evaluate().isNotEmpty) break;
    }
    final id = tester
        .widget<ClientEditCountryField>(find.byType(ClientEditCountryField))
        .initial;
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    return id;
  }

  testWidgets("a new one opens on the client's country", (tester) async {
    expect(
      await countryOnOpening(tester, client: '276', company: '124'),
      '276',
    );
  });

  testWidgets("or on the company's, when the client has none", (tester) async {
    expect(await countryOnOpening(tester, company: '124'), '124');
  });

  testWidgets('and is blank when nobody has one', (tester) async {
    expect(await countryOnOpening(tester), '');
  });

  testWidgets('one saved without a country is offered one too', (tester) async {
    expect(await countryOnOpening(tester, company: '124', location: ''), '124');
  });

  testWidgets('one that has a country keeps it', (tester) async {
    expect(
      await countryOnOpening(
        tester,
        client: '276',
        company: '124',
        location: '840',
      ),
      '840',
    );
  });
}
