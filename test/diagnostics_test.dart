import 'package:dourstuff/app/diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a reported failure carries its type and frames, never its text', () {
    const secret = 'Buy a present for the surprise party';
    late StackTrace stack;
    late Object error;
    try {
      throw StateError(secret);
    } on StateError catch (e, s) {
      error = e;
      stack = s;
    }
    final line = describeFailure('quick add', error, stack);
    expect(line, startsWith('DoUrStuff failure in quick add: StateError at '));
    expect(line, contains('diagnostics_test.dart'));
    expect(line, isNot(contains(secret)));
  });
}
