import 'package:logging/logging.dart';

import 'package:admin/app/env.dart';
import 'package:admin/data/repositories/auth_repository.dart';

/// Signs a demo build in ([Env.isDemoBuild]) to the public demo account.
///
/// With the baked-in token first. Anyone signed in to that account elsewhere
/// can end all its sessions, which replaces every token until the server's
/// data is next reset, and the page then opened on `/login`. So a refused
/// token falls back to the account's public email and password.
Future<void> signInToDemo(AuthRepository auth) async {
  try {
    await auth.loginWithToken(
      baseUrl: Env.demoApiUrl,
      isHosted: false,
      token: Env.demoApiToken,
    );
  } catch (e, st) {
    Logger('demo').warning('Demo token refused, using the login', e, st);
    await auth.login(
      baseUrl: Env.demoApiUrl,
      isHosted: false,
      email: Env.demoEmail,
      password: Env.demoPassword,
    );
  }
}
