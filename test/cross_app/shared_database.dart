import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:prologue/models/app_settings.dart';
import 'package:prologue/models/audiobook.dart';
import 'package:prologue/services/chapter_progress.dart';
import 'package:prologue/services/chapter_sync_service.dart';
import 'package:prologue/services/listening_stats.dart';

import '../support/fakes.dart';
import 'handover.dart';

/// The database both apps share, with Prologue's own reading and writing.
class SharedDatabase extends FakeChapterDataSource {
  final store = FakeFirebaseFirestore();
  late DateTime Function() clock;

  DocumentReference<Map<String, dynamic>> get reader =>
      store.collection('users').doc('u1');

  Future<void> put(Documents docs) async {
    for (final e in docs.entries) {
      await reader
          .collection(e.key.split('/').first)
          .doc(e.key.split('/').last)
          .set(e.value);
    }
  }

  @override
  Future<ListeningWriteResult> writeListeningSession(
    AppSettings settings,
    ListeningSession session,
  ) async {
    if (offline) return ListeningWriteResult.failed;
    return ChapterProgressWriter(reader, clock: clock).write(session);
  }

  @override
  Future<Map<String, ChapterBookProgress>> fetchProgress(
    AppSettings settings,
  ) async {
    if (offline) throw StateError('unavailable');
    return FirestoreChapterDataSource.progressOf(reader);
  }

  @override
  Future<ChapterReadingData> fetchReadingData(AppSettings settings) =>
      FirestoreChapterDataSource.readingDataOf(reader);

  @override
  Future<void> writeGoal(
    AppSettings settings,
    String id,
    Map<String, dynamic> fields,
  ) => FirestoreChapterDataSource.writeGoalTo(reader, id, fields);

  Future<Documents> saved() async => {
    for (final name in const [
      'library',
      'userEditions',
      'readThroughs',
      'progressEvents',
      'sessions',
      'goals',
    ])
      for (final d in (await reader.collection(name).get()).docs)
        '$name/${d.id}': {...d.data()}..remove('updatedAt'),
  };
}
