import 'dart:convert';

import 'package:dourstuff/data/local/account_command_validation.dart';
import 'package:dourstuff/domain/account_sync.dart';
import 'package:dourstuff/domain/account_task_validation.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

void main() {
  test('account descriptions are capped to fit one operation', () {
    for (final text in [
      '',
      '  body\n\t\r😀  ',
      'a' * maxAccountDescriptionUnits,
      '😀' * (maxAccountDescriptionUnits ~/ 2),
    ]) {
      expect(validAccountDescription(text), isTrue);
      expect(accountDescriptionProblem(text), isNull);
    }
    for (final text in [
      'a' * (maxAccountDescriptionUnits + 1),
      '${'😀' * (maxAccountDescriptionUnits ~/ 2)}a',
      'a\u0000b',
      'a\u0001b',
      'a\u000bb',
      'a\u001fb',
      'a\ud800',
      '\udc00a',
    ]) {
      expect(validAccountDescription(text), isFalse);
      expect(accountDescriptionProblem(text), isNotNull);
    }
    for (final value in [null, 1, true, [], {}]) {
      expect(validAccountDescription(value), isFalse);
    }
    // The guest limit is unchanged: a longer guest description stays valid
    // there, and only an account refuses it.
    expect(
      () => TaskDraft(title: 'X', description: 'a' * 100000).validate(),
      returnsNormally,
    );
  });

  test('the largest valid edit fits one operation', () {
    // Worst cases per unit: three bytes for a description, six for a title,
    // whose control characters are not refused. Base and new value both
    // travel, from a predecessor base, which is the longer kind.
    final device = const Uuid().v4();
    final previous = const Uuid().v4();
    final description = '€' * maxAccountDescriptionUnits;
    final title = '\u0001' * 500;
    // A timed due is at most about 120 bytes longer than this date, twice;
    // the margin below covers it without a time-zone database.
    final due = {'kind': 'date', 'date': '9999-12-31'};
    final status = {'status': 'completed', 'completed_at': -8640000000000000};
    FieldPatch patch(Object? value) =>
        FieldPatch(PredecessorBase(previous, 9007199254740990, value), value);
    final operation = AccountOperation(
      operationId: const Uuid().v4(),
      deviceEpoch: device,
      sequence: 9007199254740991,
      entity: SyncEntity(SyncEntityKind.task, [const Uuid().v4()]),
      command: 'task.edit',
      patches: {
        'title': patch(title),
        'description': patch(description),
        'priority': patch('medium'),
        'estimate_minutes': patch(5256000),
        'due': patch(due),
        'status_group': patch(status),
      },
      provenance: {'occurred_at': -8640000000000000},
    );
    expect(validLocalAccountCommand(operation), isTrue);
    final bytes = utf8.encode(jsonEncode(operation.toJson())).length;
    // PostgreSQL's JSONB text adds a space after each ':' and ','; leave
    // room for that.
    expect(bytes + 2 * 120, lessThan(maxAccountOperationBytes - 4096));
  });

  test('estimate validation matches nullable whole-minute draft range', () {
    for (final value in <int?>[null, 1, 5256000]) {
      expect(validAccountEstimate(value), isTrue);
      expect(
        () => TaskDraft(title: 'X', estimateMinutes: value).validate(),
        returnsNormally,
      );
    }
    for (final value in [0, -1, 5256001]) {
      expect(validAccountEstimate(value), isFalse);
      expect(
        () => TaskDraft(title: 'X', estimateMinutes: value).validate(),
        throwsArgumentError,
      );
    }
    for (final value in [1.0, true, '1', [], {}]) {
      expect(validAccountEstimate(value), isFalse);
    }
  });

  test('status completion is atomic and uses native DateTime bounds', () {
    for (final status in ['todo', 'in_progress', 'cancelled']) {
      expect(
        validAccountStatusGroup({'status': status, 'completed_at': null}),
        isTrue,
      );
      expect(
        validAccountStatusGroup({'status': status, 'completed_at': 0}),
        isFalse,
      );
    }
    for (final instant in [-8640000000000000, -1, 0, 8640000000000000]) {
      expect(
        validAccountStatusGroup({
          'status': 'completed',
          'completed_at': instant,
        }),
        isTrue,
      );
      expect(
        DateTime.fromMillisecondsSinceEpoch(
          instant,
          isUtc: true,
        ).millisecondsSinceEpoch,
        instant,
      );
    }
    for (final instant in [
      null,
      true,
      '100',
      1.0,
      -8640000000000001,
      8640000000000001,
    ]) {
      expect(
        validAccountStatusGroup({
          'status': 'completed',
          'completed_at': instant,
        }),
        isFalse,
      );
    }
  });

  test('status requires exactly both supported members', () {
    for (final value in [
      null,
      [],
      'completed',
      {},
      {'status': 'todo'},
      {'status': 'unknown', 'completed_at': null},
      {'status': 'todo', 'completed_at': null, 'extra': true},
    ]) {
      expect(validAccountStatusGroup(value), isFalse);
    }
  });
}
