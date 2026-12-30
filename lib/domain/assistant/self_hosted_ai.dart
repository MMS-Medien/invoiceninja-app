import 'package:admin/app/version.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';

/// Account Management → Integrations → AI.
const kSelfHostedAiRoute =
    '/settings/account_management/integrations/assistant';

/// Whether the AI page helps this user set AI up: an admin of a server that
/// isn't Invoice Ninja's own.
bool selfHostedAiShown(AuthSession? session) {
  final company = session?.currentCompany;
  return session != null &&
      !session.isHosted &&
      !session.isDemo &&
      company != null &&
      (company.isAdmin || company.isOwner);
}

/// Whether [serverVersion] is known to be too old for MCP. Unknown is not.
bool mcpNeedsUpdate(String? serverVersion) =>
    (serverVersion ?? '').trim().isNotEmpty &&
    !ServerFeatures.supports(serverVersion, ServerFeatures.mcp);

/// Loads a changed `.env`: the config cache, then the queue's workers, which
/// keep the old values until they restart.
const kLoadEnvCommand = 'php artisan optimize && php artisan queue:restart';

/// The same in Docker: recreates the containers with the new `.env`.
const kLoadEnvDockerCommand = 'docker compose up -d';

/// How far a self-hosted server is from having the assistant.
enum SelfHostedAiStep { updateServer, setUp, ready }

/// What a self-hosted server's last `/refresh` says about its AI features.
class SelfHostedAiState {
  const SelfHostedAiState({required this.assistant, this.mcpOn, this.reason});

  factory SelfHostedAiState.of(AssistantAvailability availability) {
    final reason = availability.reason;
    if (!availability.available && reason == null) {
      return const SelfHostedAiState(assistant: SelfHostedAiStep.updateServer);
    }
    return SelfHostedAiState(
      assistant: switch (reason) {
        null || AssistantUnavailableReason.companyOff => SelfHostedAiStep.ready,
        _ => SelfHostedAiStep.setUp,
      },
      // The server names the first thing missing, and MCP comes before all of
      // these.
      mcpOn: switch (reason) {
        AssistantUnavailableReason.mcpOff => false,
        AssistantUnavailableReason.notInBeta ||
        AssistantUnavailableReason.other => null,
        _ => true,
      },
      reason: reason,
    );
  }

  final SelfHostedAiStep assistant;

  /// Null where the server doesn't say.
  final bool? mcpOn;
  final AssistantUnavailableReason? reason;
}

/// The lines the server's `.env` needs. [origins] lets a browser use it too.
String assistantEnvLines(String origins) =>
    'MCP_ENABLED=true\n'
    'MCP_ALLOWED_ORIGINS=$origins\n'
    'ANTHROPIC_API_KEY=<YOUR KEY>';

/// The addresses a browser opens the app from: the server's own, and [page]
/// where the web app runs somewhere else.
String mcpOrigins(String serverUrl, {String? page}) =>
    {Uri.parse(serverUrl).origin, ?page}.join(',');

String mcpAddress(String serverUrl) =>
    '${serverUrl.replaceFirst(RegExp(r'/+$'), '')}/api/v1/mcp';

String claudeCodeCommand(String address) =>
    'claude mcp add --transport http invoice-ninja $address '
    '--header "X-API-TOKEN: <YOUR TOKEN>"';
