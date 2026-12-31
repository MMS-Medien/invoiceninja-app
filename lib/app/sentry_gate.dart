import 'package:flutter/foundation.dart';

import 'package:admin/app/env.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';

/// Single source of truth for whether an error event is sent. Signed in to the
/// hosted service, it is; signed in to a self-hosted server, only while the
/// account's `report_errors` is on. Pure + top-level so the policy is
/// unit-testable in isolation (the project's "pure fn for testability"
/// pattern); every reporter asks it for each event and drops the event when it
/// yields false.
///
/// Default-deny by construction: callers pass `false` for both when there is
/// no session ([sessionSendsErrors]), so nothing is sent while signed out.
bool sentryShouldSend({required bool isHosted, required bool reportErrors}) =>
    isHosted || reportErrors;

/// [sentryShouldSend] for [session], the one signed in now, or null.
bool sessionSendsErrors(AuthSession? session) => sentryShouldSend(
  isHosted: session?.isHosted ?? false,
  reportErrors: session?.reportErrors ?? false,
);

/// Whether this build can report errors from the browser at all: a release (or
/// profile) web build with a DSN, and not the demo. Constant-false on native,
/// where `package:store_services` reports or nothing does.
bool get webErrorReportsBuilt =>
    kIsWeb &&
    !kDebugMode &&
    !Env.demoMode &&
    !Env.isDemoBuild &&
    Env.sentryDsn.isNotEmpty;
