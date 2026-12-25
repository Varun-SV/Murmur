import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import 'package:murmur/features/transcript/transcript_provider.dart';

/// A separate database so clearing transcript history never touches reminders.
/// Only the compressed payload counts towards the selected budget.
class HistoryStore {
  HistoryStore._();
  static const limits = [50, 250, 1000, 2000];
  static Future<Database> _open() async => openDatabase(
    join(await getDatabasesPath(), 'murmur_history.db'),
    version: 1,
    onCreate: (db, _) async {
      await db.execute(
        'CREATE TABLE clips(id INTEGER PRIMARY KEY AUTOINCREMENT, payload BLOB NOT NULL)',
      );
      await db.execute('CREATE TABLE usage(bytes INTEGER NOT NULL)');
      await db.insert('usage', {'bytes': 0});
      await db.execute(
        'CREATE TRIGGER inserted AFTER INSERT ON clips BEGIN UPDATE usage SET bytes = bytes + length(NEW.payload); END',
      );
      await db.execute(
        'CREATE TRIGGER removed AFTER DELETE ON clips BEGIN UPDATE usage SET bytes = bytes - length(OLD.payload); END',
      );
    },
  );

  static Uint8List encode(TranscriptEntry e) => Uint8List.fromList(
    gzip.encode(
      utf8.encode(
        jsonEncode([
          e.timestamp.millisecondsSinceEpoch,
          e.language,
          e.speakerId,
          e.confidence,
          e.text,
        ]),
      ),
    ),
  );
  static TranscriptEntry decode(Uint8List blob) {
    final values = jsonDecode(utf8.decode(gzip.decode(blob))) as List;
    return TranscriptEntry(
      timestamp: DateTime.fromMillisecondsSinceEpoch(values[0] as int),
      language: values[1] as String,
      speakerId: values[2] as String,
      confidence: (values[3] as num).toDouble(),
      text: values[4] as String,
    );
  }

  static Future<void> _trim(Transaction txn, int limit) async {
    final used =
        Sqflite.firstIntValue(await txn.rawQuery('SELECT bytes FROM usage')) ??
        0;
    var excess = used - limit;
    while (excess > 0) {
      final oldest = await txn.rawQuery(
        'SELECT id,length(payload) AS size FROM clips ORDER BY id LIMIT 512',
      );
      if (oldest.isEmpty) break;
      int? last;
      for (final row in oldest) {
        last = row['id'] as int;
        excess -= row['size'] as int;
        if (excess <= 0) break;
      }
      await txn.delete('clips', where: 'id<=?', whereArgs: [last]);
    }
  }

  static Future<void> save(TranscriptEntry entry, int limitMb) async {
    final blob = encode(entry);
    final db = await _open();
    await db.transaction((txn) async {
      await txn.insert('clips', {'payload': blob});
      await _trim(txn, limitMb * 1000000);
    });
  }

  static Future<void> limit(int mb) async {
    final db = await _open();
    await db.transaction((txn) => _trim(txn, mb * 1000000));
    await db.execute('VACUUM');
  }

  static Future<void> clear() async {
    final db = await _open();
    await db.delete('clips');
    await db.execute('VACUUM');
  }

  static Future<List<(int, TranscriptEntry)>> page({int? before}) async {
    final db = await _open();
    final rows = await db.query(
      'clips',
      where: before == null ? null : 'id<?',
      whereArgs: before == null ? null : [before],
      orderBy: 'id DESC',
      limit: 50,
    );
    return [
      for (final row in rows)
        (row['id'] as int, decode(row['payload'] as Uint8List)),
    ];
  }
}
