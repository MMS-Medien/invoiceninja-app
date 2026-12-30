import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/self_hosted_ai.dart';

SelfHostedAiState _off(AssistantUnavailableReason reason) =>
    SelfHostedAiState.of(
      AssistantAvailability(available: false, reason: reason),
    );

AuthSession _session({bool hosted = false, bool admin = true}) => AuthSession(
  baseUrl: 'https://example.com',
  isHosted: hosted,
  accountId: 'acc',
  userId: 'u1',
  currentCompanyId: 'co1',
  companies: [
    AuthCompany(
      id: 'co1',
      name: 'Co',
      displayName: 'Co',
      permissions: '',
      isAdmin: admin,
      isOwner: false,
    ),
  ],
);

void main() {
  test('what the server reports decides the step', () {
    expect(
      SelfHostedAiState.of(AssistantAvailability.missing).assistant,
      SelfHostedAiStep.updateServer,
    );
    for (final reason in [
      AssistantUnavailableReason.mcpOff,
      AssistantUnavailableReason.webOrigin,
      AssistantUnavailableReason.noKey,
      AssistantUnavailableReason.notInBeta,
      AssistantUnavailableReason.other,
    ]) {
      expect(_off(reason).assistant, SelfHostedAiStep.setUp, reason: '$reason');
    }
    expect(
      _off(AssistantUnavailableReason.companyOff).assistant,
      SelfHostedAiStep.ready,
    );
    expect(
      SelfHostedAiState.of(
        const AssistantAvailability(available: true),
      ).assistant,
      SelfHostedAiStep.ready,
    );
  });

  test('MCP is on, off, or not known', () {
    expect(_off(AssistantUnavailableReason.mcpOff).mcpOn, isFalse);
    expect(_off(AssistantUnavailableReason.noKey).mcpOn, isTrue);
    expect(_off(AssistantUnavailableReason.companyOff).mcpOn, isTrue);
    expect(_off(AssistantUnavailableReason.other).mcpOn, isNull);
    expect(SelfHostedAiState.of(AssistantAvailability.missing).mcpOn, isNull);
    expect(mcpNeedsUpdate('5.13.53'), isTrue);
    expect(mcpNeedsUpdate('5.13.54'), isFalse);
    expect(mcpNeedsUpdate(''), isFalse);
    expect(mcpNeedsUpdate(null), isFalse);
  });

  test('the lines and addresses to copy', () {
    expect(mcpOrigins('https://in.example.com/'), 'https://in.example.com');
    expect(
      mcpOrigins('https://in.example.com', page: 'https://in.example.com'),
      'https://in.example.com',
    );
    expect(
      mcpOrigins('https://in.example.com', page: 'http://localhost:8080'),
      'https://in.example.com,http://localhost:8080',
    );
    expect(
      mcpAddress('https://in.example.com/sub/'),
      'https://in.example.com/sub/api/v1/mcp',
    );
    expect(assistantEnvLines('https://a.example').split('\n'), [
      'MCP_ENABLED=true',
      'MCP_ALLOWED_ORIGINS=https://a.example',
      'ANTHROPIC_API_KEY=<YOUR KEY>',
    ]);
  });

  test('only an admin of a server that is not ours', () {
    expect(selfHostedAiShown(_session()), isTrue);
    expect(selfHostedAiShown(_session(admin: false)), isFalse);
    expect(selfHostedAiShown(_session(hosted: true)), isFalse);
    expect(selfHostedAiShown(null), isFalse);
  });
}
