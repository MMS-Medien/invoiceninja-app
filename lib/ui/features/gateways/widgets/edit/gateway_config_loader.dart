import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/confirm_password_sheet.dart';
import 'package:admin/ui/core/widgets/notify.dart' show formatNotifyError;
import 'package:admin/ui/features/gateways/view_models/company_gateway_edit_view_model.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';

/// The Credentials tab of a gateway whose credentials the server sends only
/// when asked (docs/withheld-values.md): asks on opening, and where the server
/// wants the password first, says so beside a Show button. Never the empty
/// form, which would read as "no credentials".
class GatewayConfigLoader extends StatefulWidget {
  const GatewayConfigLoader({super.key, required this.vm});

  final CompanyGatewayEditViewModel vm;

  @override
  State<GatewayConfigLoader> createState() => _GatewayConfigLoaderState();
}

class _GatewayConfigLoaderState extends State<GatewayConfigLoader> {
  @override
  void initState() {
    super.initState();
    // After the frame: the fetch notifies the view model this is built from.
    // An earlier answer stands: coming back to the tab asks nothing again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final vm = widget.vm;
      if (mounted && !vm.configLocked && vm.configError == null) {
        unawaited(vm.loadConfig());
      }
    });
  }

  Future<void> _show() async {
    final vm = widget.vm;
    final cache = context.read<Services>().passwordCache;
    // A password confirmed elsewhere since then may already do.
    await vm.loadConfig();
    while (vm.configLocked) {
      if (!mounted) return;
      final ok = await showConfirmPasswordSheet(
        context,
        cache: cache,
        afterRejection: true,
        wrongPassword: vm.configPasswordRefused,
      );
      if (!ok) return;
      await vm.loadConfig();
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final error = vm.configError;
    return SettingsFormShell(
      child: FormSection(
        title: context.tr('credentials'),
        children: [
          if (vm.configLocked || error != null) ...[
            Text(
              error == null
                  ? context.tr('confirm_password_message')
                  : formatNotifyError(error),
              style: TextStyle(color: context.inTheme.ink2),
            ),
            SizedBox(height: InSpacing.md(context)),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                key: const ValueKey('gateway_config_show'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 40),
                ),
                onPressed: vm.configLoading ? null : _show,
                icon: Icon(
                  error == null ? Icons.visibility_outlined : Icons.refresh,
                  size: 18,
                ),
                label: Text(context.tr(error == null ? 'show' : 'retry')),
              ),
            ),
          ] else
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }
}
