# Diagnostics log

Debug-only on-disk capture so future Claude sessions can read what went wrong without the user copy-pasting console output. Wired in `lib/app/diagnostics_log.dart` + `lib/main.dart`; surfaced in Settings → Advanced → System Logs. **Release builds disable this entirely** (`Services.diagnosticsLog == null`, no handlers registered).

What's captured automatically (debug only):
- Uncaught Flutter errors via `FlutterError.onError`.
- Uncaught async errors via `PlatformDispatcher.instance.onError` + `runZonedGuarded`.
- Every `Logger` record at `WARNING` or higher (uses the same `redact()` helper as `lib/app/logging.dart`).

What the user can trigger explicitly:
- **Append outbox snapshot** button on System Logs — dumps stale rows for the active company (dead + in_flight + pending parked > 24 h). Uses `OutboxDao.staleRowsForCompany`. Payload bodies are intentionally omitted (only `payload_size` is written) to keep the file small.

**Disabled on web.** `DiagnosticsLog.open()` resolves a path via `path_provider`, which has no web implementation. `_initDiagnostics()` early-returns `null` on web (`kIsWeb`), exactly as it does in release. There is no on-disk diagnostics log on web.

File layout:
- Path: `getApplicationSupportDirectory()/claude-diagnostics.log` (next to the encrypted Drift DB).
- Rotation: at 512 KB, current file is renamed to `<name>.log.1` (one backup, overwritten on each rotation).
- Format: plain text, one record per line, ISO-8601 UTC timestamps, indented stack lines under the head line.
- gitignored as `claude-diagnostics.log*` (the rotated `.log.1` isn't caught by the generic `*.log` rule).

**To check the log in a future Claude session**, the user can say *"read the diagnostics log"*. The path isn't a constant — it resolves at runtime per platform — so Claude reads it from one of these sources (in order of cost):
1. Settings → Advanced → System Logs displays the absolute path with a copy button; the user can paste it.
2. Boot logs the path via `Logger('main').info('Diagnostics log open at <path>')` — visible in the Xcode/IDE console.
3. On macOS dev, the conventional path is `~/Library/Containers/<bundle-id>/Data/Library/Application Support/<bundle-id>/claude-diagnostics.log` (or, outside the App Sandbox, `~/Library/Application Support/<bundle-id>/`).

Once you have the path, `Read <path>` (or `Read <path>.1` for the rotated backup) ingests it. Lines are pre-redacted, but the file still contains real company/entity ids — treat as user data.

**Release builds do have one native capture: Windows freezes.** The runner's watchdog writes a minidump and a JSON sidecar to `%LOCALAPPDATA%\InvoiceNinja\hangs\` when the app stops responding, and they are sent to Sentry when crash reports are (§ When an error report is sent) — see `docs/windows-hang-reports.md`.

## A widget that throws in a release build shows its error, not a grey box

Outside debug, `main.dart` sets `ErrorWidget.builder = releaseErrorWidgetBuilder` (`lib/ui/core/widgets/release_error_widget.dart`). A widget that throws while building draws "An error occurred", the exception, and **Copy Error** (version, platform, exception, top 40 stack lines) instead of Flutter's plain light-grey box. Debug keeps the red screen.

- Why: invoiceninja/app#211 was a whole window of the grey box on an Intel Mac, before sign-in. Sentry sends nothing before sign-in (§ When an error report is sent), so the user's copy is the only report there is.
- It must render with nothing above it: no theme, `Localization`, `Directionality` or `MediaQuery`. Tokens fall back to `InTheme.light` / `.dark` by platform brightness, strings to English. Its theme and `Localization` lookups are caught: if one of those is what threw, an uncaught lookup here would throw again and recurse through the builder.
- It fills a bounded axis and takes 560×360 on an unbounded one, with zero intrinsics, so it is safe in a scrollable or under an `IntrinsicHeight` (a `LayoutBuilder` throws there). The framework's `RenderErrorBox` takes 100000 on an unbounded axis, which would centre the panel 50000 px down a list.
- Below 280×220 it paints only a neutral fill and keeps focus out of the panel (`ExcludeFocus`, fed by the render box after layout). The panel is still laid out, so focus traversal never measures an unlaid button (`docs/upstream-workarounds.md` entry 17).
- A release error still prints to stdout, so launching the binary from Terminal (`"/Applications/Invoice Ninja.app/Contents/MacOS/Invoice Ninja"`) shows it too.
- Pinned by `test/ui/core/widgets/release_error_widget_test.dart`.

## When an error report is sent

`sentryShouldSend` (`lib/app/sentry_gate.dart`) is the one rule, asked for every event on every platform:

- **Signed in to the hosted service:** always. The account's `report_errors` is not consulted.
- **Signed in to a self-hosted server:** only while the account's `report_errors` is on.
- **Signed out, a debug build, the web demo, F-Droid, or a build with no `IN_SENTRY_DSN`:** never.

**A native crash can't ask.** The crash reporter's native part sends it by itself on the next launch, before anybody is signed in. So `NativeCrashConsent` (`lib/app/native_crash_consent.dart`) keeps the last answer in a file and the native part is started only on a yes: from the launch after the first allowed sign-in, never before one. Signing out, or signing in to an account that may not send, stops the reporter for the rest of that run if the native part was started. While the native part is off, Dart errors still go, over HTTP: the Flutter SDK's own transport hands them to the native part, which would drop them. A file and not a device preference, because it is read before the local store opens.

It covers the native SDK's events, the Windows hang and crash reports, and the web's own reporter. Every Dart report passes `errorReportText` (`lib/app/error_report_text.dart`): `redact`, plus a database error without its statement and a parse error without the text it was reading. A native crash holds no such text.

## A native crash or hang report is read with that release's symbols

A Dart error arrives with its function names on every platform: no build is obfuscated or split. A native report (a crash, a Mac hang, an ANR, a Windows hang's dump) arrives as addresses, since Sentry is sent no symbols; the App Hanging group (`FLUTTER-ADMIN-3`) read `<redacted>` in every frame. From 5.1.51 each store workflow keeps its own build's symbols as an artifact of the release's run, for 90 days, in a step that can't fail the release:

| Artifact | What it holds |
|---|---|
| `symbols-macos`, `symbols-ios` | the archive's dSYMs; `App.framework.dSYM` is the Dart code |
| `symbols-android` | R8's `proguard.map` and the native libraries' symbols, out of the bundle's `BUNDLE-METADATA` (Play Console has them too) |
| `symbols-web` | the source maps of `main.dart.wasm` and `main.dart.js` (below) |
| `symbols-windows`, `symbols-snap`, `symbols-appimage` | `app.so.symbols`, the stripped Dart code's names (`--save-debugging-info`, and not `--split-debug-info`, which would take the names out of ordinary Dart errors) |

- **Mac and iPhone:** `tools/sentry_symbolicate.py <issue> <folder>` names the frames with `atos` and groups the reports by stack.
- **The Flutter engine's own symbols** are on Flutter's storage for each engine revision, so they are not kept.
- **Not covered:** the Windows runner's own C++ (no PDB is built). The F-Droid build sends no reports.
- For an older release, rebuild the tag's Dart code (`flutter assemble … release_macos_bundle_flutter_assets`, the workflow's dart-defines) and pass `--assume-app`: trust the names only where the call chain makes sense.

## A frozen app is reported on a Mac or iPhone only while it is in front

`HangTrackingObserver` (`lib/app/hang_tracking_observer.dart`) pauses the crash reporter's freeze watch whenever the app is not `resumed`. macOS gives an app nobody is looking at very little processor time, so two seconds pass inside ordinary work. Of 376 Mac reports from 12 to 31 December 2026, 355 came with the app in the background (347 of them for over five minutes) and 4 with it in front. Ten from one Mac on 31 December, read with 5.1.49's symbols, were stopped in ten unrelated places (a refresh, a sort, a socket reconnect, garbage collection) nine hours after the app was last in front. A report that arrives now is worth reading.

## A web report is read with that build's source maps

The web app reports its own errors (docs/web-platform-differences.md § Errors on the web reach our Sentry through our own reporter), and unlike a native Dart error, a web one has no names in it: a frame is `wasm-function[2345]` or a two- or three-letter name, at a position in the built file. The position differs in every build, so only that release's maps can read it, and Sentry groups the same bug apart from one release to the next.

```sh
gh run download <deploy-all run> -R invoiceninja/app -n symbols-web -D /tmp/webmaps
python3 -I tools/web_symbolicate.py /tmp/webmaps main.dart.wasm:1:1715005
```

- The position is `file:line:column` as Sentry shows it. A WebAssembly module is one line, so there the column is the byte offset plus one. A whole trace can be pasted on standard input, a browser's own (`…:0x1a2b3c`) too.
- `web.yml` builds with `--source-maps` and moves the maps out of `build/web` before anything hashes, copies or serves it: they are not on our site nor in the self-hosted tarball. On 5.1.50's code the maps are 18 and 23 MB, and the shipped `main.dart.wasm` and `main.dart.js` each grow by under 40 bytes: the name of a map, which a browser's developer tools ask for and don't find. (`flutter.js.map`, Flutter's own, always shipped and still does.)
- On Cloudflare `main.dart.js` ships in parts and runs from a Blob, joined unchanged, so its positions are the whole file's.
- A Safari that runs the WebAssembly build gives function numbers with no offsets, which the maps can't read.
