import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// What one app saved in the shared database, read by the other app's tests.
/// The same files are in both repositories, and `test_all.py --with`
/// checks that they are the same:
///
/// 1. `1_chapter_shelf.json`: Chapter, with a book being read and one to read.
/// 2. `2_prologue_listened.json`: Prologue then plays the second book.
/// 3. `3_chapter_read_on.json`: Chapter then logs progress further on.
/// 4. `4_prologue_did.json` and `5_chapter_did.json`: finishing, deleting,
///    starting again and the rest, each done in one app from the same start.
///
/// `UPDATE_CROSS_APP=<this folder>` saves them again after a change that is meant.
typedef Documents = Map<String, Map<String, dynamic>>;

const _dir = 'test/cross_app';

Documents readHandover(String name) =>
    _typed(jsonDecode(File('$_dir/$name.json').readAsStringSync()));

Map<String, Documents> readStages(String name) => {
  for (final e in (jsonDecode(
    File('$_dir/$name.json').readAsStringSync(),
  ) as Map).entries)
    e.key as String: _typed(e.value),
};

Documents _typed(Object? json) => {
  for (final e in (json! as Map).entries)
    e.key as String: Map<String, dynamic>.from(e.value as Map),
};

/// [written] is what the other app's tests read. Ids made by [app] are
/// numbered, so every run writes the same. [timesVary] for what is saved with
/// the real time.
void expectHandover(
  String name,
  Object written, {
  required String app,
  bool timesVary = false,
}) {
  final uuid = RegExp(
    '[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[0-9a-f]{4}-[0-9a-f]{12}',
  );
  final ids = <String, String>{};
  final text = const JsonEncoder.withIndent('  ')
      .convert(written)
      .replaceAllMapped(uuid, (m) => ids[m[0]!] ??= '$app-${ids.length + 1}');
  final update = Platform.environment['UPDATE_CROSS_APP'];
  if (update != null) File('$update/$name.json').writeAsStringSync('$text\n');
  final file = File('${update ?? _dir}/$name.json');
  expect(
    _steady(jsonDecode(text), timesVary),
    _steady(jsonDecode(file.readAsStringSync()), timesVary),
    reason: '$app now saves something else: check the other app still reads it',
  );
}

final _time = RegExp(r'^(\d{4}-\d\d-\d\dT[\d:.]+Z|\d{15}:\d{5}:.*)$');

/// The day and the time zone depend on the computer.
Object? _steady(Object? json, bool timesVary) => switch (json) {
  final Map<Object?, Object?> m => {
    for (final e in m.entries)
      if (e.key != 'localDate' && e.key != 'tzOffsetMin')
        e.key: _steady(e.value, timesVary),
  },
  final List<Object?> l => [for (final v in l) _steady(v, timesVary)],
  final String s when timesVary && _time.hasMatch(s) => 'a time',
  _ => json,
};
