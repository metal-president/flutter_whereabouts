import 'package:flutter_test/flutter_test.dart';
import 'package:whereabouts/src/web/prompt_timeout.dart';

void main() {
  const timeout = Duration(milliseconds: 60);
  const grace = Duration(milliseconds: 20);
  const promptLimit = Duration(milliseconds: 150);
  late List<Duration> fired;
  late PromptTimeout limits;

  setUp(() {
    fired = [];
    limits = PromptTimeout(
      timeout: timeout,
      grace: grace,
      promptLimit: promptLimit,
      onTimeout: fired.add,
    );
  });
  tearDown(() => limits.cancel());

  Future<void> wait(int ms) => Future.delayed(Duration(milliseconds: ms));

  test('the user has a limited time to answer the prompt', () async {
    limits.promptOpen();
    await wait(100);
    // Longer than the timeout, but still within the prompt limit.
    expect(fired, isEmpty);
    await wait(80);
    expect(fired, [promptLimit]);
  });

  test('the timeout starts once the prompt is answered', () async {
    limits.promptOpen();
    await wait(100);
    limits.decided();
    await wait(60);
    expect(fired, isEmpty);
    await wait(50);
    expect(fired, [timeout]);
  });

  test('an already decided permission starts the timeout at once', () async {
    limits.decided();
    await wait(110);
    expect(fired, [timeout]);
  });

  test('fires at most once, and not after cancel', () async {
    limits.decided();
    limits.decided();
    limits.promptOpen();
    await wait(200);
    expect(fired, [timeout]);

    final other = PromptTimeout(
      timeout: timeout,
      grace: grace,
      promptLimit: promptLimit,
      onTimeout: fired.add,
    )..promptOpen();
    other.cancel();
    await wait(200);
    expect(fired, [timeout]);
  });

  test('the prompt limit is 60 seconds by default', () {
    expect(PromptTimeout.defaultPromptLimit, const Duration(seconds: 60));
  });
}
