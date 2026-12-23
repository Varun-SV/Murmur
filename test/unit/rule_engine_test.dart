import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:murmur/core/nlp/rule_engine.dart';
import 'package:murmur/core/nlp/time_parser.dart';
import 'package:murmur/core/result.dart';

void main() {
  late RuleEngine engine;

  setUp(() {
    engine = RuleEngine();
    final result = engine.loadFromJson(
      File('assets/patterns/reminder_patterns.json').readAsStringSync(),
    );
    expect(result.isOk, isTrue, reason: 'Patterns JSON should parse cleanly');
  });

  group('English patterns', () {
    test('remind me to call John at 3pm — extracts task and time', () {
      final match = engine.match('remind me to call John at 3pm', 'en');
      expect(match, isNotNull);
      expect(match!.task, contains('call John'));
      expect(match.timeStr, contains('3pm'));
    });

    test('reminder to buy milk — no time', () {
      final match = engine.match('reminder to buy milk', 'en');
      expect(match, isNotNull);
      expect(match!.task, contains('buy milk'));
      expect(match.timeStr, isNull);
    });

    test("don't forget to pick up the kids — extracts task", () {
      final match = engine.match("don't forget to pick up the kids", 'en');
      expect(match, isNotNull);
      expect(match!.task, contains('pick up the kids'));
    });

    test('I need to submit the report by 5pm', () {
      final match = engine.match('I need to submit the report by 5pm', 'en');
      expect(match, isNotNull);
      expect(match!.task, contains('submit the report'));
      expect(match.timeStr, contains('5pm'));
    });

    test('we have to leave by 9', () {
      final match = engine.match('we have to leave by 9', 'en');
      expect(match, isNotNull);
      expect(match!.task, contains('leave'));
    });

    test('no match for casual speech', () {
      expect(engine.match('the weather is nice today', 'en'), isNull);
      expect(engine.match('hello world', 'en'), isNull);
    });
  });

  group('Hindi patterns', () {
    test('मुझे दवाई लेना याद दिलाना — extracts task', () {
      final match = engine.match('मुझे दवाई लेना याद दिलाना', 'hi');
      expect(match, isNotNull);
      expect(match!.task, contains('दवाई लेना'));
    });
  });

  group('Language fallback', () {
    test('unknown language falls back to English patterns', () {
      final match = engine.match('remind me to call John', 'zh');
      expect(match, isNotNull);
    });

    test('English patterns used when language has no entry', () {
      final match = engine.match('I need to call the dentist', 'de');
      expect(match, isNotNull);
    });
  });

  group('production rules and scheduling', () {
    final now = DateTime(2026, 5, 20, 14);
    final examples = {
      'Remind me to call the doctor tomorrow.': (
        'call the doctor',
        DateTime(2026, 5, 21, 9),
      ),
      'I need to check in at the hotel by 5 PM.': (
        'check in at the hotel',
        DateTime(2026, 5, 20, 17),
      ),
      'Remind me to call John tomorrow at 3:45 p.m.': (
        'call John',
        DateTime(2026, 5, 21, 15, 45),
      ),
      'Remind me in ten minutes to check the oven': (
        'check the oven',
        DateTime(2026, 5, 20, 14, 10),
      ),
      'Remind me to drink water in 1 hour': (
        'drink water',
        DateTime(2026, 5, 20, 15),
      ),
      'I should call Pat on Friday at noon': (
        'call Pat',
        DateTime(2026, 5, 22, 12),
      ),
      'I need to send the report at 3pm': (
        'send the report',
        DateTime(2026, 5, 20, 15),
      ),
    };
    for (final entry in examples.entries) {
      test(entry.key, () {
        final match = engine.matches(entry.key, 'en').single;
        expect(match.task, entry.value.$1);
        expect(TimeParser.parse(match.timeStr!, now: now), entry.value.$2);
      });
    }
    test('separates sentences and keeps non-time prepositions', () {
      final matches = engine.matches(
        'Hi. Remind me to check in at the hotel. Thanks! I need to feed the cat in 5 minutes.',
        'en',
      );
      expect(matches.map((m) => m.task), [
        'check in at the hotel',
        'feed the cat',
      ]);
      expect(matches.first.timeStr, isNull);
      expect(matches.last.timeStr, 'in 5 minutes');
    });
    test('ignores negation and malformed times', () {
      expect(engine.matches("Don't remind me to buy milk", 'en'), isEmpty);
      expect(TimeParser.parse('at 13pm'), isNull);
      expect(TimeParser.parse('at 10:78'), isNull);
      expect(TimeParser.parse('in 9999999999999999999999 hours'), isNull);
    });
  });

  group('Edge cases', () {
    test('empty string returns null', () {
      expect(engine.match('', 'en'), isNull);
    });

    test('match before load returns null', () {
      final freshEngine = RuleEngine();
      expect(freshEngine.match('remind me to do something', 'en'), isNull);
    });
  });
}
