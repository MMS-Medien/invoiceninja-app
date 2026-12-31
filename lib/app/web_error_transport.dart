/// How a web error report leaves the page (`web_error_reporter.dart`).
///
/// Conditional-import seam in the house style (default file = web, the
/// `dart.library.io` override = native — see CLAUDE.md § Web). Native builds
/// report through `package:store_services` or not at all, so their half does
/// nothing.
library;

export 'package:admin/app/web_error_transport_web.dart'
    if (dart.library.io) 'package:admin/app/web_error_transport_io.dart';
