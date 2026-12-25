import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:murmur/core/nlp/rule_engine.dart';
import 'package:murmur/core/nlp/time_parser.dart';

void main() {
  final engine =
      RuleEngine()..loadFromJson(
        File('assets/patterns/reminder_patterns.json').readAsStringSync(),
      );
  final now = DateTime(2026, 5, 20, 14);
  final tomorrow = DateTime(2026, 5, 21, 9);
  for (final (phrase, expected) in [
    ('मुझे कल सुबह नौ बजे डॉक्टर को फ़ोन करना है।', tomorrow),
    ('നാളെ രാവിലെ ഒമ്പത് മണിക്ക് ഡോക്ടറെ വിളിക്കണം.', tomorrow),
    ('Remind me kal subah 9 baje to call the doctor', tomorrow),
    ('നാളെ രാവിലെ 9 മണിക്ക് doctor നെ call ചെയ്യണം', tomorrow),
    ('मुझे tomorrow at 9 am doctor को call करना है', tomorrow),
    ('कल शाम ५ बजे मीटिंग है', DateTime(2026, 5, 21, 17)),
    ('Set an alarm for tomorrow at 9 a.m.', tomorrow),
    ('Set an alarm for tomorrow at 7.30am.', DateTime(2026, 5, 21, 7, 30)),
    ('कल सुबह ७.३० बजे अलार्म लगाओ', DateTime(2026, 5, 21, 7, 30)),
    ('നാളെ രാവിലെ 7.30 മണിക്ക് അലാറം വെക്കണം', DateTime(2026, 5, 21, 7, 30)),
    ('Set an alarm in five minutes.', now.add(const Duration(minutes: 5))),
    ('कल सुबह नौ बजे अलार्म लगाओ', tomorrow),
    ('നാളെ രാവിലെ 9 മണിക്ക് അലാറം വെക്കണം', tomorrow),
    ('Remind me to call mom in 5 minutes', now.add(const Duration(minutes: 5))),
    (
      'पाँच मिनट बाद मुझे दवा लेना याद दिलाना',
      now.add(const Duration(minutes: 5)),
    ),
    (
      'പത്ത് മിനിറ്റ് കഴിഞ്ഞ് മരുന്ന് കഴിക്കണം',
      now.add(const Duration(minutes: 10)),
    ),
    ('My meeting is tomorrow at 9 am', tomorrow),
    ('I have a dentist appointment tomorrow at 9 am', tomorrow),
  ]) {
    test(phrase, () {
      final items = engine.matches(phrase, 'en').toList();
      expect(items, hasLength(1));
      expect(items.single.timeStr, isNotNull);
      expect(TimeParser.parse(items.single.timeStr!, now: now), expected);
      expect(items.single.task, isNotEmpty);
    });
  }
  for (final phrase in [
    "Don't set an alarm for 7 am",
    "I don't need to call tomorrow",
    'मुझे डॉक्टर को फोन नहीं करना है',
    'നാളെ വിളിക്കേണ്ട',
    'Yesterday I had an appointment at 9 am',
    'Is there a meeting tomorrow?',
    'My alarm went off yesterday',
  ]) {
    test('ignore $phrase', () => expect(engine.matches(phrase, 'en'), isEmpty));
  }
}
