// Convert only the words inside a time expression. Leave the task in the
// speaker's language and preserve the original spoken time on the reminder.
class SpokenTime {
  static const _words = {
    'कल': 'tomorrow',
    'kal': 'tomorrow',
    'നാളെ': 'tomorrow',
    'naale': 'tomorrow',
    'nale': 'tomorrow',
    'आज': 'today',
    'aaj': 'today',
    'ഇന്ന്': 'today',
    'innu': 'today',
    'सुबह': 'am',
    'सवेरे': 'am',
    'subah': 'am',
    'രാവിലെ': 'am',
    'ravile': 'am',
    'raavile': 'am',
    'morning': 'am',
    'शाम': 'pm',
    'रात': 'pm',
    'दोपहर': 'pm',
    'shaam': 'pm',
    'sham': 'pm',
    'raat': 'pm',
    'വൈകിട്ട്': 'pm',
    'വൈകുന്നേരം': 'pm',
    'വൈകീട്ട്': 'pm',
    'രാത്രി': 'pm',
    'ഉച്ചയ്ക്ക്': 'pm',
    'evening': 'pm',
    'afternoon': 'pm',
    'night': 'pm',
    'बजे': 'clock',
    'बजकर': 'clock',
    'baje': 'clock',
    'മണിക്ക്': 'clock',
    'മണി': 'clock',
    'മണിയ്ക്ക്': 'clock',
    'manikku': 'clock',
    'manik': 'clock',
    'मिनट': 'minutes',
    'മിനിറ്റ്': 'minutes',
    'മിനിറ്റിനു': 'minutes',
    'മിനിറ്റിന്': 'minutes',
    'घंटे': 'hours',
    'घंटा': 'hours',
    'മണിക്കൂർ': 'hours',
    'മണിക്കൂറിന്': 'hours',
    'बाद': 'later',
    'में': 'later',
    'baad': 'later',
    'കഴിഞ്ഞ്': 'later',
    'ശേഷം': 'later',
    'एक': '1',
    'दो': '2',
    'तीन': '3',
    'चार': '4',
    'पांच': '5',
    'पाँच': '5',
    'छह': '6',
    'छः': '6',
    'सात': '7',
    'आठ': '8',
    'नौ': '9',
    'दस': '10',
    'ग्यारह': '11',
    'बारह': '12',
    'पंद्रह': '15',
    'बीस': '20',
    'तीस': '30',
    'ഒരു': '1',
    'ഒന്ന്': '1',
    'ഒന്നിന്': '1',
    'രണ്ട്': '2',
    'രണ്ടു': '2',
    'മൂന്ന്': '3',
    'നാല്': '4',
    'അഞ്ച്': '5',
    'ആറ്': '6',
    'ഏഴ്': '7',
    'എട്ട്': '8',
    'ഒമ്പത്': '9',
    'ഒൻപത്': '9',
    'ഒന്‍പത്': '9',
    'പത്ത്': '10',
    'പതിനൊന്ന്': '11',
    'പന്ത്രണ്ട്': '12',
    'പതിനഞ്ച്': '15',
    'ഇരുപത്': '20',
    'മുപ്പത്': '30',
    'ek': '1',
    'do': '2',
    'teen': '3',
    'chaar': '4',
    'paanch': '5',
    'panch': '5',
    'nau': '9',
    'aaru': '6',
    'ezhu': '7',
    'ettu': '8',
    'onpathu': '9',
    'ompathu': '9',
    'onnpathu': '9',
    'pathu': '10',
    'anchu': '5',
    'anju': '5',
    'naalu': '4',
    'moonnu': '3',
    'randu': '2',
    'onnu': '1',
    'bajey': 'clock',
    'chhe': '6',
    'saat': '7',
    'aath': '8',
    'das': '10',
    'सोमवार': 'monday',
    'मंगलवार': 'tuesday',
    'बुधवार': 'wednesday',
    'गुरुवार': 'thursday',
    'शुक्रवार': 'friday',
    'शनिवार': 'saturday',
    'रविवार': 'sunday',
    'തിങ്കളാഴ്ച': 'monday',
    'ചൊവ്വാഴ്ച': 'tuesday',
    'ബുധനാഴ്ച': 'wednesday',
    'വ്യാഴാഴ്ച': 'thursday',
    'വെള്ളിയാഴ്ച': 'friday',
    'ശനിയാഴ്ച': 'saturday',
    'ഞായറാഴ്ച': 'sunday',
  };
  static String digits(String text) =>
      text.replaceAllMapped(RegExp('[०-९൦-൯]'), (m) {
        final n = m[0]!.codeUnitAt(0);
        return (n - (n >= 0xd66 ? 0xd66 : 0x966)).toString();
      });

