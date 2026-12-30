// The wide billing editor's Terms / notes card is as tall as the user drags
// it, on every document, and stays that way.

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/ui/core/widgets/pane_resize_handle.dart';

import '../../shell/_shell_test_helpers.dart';
import '_billing_edit_harness.dart';

void main() {
  Future<ShellFixture> fixtureOf(WidgetTester tester) async {
    setWindow(tester, 1440);
    final fixture = await buildFixture(
      closeStreamsSynchronously: true,
      companies: [FakeCompany(id: kHarnessCompanyId, name: 'Co')],
    );
    addTearDown(fixture.dispose);
    await tester.runAsync(
      () => fixture.services.formatterFor(kHarnessCompanyId),
    );
    return fixture;
  }

  Future<void> show(
    WidgetTester tester,
    ShellFixture fixture,
    BillingDoc doc,
  ) async {
    final mounted = buildLayout(doc, fixture.services, showPdfTab: true);
    addTearDown(mounted.vm.dispose);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        KeyedSubtree(key: ValueKey(doc), child: mounted.layout),
      ),
    );
    await settle(tester);
    await tester.ensureVisible(find.byType(PaneResizeHandle));
    await tester.pump();
  }

  double height(WidgetTester tester) =>
      tester.widget<PaneResizeHandle>(find.byType(PaneResizeHandle)).height;

  Future<void> dragBy(WidgetTester tester, double dy) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PaneResizeHandle)),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(Offset(0, dy / 2));
    await tester.pump();
    await gesture.moveBy(Offset(0, dy / 2));
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 400));
  }

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('a dragged height is kept, and used by the other documents', (
    tester,
  ) async {
    final fixture = await fixtureOf(tester);
    await show(tester, fixture, BillingDoc.invoice);
    final usual = height(tester);
    final pane = find.byType(TabBarView);
    expect(tester.getSize(pane).height, usual);

    await dragBy(tester, 120);
    expect(tester.getSize(pane).height, usual + 120);
    expect(
      fixture.services.devicePrefs.read(DevicePrefKeys.billingNotesHeight),
      usual + 120,
    );

    await show(tester, fixture, BillingDoc.quote);
    expect(height(tester), usual + 120);
  }, variant: macOS);

  testWidgets('it stops at a few lines and short of the window', (
    tester,
  ) async {
    final fixture = await fixtureOf(tester);
    await show(tester, fixture, BillingDoc.invoice);
    await dragBy(tester, -2000);
    expect(height(tester), 140);
    await dragBy(tester, 5000);
    final window =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(height(tester), closeTo(window * 0.7, 0.01));
  }, variant: macOS);

  testWidgets('a double-click goes back to the usual height', (tester) async {
    final fixture = await fixtureOf(tester);
    await show(tester, fixture, BillingDoc.invoice);
    final usual = height(tester);
    await dragBy(tester, 80);
    expect(height(tester), usual + 80);
    final handle = tester.getCenter(find.byType(PaneResizeHandle));
    await tester.tapAt(handle, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(handle, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 400));
    expect(height(tester), usual);
    expect(
      fixture.services.devicePrefs.read(DevicePrefKeys.billingNotesHeight),
      isNull,
    );
  }, variant: macOS);

  testWidgets('a screen reader can change it a step at a time', (tester) async {
    final semantics = tester.ensureSemantics();
    final fixture = await fixtureOf(tester);
    await show(tester, fixture, BillingDoc.invoice);
    final usual = height(tester);
    tester.semantics.increase(find.semantics.byLabel('Height'));
    await tester.pump();
    expect(height(tester), usual + 40);
    semantics.dispose();
  }, variant: macOS);
}
