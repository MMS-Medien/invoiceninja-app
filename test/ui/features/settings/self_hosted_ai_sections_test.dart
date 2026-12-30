import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/self_hosted_ai.dart';
import 'package:admin/ui/features/settings/widgets/self_hosted_ai_sections.dart';

import '../../../_responsive_helper.dart';

AssistantAvailability _off(AssistantUnavailableReason reason) =>
    AssistantAvailability(available: false, reason: reason);

void main() {
  late ValueNotifier<AssistantAvailability> server;
  late Future<void> Function() onCheck;
  String? version;

  setUp(() {
    server = ValueNotifier(_off(AssistantUnavailableReason.mcpOff));
    onCheck = () async {};
    version = '5.14.2';
  });

  Widget page({VoidCallback? onOpen, bool on = false}) => SingleChildScrollView(
    child: ValueListenableBuilder(
      valueListenable: server,
      builder: (context, value, _) {
        final state = SelfHostedAiState.of(value);
        return Column(
          children: [
            SelfHostedAssistantSection(
              state: state,
              origins: 'https://in.example.com',
              serverVersion: version,
              onCheck: () => onCheck(),
              enabledChild: const Text('THE SWITCH'),
              onOpen: onOpen,
              isOn: on,
            ),
            SelfHostedMcpSection(
              state: state,
              serverUrl: 'https://in.example.com',
              serverVersion: version,
              onOpenTokens: () {},
            ),
          ],
        );
      },
    ),
  );

  Future<void> check(WidgetTester t, String label) async {
    await t.ensureVisible(find.text(label));
    await t.tap(find.text(label));
    await t.pumpAndSettle();
  }

  testWidgets('Check names the line the server still misses', (t) async {
    await pumpAt(t, 390, page(), scroll: false);
    expect(find.textContaining('Not yet'), findsNothing);
    await check(t, 'Check');
    expect(find.textContaining('Check the MCP_ENABLED line'), findsOneWidget);

    onCheck = () async => server.value = _off(AssistantUnavailableReason.noKey);
    await check(t, 'Check again');
    expect(find.textContaining('ANTHROPIC_API_KEY line'), findsOneWidget);

    // One this page has no line for still answers the tap.
    onCheck = () async => server.value = _off(AssistantUnavailableReason.other);
    await check(t, 'Check again');
    expect(find.textContaining("isn't available"), findsOneWidget);
  });

  testWidgets('a server that does not answer is not called misconfigured', (
    t,
  ) async {
    final answer = Completer<void>();
    onCheck = () => answer.future;
    await pumpAt(t, 390, page(), scroll: false);
    await t.ensureVisible(find.text('Check'));
    await t.tap(find.text('Check'));
    await t.pump();
    expect(find.text('Checking…'), findsOneWidget);
    answer.completeError(Exception('connection refused'));
    await t.pumpAndSettle();
    expect(find.textContaining("Couldn't reach your server"), findsOneWidget);
    expect(find.textContaining('MCP is still off'), findsNothing);
  });

  testWidgets('once ready, the switch takes the steps\' place', (t) async {
    onCheck = () async =>
        server.value = _off(AssistantUnavailableReason.companyOff);
    await pumpAt(t, 390, page(), scroll: false);
    expect(find.text('THE SWITCH'), findsNothing);
    await check(t, 'Check');
    expect(find.text('THE SWITCH'), findsOneWidget);
    expect(find.text('Check'), findsNothing);
    expect(find.text('Ready to turn on'), findsOneWidget);
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('it opens from here only once it is on', (t) async {
    server.value = const AssistantAvailability(available: true);
    var opened = 0;
    await pumpAt(t, 390, page(onOpen: () => opened++), scroll: false);
    expect(find.text('Open the AI assistant'), findsNothing);
    await pumpAt(t, 390, page(onOpen: () => opened++, on: true), scroll: false);
    await t.tap(find.text('Open the AI assistant'));
    expect(opened, 1);
  });

  testWidgets('an old server is told to update, and MCP by its own release', (
    t,
  ) async {
    server.value = AssistantAvailability.missing;
    version = '5.14.0';
    await pumpAt(t, 390, page(), scroll: false);
    expect(find.textContaining("It's on 5.14.0 now."), findsOneWidget);
    // MCP is in that release: its card says how, load commands included.
    expect(find.text('docker compose up -d'), findsOneWidget);

    version = '5.13.10';
    server.value = const AssistantAvailability(
      available: false,
      consentVersion: 9,
    );
    await t.pumpAndSettle();
    expect(find.textContaining('5.13.54 or later'), findsOneWidget);
    expect(find.text('docker compose up -d'), findsNothing);
    expect(find.text('MCP_ENABLED=true'), findsNothing);
  });

  testWidgets('the warning comes before the token', (t) async {
    await pumpAt(t, 1200, page(), scroll: false);
    final warning = t.getTopLeft(find.textContaining("won't ask before"));
    final token = t.getTopLeft(find.textContaining('Create an API token'));
    expect(warning.dy, lessThan(token.dy));
    expect(find.byType(AiCodeBlock), findsNWidgets(6));
  });
}
