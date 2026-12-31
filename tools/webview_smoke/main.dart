// The app's own runner with one web view open and nothing else of the app: no
// sign-in, no store. Built with `-t` for check_windows.ps1, which closes its
// window and checks it exits as it should (docs/windows-web-view.md). Logs to
// $NINJA_WEBVIEW_SMOKE_LOG.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:webview_flutter_windows/webview_flutter_windows.dart';

import 'package:admin/app/native_window.dart';
import 'package:admin/ui/core/widgets/windows_web_view.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final path = Platform.environment['NINJA_WEBVIEW_SMOKE_LOG'];
  void log(String line) {
    if (path == null) return;
    File(path).writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
  }

  Logger.root.onRecord.listen((r) => log('${r.message}: ${r.error ?? ''}'));
  // The runner asks before it closes, as in the app.
  unawaited(NativeWindow.instance.listenForNativeEvents());
  // As a user who allows crash reports, so that a crash leaves one to print.
  await const MethodChannel(
    'invoice_ninja/hang_watchdog',
  ).invokeMethod<Object?>('ping', {'report': true, 'framePending': false});

  final controller = await startWindowsWebView();
  if (controller == null) {
    log('NO WEB VIEW');
    return;
  }
  controller.loadingState.listen((state) {
    if (state == LoadingState.navigationCompleted) log('READY');
  });
  controller.onLoadError.listen((error) => log('LOAD FAILED $error'));
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Webview(controller),
    ),
  );
  await controller.loadStringContent('<h1>Invoice Ninja</h1>');
}
