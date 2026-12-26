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
  for (final (clock, hour) in [
    ('ത്രീ പി എം', 15),
    ('സിക്സ് പി എം', 18),
    ('ത്രീപി എം', 15),
    ('രാവിലെ ആറുമണിക്ക്', 6),
    ('വൈകീട്ട് അഞ്ചുമണിക്കു', 17),
    ('ഉച്ചയ്ക്ക് മൂന്നു മണക്ക്', 15),
    ('രാത്രി എട്ടു മണിയ്ക്ക്', 20),
    ('ഏഴ് എ എം', 7),
    ('ടെൻഎ എം', 10),
    ('എയ്റ്റ് പി എം', 20),
    ('നൈൻ എഎം', 9),
    ('൬ പി എം', 18),
    ('സിക്സ് pm', 18),
    ('three പി എം', 15),
  ]) {
    test('Malayalam clock $clock preserves raw phrase and task', () {
      final sentence = 'ഞാൻ നാളെ $clock ഫോട്ടോ അയക്കാം';
      final item = engine.matches(sentence, 'ml-en').single;
      expect(item.task, contains('ഫോട്ടോ അയക്കാം'));
      expect(item.timeStr, 'നാളെ $clock');
      expect(
        TimeParser.parse(item.timeStr!, now: now),
        DateTime(2026, 5, 21, hour),
      );
    });
  }
  test('leave incomplete, conflicting and conditional times for review', () {
    for (final sentence in [
      'നാളെ ഫോട്ടോ അയക്കാം പി എം',
      'നാളെ ത്രീ പി എം അല്ലെങ്കിൽ സിക്സ് പി എം ഫോട്ടോ അയക്കാം',
      'സമയം ഉണ്ടെങ്കിൽ നാളെ ത്രീ പി എം ഫോട്ടോ അയക്കാം',
      'നാളെ ആറുമണിക്ക് അലാറം വെക്കണം',
    ]) {
      expect(
        TimeParser.needsReview(
          sentence,
          TimeParser.findIn(sentence),
          alarm: true,
        ),
        isTrue,
        reason: sentence,
      );
    }
    expect(TimeParser.findIn('ഫോർ ഫോട്ടോ അയക്കാം'), isNull);
    expect(TimeParser.parse('13 പി എം', now: now), isNull);
  });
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
