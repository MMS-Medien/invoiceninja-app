import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_editor/super_editor.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/core/widgets/markdown_text_field.dart';

/// Selecting text with the mouse in a notes field shorter than super_editor's
/// two 100 px drag-scroll bands (`EditorScrollController`).
void main() {
  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  /// An open editor over long terms, scrolled to [offset].
  Future<({ScrollPosition position, Rect view, Editor editor})> open(
    WidgetTester tester, {
    double height = 210,
    double offset = 300,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.fromLTRB(20, 200, 20, 0),
            child: SizedBox(
              height: height,
              child: MarkdownTextField(
                // One paragraph, so that no drag runs along a gap between
                // two, where there is nothing to select.
                initialValue: [
                  for (var i = 0; i < 120; i++)
                    'Sentence $i has some words that go on for a while.',
                ].join(' '),
                onChanged: (_) {},
                label: 'Terms',
                showLabel: false,
                expand: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final host = find.descendant(
      of: find.byType(MarkdownTextField),
      matching: find.byType(CustomScrollView),
    );
    await tester.tapAt(tester.getCenter(host), kind: PointerDeviceKind.mouse);
    // The editor mounts, places its caret, then scrolls it into view: each a
    // frame of its own.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: host, matching: find.byType(Scrollable)).first,
        )
        .position;
    position.jumpTo(offset);
    await tester.pump(const Duration(seconds: 1));
    expect(position.pixels, offset);
    return (
      position: position,
      view: tester.getRect(host),
      editor: tester.widget<SuperEditor>(find.byType(SuperEditor)).editor,
    );
  }

  /// Drags the mouse from [from] by [by], over [frames] frames, then holds it
  /// for [hold] more.
  Future<TestGesture> drag(
    WidgetTester tester,
    Offset from,
    Offset by, {
    int frames = 30,
    int hold = 0,
  }) async {
    final gesture = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < frames; i++) {
      await gesture.moveBy(by / frames.toDouble());
      await tester.pump(const Duration(milliseconds: 16));
    }
    for (var i = 0; i < hold; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    return gesture;
  }

  for (final at in [0.25, 0.5, 0.75]) {
    testWidgets('a drag across a line at $at of the view selects there and '
        'leaves the text where it is', (tester) async {
      final field = await open(tester);
      final from = Offset(
        field.view.left + 60,
        field.view.top + field.view.height * at,
      );
      final gesture = await drag(tester, from, const Offset(160, 0));
      // A line cut by the view's edge may be nudged fully into it.
      expect(field.position.pixels, closeTo(300, 20));
      final selection = field.editor.composer.selection!;
      final start = (selection.base.nodePosition as TextNodePosition).offset;
      final to = (selection.extent.nodePosition as TextNodePosition).offset;
      // 160 px of one line, not the lines above it.
      expect(to - start, inInclusiveRange(10, 50));
      await gesture.up();
      await tester.pump(const Duration(seconds: 1));
    }, variant: macOS);
  }

  testWidgets('a drag held past an edge still scrolls that way', (
    tester,
  ) async {
    final field = await open(tester);
    var gesture = await drag(
      tester,
      field.view.center,
      Offset(0, field.view.height / 2 + 30),
      hold: 20,
    );
    expect(field.position.pixels, greaterThan(350));
    await gesture.up();
    // The caret's own reveal runs a frame later, and a scroll view takes no
    // pointer while it animates.
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    final before = field.position.pixels;
    gesture = await drag(
      tester,
      field.view.center,
      Offset(0, -field.view.height / 2 - 30),
      hold: 20,
    );
    expect(field.position.pixels, lessThan(before - 50));
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
  }, variant: macOS);

  testWidgets('a drag far past an edge stops at the end of the text', (
    tester,
  ) async {
    final field = await open(tester);
    final gesture = await drag(
      tester,
      field.view.center,
      const Offset(0, 400),
      hold: 120,
    );
    expect(field.position.pixels, field.position.maxScrollExtent);
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
  }, variant: macOS);
}
