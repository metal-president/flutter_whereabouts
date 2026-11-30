import 'dart:async';

/// The time limits of one web `current` request.
///
/// The browser's own timeout starts once the user has answered the
/// permission prompt. This class adds two limits so the request always ends:
///
/// - while the prompt is open, the user has [promptLimit] to answer;
/// - once the permission is decided, the browser has [timeout] plus [grace]
///   to answer before the request ends.
///
/// [onTimeout] is called at most once, with the limit that passed.
final class PromptTimeout {
  /// Creates the limits; nothing runs until [promptOpen] or [decided].
  PromptTimeout({
    required this.timeout,
    required this.onTimeout,
    this.grace = const Duration(seconds: 2),
    this.promptLimit = defaultPromptLimit,
  });

  /// How long the user has to answer the permission prompt: 60 seconds, the
  /// default `promptTimeout` of `Whereabouts.current`.
  static const defaultPromptLimit = Duration(seconds: 60);

  /// The timeout of the request, counted once the permission is decided.
  final Duration timeout;

  /// How long after [timeout] the browser may still answer.
  final Duration grace;

  /// How long the user has to answer the permission prompt.
  final Duration promptLimit;

  /// Called once when a limit passes.
  final void Function(Duration limit) onTimeout;

  Timer? _prompt;
  Timer? _backstop;
  bool _done = false;

  /// The permission prompt is open: starts the [promptLimit].
  void promptOpen() {
    if (_done || _prompt != null || _backstop != null) return;
    _prompt = Timer(promptLimit, () => _fire(promptLimit));
  }

  /// The permission is decided (or cannot be told): starts [timeout] plus
  /// [grace], once.
  void decided() {
    if (_done || _backstop != null) return;
    _prompt?.cancel();
    _prompt = null;
    _backstop = Timer(timeout + grace, () => _fire(timeout));
  }

  /// The request ended: stops every limit.
  void cancel() {
    _done = true;
    _prompt?.cancel();
    _backstop?.cancel();
  }

  void _fire(Duration limit) {
    if (_done) return;
    cancel();
    onTimeout(limit);
  }
}