  // The Malayalam recognizer writes English sounds in Malayalam script.
  // Interpret loanwords and inflected hours only next to an explicit clock
  // marker. In particular, "ഫോർ" in a task need not mean four.
  static const _clockHours = {
    'വൺ': '1',
    'ടൂ': '2',
    'ത്രീ': '3',
    'ഫോർ': '4',
    'ഫൈവ്': '5',
    'സിക്സ്': '6',
    'സെവൻ': '7',
    'എയ്റ്റ്': '8',
    'എയിറ്റ്': '8',
    'എയട്ട്': '8',
    'നയൻ': '9',
    'നൈൻ': '9',
    'ടെൻ': '10',
    'ഇലവൻ': '11',
    'ട്വൽവ്': '12',
    'മൂന്നു': '3',
    'നാലു': '4',
    'അഞ്ച': '5',
    'അഞ്ചു': '5',
    'ആറ': '6',
    'ആറു': '6',
    'ഏഴു': '7',
    'എട്ടു': '8',
    'ഒമ്പതു': '9',
    'പത്തു': '10',
  };
  static final _malayalamClock = RegExp(
    r'(^|\s)([ഀ-ൿ]+|[a-z]+|\d{1,2}(?::\d\d)?)\s*(മണിക്ക്|മണിക്കു|മണക്ക്|മണിയ്ക്ക്|(?:എ|പി)\s*എം|[ap]m)(?=\s|$)',
  );

  static String _clockWords(String text) {
    if (!text.contains(RegExp('[ഀ-ൿ]'))) return text;
    // CTC can join a date and hour ("നാളെത്രീ പി എം"). Only the
    // candidate time is expanded, leaving the original transcript intact.
    text = text.replaceAllMapped(
      RegExp(r'(^|\s)(നാളെ|ഇന്ന്)(?=[ഀ-ൿ0-9])'),
      (m) => '${m[0]} ',
    );
    return text.replaceAllMapped(_malayalamClock, (m) {
      final word = m[2]!;
      final n = _clockHours[word] ?? word;
      final suffix = m[3]!.replaceAll(' ', '');
      final clock = switch (suffix) {
        'പിഎം' || 'pm' => 'pm',
        'എഎം' || 'am' => 'am',
        _ => 'മണിക്ക്',
      };
      return '${m[1]}$n $clock';
    });
  }

  static String normalize(String text) {
    final s = _clockWords(
      digits(text.toLowerCase().trim())
          .replaceAll(RegExp(r"\s+o['’]?clock\b"), '')
          .replaceAllMapped(
            RegExp(r'\bthis (morning|evening|afternoon|night)\b'),
            (m) => 'today ${m[1]!}',
          )
          .replaceAll(RegExp(r'[.,]'), '')
          .replaceAllMapped(RegExp(r'(\d)(?=बजे|മണിക്ക്)'), (m) => '${m[1]} ')
          .replaceAll(RegExp(r'\s+'), ' '),
    );
    final mapped = s
        .split(' ')
        .map((w) => _words[w] ?? w)
        .join(' ')
        .replaceAll(' clock', '')
        .replaceFirstMapped(
          RegExp(
            r'^(?:at |by )?([a-z]+|\d{1,2}(?::\d\d)?)(?: ?(am|pm))? (today|tomorrow)(?: (am|pm))?$',
          ),
          (m) {
            if (m[2] != null && m[4] != null && m[2] != m[4]) return m[0]!;
            return '${m[3]} ${m[1]} ${m[2] ?? m[4] ?? ''}'.trim();
          },
        );
    final duration = RegExp(
      r'^(\S+) (minutes|hours)(?: के| ke)? later$',
    ).firstMatch(mapped);
    if (duration != null) return 'in ${duration[1]} ${duration[2]}';
    final clock = mapped
        .replaceAll(' clock', '')
        .replaceAll(' at am ', ' am ')
        .replaceAll(' at pm ', ' pm ');
    return clock.replaceFirstMapped(
      RegExp(r'(^| )(am|pm) (?:at )?(\d{1,2}(?::\d\d)?|[a-z]+)(?: \2)?$'),
      (m) => '${m[1]}${m[3]} ${m[2]}',
    );
  }
}
