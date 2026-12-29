import 'dart:async';

import 'package:admin/data/services/dictation.dart';
import 'package:flutter/widgets.dart';

/// What one dictation has heard, put together. A recognizer that starts again
/// after a pause drops what came before it, so a finished run of words is kept
/// once the next doesn't go on from it.
class DictationTranscript {
  String _kept = '';
  String _last = '';
  bool _settled = false;

  String get text => joinDictated(_kept, _last);

  void add(String text, {required bool settled}) {
    final next = text.trim();
    if (next.isEmpty) return;
    if (_settled && !_goesOn(next, _last)) _kept = joinDictated(_kept, _last);
    _last = next;
    _settled = settled;
  }

  /// Whether [next] is [last] with more after it (or put better), rather than
  /// a new start: it opens with the same words and isn't far shorter.
  static bool _goesOn(String next, String last) {
    List<String> words(String s) => s
        .toLowerCase()
        .split(RegExp(r'[\s.,!?;:]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final a = words(next);
    final b = words(last);
    if (a.isEmpty || b.isEmpty) return a.isEmpty == b.isEmpty;
    final opening = b.length < 2 ? 1 : 2;
    if (a.length < opening) return false;
    for (var i = 0; i < opening; i++) {
      if (a[i] != b[i]) return false;
    }
    return a.length * 2 >= b.length;
  }
}

/// [a] then [b], with a space where neither has one.
String joinDictated(String a, String b) {
  if (a.isEmpty || b.isEmpty) return '$a$b';
  final spaced =
      RegExp(r'\s$').hasMatch(a) ||
      RegExp(r'^[\s.,!?;:)]').hasMatch(b) ||
      _unspaced.hasMatch(b);
  return spaced ? '$a$b' : '$a $b';
}

/// Chinese, Japanese, Thai, Lao and Khmer, which put no space between words.
final _unspaced = RegExp(
  r'^[\u0E00-\u0EFF\u1780-\u17FF\u3040-\u30FF\u3400-\u9FFF]',
);

/// The composer's microphone (docs/ai-assistant.md § Dictation): puts what is
/// said where the caret was, for the user to check. It never sends, and what
/// the user types always wins: the first key ends it.
class AssistantDictation extends ChangeNotifier {
  AssistantDictation({required this.dictation, required this.text}) {
    text.addListener(_onText);
    _life = AppLifecycleListener(onHide: stop, onResume: _cameBack);
  }

  final Dictation dictation;
  final TextEditingController text;
  late final AppLifecycleListener _life;

  /// A pause this long after the last word ends it.
  static const pause = Duration(seconds: 3);

  /// Nothing said for this long, and it gives up.
  static const silence = Duration(seconds: 8);

  /// The device gets this long to finish the last words after a stop.
  static const finishing = Duration(seconds: 2);

  DictationStatus _status = DictationStatus.unavailable;
  DictationStatus get status => _status;

  /// Whether there is a microphone to show.
  bool get isAvailable =>
      _status.access != DictationAccess.unavailable &&
      _status.access != DictationAccess.restricted;

  bool _listening = false;
  bool get isListening => _listening;

  /// Why the last one came to nothing, until the user types or tries again.
  DictationEnd? _problem;
  DictationEnd? get problem => _problem;

  /// How loud it is, apart: it changes many times a second.
  final ValueNotifier<double> level = ValueNotifier(0);

  StreamSubscription<DictationEvent>? _events;
  Timer? _timer;
  DictationTranscript _said = DictationTranscript();
  String _before = '';
  String _after = '';

  /// What this wrote last: any other text is the user's.
  String _written = '';
  String _locale = '';
  bool _disposed = false;

  Future<void> load(String locale) async {
    _locale = locale;
    final status = await dictation.status(locale);
    if (_disposed || locale != _locale) return;
    _status = status;
    notifyListeners();
  }

  /// Back from the system's settings, perhaps with the switch on.
  Future<void> _cameBack() async {
    if (_locale.isEmpty) return;
    await load(_locale);
    if (_disposed || _status.access != DictationAccess.granted) return;
    if (_problem == DictationEnd.denied) _end(null);
  }

  /// Asks the system, after the app's own explanation; true once it may
  /// listen.
  Future<bool> request() async {
    final answer = await dictation.request();
    if (_disposed) return false;
    await load(_locale);
    if (_disposed) return false;
    // Refused this once, though Android may ask again: say so all the same.
    if (answer == DictationAccess.denied ||
        _status.access == DictationAccess.denied) {
      showDenied();
    }
    return _status.access == DictationAccess.granted;
  }

  void showDenied() => _end(DictationEnd.denied);

  void start() {
    if (_disposed || _listening) return;
    _drop();
    final value = text.value;
    final at = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    _before = at.textBefore(value.text);
    _after = at.textAfter(value.text);
    _written = value.text;
    _said = DictationTranscript();
    _problem = null;
    _listening = true;
    level.value = 0;
    _events = dictation.listen(_locale).listen(_onEvent);
    _wait(silence, stop);
    notifyListeners();
  }

  void _wait(Duration time, VoidCallback then) {
    _timer?.cancel();
    _timer = Timer(time, then);
  }

  void _onEvent(DictationEvent event) {
    switch (event) {
      case DictationLevel(level: final value):
        if (_listening) level.value = value;
      case DictationWords(text: final heard, :final settled):
        final was = _said.text;
        _said.add(heard, settled: settled);
        if (_said.text == was) return;
        _write();
        if (_listening) _wait(pause, stop);
      case DictationEnded(:final reason):
        // Words are worth more than how it ended.
        final heard = _said.text.isNotEmpty;
        _drop();
        _end(heard || reason == DictationEnd.done ? null : reason);
    }
  }

  void _write() {
    final head = joinDictated(_before, _said.text);
    _written = joinDictated(head, _after);
    text.value = TextEditingValue(
      text: _written,
      selection: TextSelection.collapsed(offset: head.length),
    );
  }

  void _onText() {
    if (text.text == _written) return;
    _written = text.text;
    if (_events != null) cancel();
    if (_problem != null) {
      _problem = null;
      notifyListeners();
    }
  }

  void _end(DictationEnd? problem) {
    _listening = false;
    _problem = problem;
    level.value = 0;
    notifyListeners();
  }

  void _drop() {
    _timer?.cancel();
    _timer = null;
    unawaited(_events?.cancel());
    _events = null;
  }

  /// Stops listening and keeps the words: the last of them may still be put
  /// right for a moment.
  void stop() {
    if (!_listening) return;
    _listening = false;
    level.value = 0;
    unawaited(dictation.stop());
    _wait(finishing, () {
      final heard = _said.text.isNotEmpty;
      cancel();
      _end(heard ? null : DictationEnd.nothing);
    });
    notifyListeners();
  }

  /// Over at once, what it wrote left as it is: the text is the user's now.
  void cancel() {
    if (_events == null) return;
    _drop();
    unawaited(dictation.cancel());
    if (_listening) _end(null);
  }

  @override
  void dispose() {
    cancel();
    _disposed = true;
    _life.dispose();
    text.removeListener(_onText);
    level.dispose();
    super.dispose();
  }
}
