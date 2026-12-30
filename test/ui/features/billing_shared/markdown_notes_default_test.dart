import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/billing_shared/markdown_notes_section.dart';

import '../../../_localization_helper.dart';

const _caption =
    'Showing the default. Edit it to change it for this document only.';

Future<void> _pump(WidgetTester tester, String value) async {
  final toasts = ToastController();
  addTearDown(toasts.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<ToastController>.value(
      value: toasts,
      child: MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 480,
              child: MarkdownNotesField(
                label: 'Terms',
                value: value,
                onChanged: (_) {},
                onSaveAsDefault: (_) {},
                defaultValue: '<p>Net 30, company terms</p>',
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

TextButton _saveAsDefault(WidgetTester tester) => tester.widget<TextButton>(
  find.widgetWithText(TextButton, 'Save as default'),
);

/// A new document shows the cascade default muted under an empty field, the
/// value the server fills on create. React saves an emptied field as
/// `<p><br></p>`, which a clone copies; the server keeps that (`Purify::clean`
/// leaves it, `fillDefaults` fills only an `empty()` value), so the PDF has no
/// terms and the field must not claim it does.
void main() {
  testWidgets('an empty value shows the default', (tester) async {
    await _pump(tester, '');
    expect(find.text(_caption), findsOneWidget);
    expect(_saveAsDefault(tester).onPressed, isNull);
  });

  testWidgets('blank markup shows no default, and still cannot be saved as '
      'the default', (tester) async {
    await _pump(tester, '<p><br></p>');
    expect(find.text(_caption), findsNothing);
    // Saving it would clear the company's terms all the same.
    expect(_saveAsDefault(tester).onPressed, isNull);
  });

  testWidgets('real text shows no default and can be saved', (tester) async {
    await _pump(tester, '<p>Due on receipt</p>');
    expect(find.text(_caption), findsNothing);
    expect(_saveAsDefault(tester).onPressed, isNotNull);
  });

  group('Use default', () {
    const own = '<p>My own terms</p>';
    const standard = '<p>Net 30, company terms</p>';

    /// A host that holds the value, as the edit form's view model does.
    Future<String Function()> pumpHost(
      WidgetTester tester, {
      required String value,
      String? defaultValue,
      String? defaultText,
    }) async {
      var held = value;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => MarkdownNotesField(
                label: 'Terms',
                value: held,
                onChanged: (v) => setState(() => held = v),
                onSaveAsDefault: (_) {},
                defaultValue: defaultValue,
                defaultText: defaultText,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return () => held;
    }

    Finder button(String label) => find.widgetWithText(TextButton, label);
    bool enabled(WidgetTester tester, String label) =>
        tester.widget<TextButton>(button(label)).onPressed != null;

    testWidgets('empties a new document, whose blank field is the default', (
      tester,
    ) async {
      final held = await pumpHost(tester, value: own, defaultValue: standard);
      await tester.tap(button('Use default'));
      await tester.pump();
      expect(held(), '');
      expect(find.text(_caption), findsOneWidget);
      expect(find.textContaining('Net 30', findRichText: true), findsOneWidget);
    });

    testWidgets('writes the text into a saved document', (tester) async {
      final held = await pumpHost(tester, value: own, defaultText: standard);
      expect(
        find.textContaining('My own terms', findRichText: true),
        findsOneWidget,
      );
      await tester.tap(button('Use default'));
      await tester.pump();
      expect(held(), standard);
      expect(find.textContaining('Net 30', findRichText: true), findsOneWidget);
      expect(
        find.textContaining('My own terms', findRichText: true),
        findsNothing,
      );
      expect(find.text(_caption), findsNothing);
    });

    testWidgets('Undo puts the own text back', (tester) async {
      final held = await pumpHost(tester, value: own, defaultText: standard);
      await tester.tap(button('Use default'));
      await tester.pump();
      expect(button('Use default'), findsNothing);
      await tester.tap(button('Undo'));
      await tester.pump();
      expect(held(), own);
      expect(
        find.textContaining('My own terms', findRichText: true),
        findsOneWidget,
      );
      expect(enabled(tester, 'Use default'), isTrue);
      // And again, over the same two values.
      await tester.tap(button('Use default'));
      await tester.pump();
      expect(find.textContaining('Net 30', findRichText: true), findsOneWidget);
    });

    testWidgets('fills a saved document left blank', (tester) async {
      final held = await pumpHost(tester, value: '', defaultText: standard);
      expect(find.textContaining('Net 30', findRichText: true), findsNothing);
      await tester.tap(button('Use default'));
      await tester.pump();
      expect(held(), standard);
    });

    testWidgets('is off over the default, and absent without one', (
      tester,
    ) async {
      await pumpHost(tester, value: '', defaultValue: standard);
      expect(enabled(tester, 'Use default'), isFalse);
      await pumpHost(tester, value: standard, defaultText: standard);
      expect(enabled(tester, 'Use default'), isFalse);
      await pumpHost(tester, value: own);
      expect(button('Use default'), findsNothing);
      expect(button('Save as default'), findsOneWidget);
    });
  });
}
