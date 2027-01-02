import 'dart:convert';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../models/app_settings.dart';
import '../models/audiobook.dart';
import 'chapter_progress.dart';
import 'listening_stats.dart';

/// Every read of Chapter's data asks the server. By default Firestore answers
/// from its cache when the connection drops, and with persistence off that
/// cache is empty: a shelf of no books, not an error, which emptied the
/// library here and dropped listening time as "not on the shelf".
const _fromServer = GetOptions(source: Source.server);

class ChapterSessionInfo {
  const ChapterSessionInfo({
    required this.uid,
    this.email,
    this.displayName,
    this.photoUrl,
  });

  final String uid;
  final String? email;
  final String? displayName;
  final String? photoUrl;
}

/// When the reader started and finished a book.
typedef ChapterReadDates = ({DateTime? startedAt, DateTime? finishedAt});

abstract class ChapterDataSource {
  String? get lastSyncWarning => null;
  Future<ChapterSessionInfo?> currentSession(AppSettings settings);
  Future<ChapterSessionInfo> signInEmulatorTestAccount(AppSettings settings);
  Future<ChapterSessionInfo> signInWithGoogle(AppSettings settings);
  Future<void> signOut(AppSettings settings);
  Future<List<ChapterBookDetails>> fetchUserBooks(AppSettings settings);

  /// What the reader did to each book on their shelf (status, dates,
  /// position), without the catalogue: a light refresh. By library id.
  Future<Map<String, ChapterBookProgress>> fetchProgress(AppSettings settings);

  /// The reader's sessions, finished reads, pages and goals, for Insights
  /// and Goals.
  Future<ChapterReadingData> fetchReadingData(AppSettings settings);

  /// Creates or changes goal [id] with [fields], as Chapter does.
  Future<void> writeGoal(
    AppSettings settings,
    String id,
    Map<String, dynamic> fields,
  );

  /// Writes one listening session to the reader's Chapter data (P39).
  Future<ListeningWriteResult> writeListeningSession(
    AppSettings settings,
    ListeningSession session,
  );
}

class FirestoreChapterDataSource implements ChapterDataSource {
  static const _appNamePrefix = 'chapter_bridge_';
  static const _chapterGoogleServerClientId =
      '80245747744-7cn3mrv8lju85m01nlo3ljl9j86g97l7.apps.googleusercontent.com';

  String? _lastSyncWarning;

  @override
  String? get lastSyncWarning => _lastSyncWarning;

  String _appNameFor(AppSettings settings) {
    if (settings.chapterMode == ChapterConnectionMode.production) {
      return '${_appNamePrefix}production';
    }
    return '$_appNamePrefix${settings.chapterMode.name}_${settings.chapterEmulatorHost}';
  }

  Future<FirebaseApp> _ensureApp(AppSettings settings) async {
    if (settings.chapterMode == ChapterConnectionMode.disabled) {
      throw StateError('Chapter integration is disabled.');
    }

    final options = settings.chapterMode == ChapterConnectionMode.devEmulator
        ? _devOptions()
        : _prodOptions();

    // cloud_firestore_platform_interface initializes its singleton via
    // Firebase.app() ('[DEFAULT]') even when calling instanceFor(app: ...).
    // Ensure a '[DEFAULT]' app exists first before creating/using named apps.
    await ensureDefaultApp();

    final appName = _appNameFor(settings);
    try {
      return Firebase.app(appName);
    } catch (_) {
      final app = await Firebase.initializeApp(name: appName, options: options);

      if (settings.chapterMode == ChapterConnectionMode.devEmulator) {
        final host = settings.chapterEmulatorHost.trim().isEmpty
            ? (defaultTargetPlatform == TargetPlatform.android
                  ? '10.0.2.2'
                  : 'localhost')
            : settings.chapterEmulatorHost.trim();
        await FirebaseAuth.instanceFor(app: app).useAuthEmulator(host, 9099);
        final firestore = FirebaseFirestore.instanceFor(app: app);
        firestore.settings = const Settings(persistenceEnabled: false);
        firestore.useFirestoreEmulator(host, 8080);
      } else {
        FirebaseFirestore.instanceFor(app: app).settings = const Settings(
          persistenceEnabled: false,
        );
      }

      return app;
    }
  }

  /// The default app is always Prologue's own registration, matching the
  /// native one (`res/values/firebase.xml`): usage and crash reports use it.
  static Future<void> ensureDefaultApp() async {
    try {
      Firebase.app();
    } catch (_) {
      await Firebase.initializeApp(options: _prodOptions());
    }
  }

  static FirebaseOptions _devOptions() {
    const projectId = 'demo-chapter';
    const demoApiKey = 'AIzaSyDemoChapterEmulatorOnlyNotARealKe';
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS => const FirebaseOptions(
        apiKey: demoApiKey,
        appId: '1:000000000000:ios:0000000000000000000000',
        messagingSenderId: '000000000000',
        projectId: projectId,
        iosBundleId: 'com.chapterreads.chapter.dev',
      ),
      _ => const FirebaseOptions(
        apiKey: demoApiKey,
        appId: '1:000000000000:android:0000000000000000000000',
        messagingSenderId: '000000000000',
        projectId: projectId,
      ),
    };
  }

  static FirebaseOptions _prodOptions() {
    const projectId = 'chapter-reads-prod';
    const authDomain = 'chapter-reads-prod.firebaseapp.com';
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS => const FirebaseOptions(
        apiKey: 'AIzaSyBUO_OAg-g2W_BcZfN_bnodHot9cH3O2jo',
        appId: '1:80245747744:ios:0957e323696490f94d8c45',
        messagingSenderId: '80245747744',
        projectId: projectId,
        authDomain: authDomain,
        iosBundleId: 'com.chapterreads.chapter',
      ),
      _ => const FirebaseOptions(
        apiKey: 'AIzaSyAM9XxoxnRG9z7s3LwSKi89CMstZC8CZ3k',
        appId: '1:80245747744:android:cb9cec9fccc89c914d8c45',
        messagingSenderId: '80245747744',
        projectId: projectId,
        authDomain: authDomain,
        storageBucket: 'chapter-reads-prod.firebasestorage.app',
      ),
    };
  }

  @override
  Future<ChapterSessionInfo?> currentSession(AppSettings settings) async {
    if (settings.chapterMode == ChapterConnectionMode.disabled) return null;
    final app = await _ensureApp(settings);
    final user = FirebaseAuth.instanceFor(app: app).currentUser;
    if (user == null) return null;
    return ChapterSessionInfo(
      uid: user.uid,
      email: user.email,
      displayName: user.displayName,
      photoUrl: user.photoURL,
    );
  }

  @override
  Future<ChapterSessionInfo> signInEmulatorTestAccount(
    AppSettings settings,
  ) async {
    if (settings.chapterMode != ChapterConnectionMode.devEmulator) {
      throw StateError(
        'Test reader account is only available in Chapter Dev Emulator mode.',
      );
    }
    final app = await _ensureApp(settings);
    final auth = FirebaseAuth.instanceFor(app: app);
    final cred = GoogleAuthProvider.credential(
      idToken: jsonEncode({
        'sub': 'chapter-test-reader',
        'email': 'reader@chapter.test',
        'email_verified': true,
        'name': 'Test Reader',
      }),
    );
    final res = await auth.signInWithCredential(cred);
    final user = res.user;
    if (user == null) {
      throw StateError('Firebase emulator did not return a signed-in user.');
    }
    return ChapterSessionInfo(
      uid: user.uid,
      email: user.email,
      displayName: user.displayName,
      photoUrl: user.photoURL,
    );
  }

  @override
  Future<ChapterSessionInfo> signInWithGoogle(AppSettings settings) async {
    final app = await _ensureApp(settings);
    final auth = FirebaseAuth.instanceFor(app: app);

    UserCredential? res;
    try {
      final google = GoogleSignIn.instance;
      await google.initialize(serverClientId: _chapterGoogleServerClientId);
      final account = await google.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) {
        throw StateError('Google Sign-In did not return an ID token.');
      }

      final credential = GoogleAuthProvider.credential(idToken: idToken);
      res = await auth.signInWithCredential(credential);
    } on GoogleSignInException catch (e) {
      final msg = e.description ?? '';
      final isRealCancel =
          e.code == GoogleSignInExceptionCode.canceled &&
          !msg.contains('[16]') &&
          !msg.toLowerCase().contains('reauth');
      if (isRealCancel) {
        rethrow;
      }
      debugPrint(
        '[ChapterSync] Native GoogleSignIn fallback (${e.code}: $msg)',
      );
      final provider = GoogleAuthProvider()
        ..addScope('email')
        ..addScope('profile');
      res = await auth.signInWithProvider(provider);
    }

    final user = res.user;
    if (user == null) {
      throw StateError('Firebase did not return a signed-in user.');
    }
    return ChapterSessionInfo(
      uid: user.uid,
      email: user.email,
      displayName: user.displayName,
      photoUrl: user.photoURL,
    );
  }

  @override
  Future<void> signOut(AppSettings settings) async {
    if (settings.chapterMode == ChapterConnectionMode.disabled) return;
    final app = await _ensureApp(settings);
    await FirebaseAuth.instanceFor(app: app).signOut();
  }

  @override
  Future<List<ChapterBookDetails>> fetchUserBooks(AppSettings settings) async {
    final app = await _ensureApp(settings);
    final auth = FirebaseAuth.instanceFor(app: app);
    final user = auth.currentUser;
    if (user == null) {
      throw StateError('Sign in to Chapter first before syncing books.');
    }

    final db = FirebaseFirestore.instanceFor(app: app);
    final librarySnap = await db
        .collection('users')
        .doc(user.uid)
        .collection('library')
        .get(_fromServer);

    // Load userEditions in one read to find audiobook editions and overrides.
    final editionsSnap = await db
        .collection('users')
        .doc(user.uid)
        .collection('userEditions')
        .get(_fromServer);
    final userEditionsById = <String, Map<String, dynamic>>{};
    for (final doc in editionsSnap.docs) {
      userEditionsById[doc.id] = {'_docId': doc.id, ...doc.data()};
    }

    // Load latest audio progress events to keep resume position in sync.
    final userRef = db.collection('users').doc(user.uid);
    final latestAudioProgressByWork = await _latestAudioProgress(
      userRef,
      userEditionsById,
    );
    final readDates = await _readDates(userRef);

    _lastSyncWarning = null;

    // Load Chapter's own catalog (`chapter_works`, never `catalog_works`).
    final chapterWorksById = <String, Map<String, dynamic>>{};
    try {
      final worksSnap = await db.collection('chapter_works').get(_fromServer);
      for (final doc in worksSnap.docs) {
        chapterWorksById[doc.id] = doc.data();
      }
    } catch (e) {
      debugPrint('[ChapterSync] chapter_works collection read skipped: $e');
      _lastSyncWarning = 'Chapter catalog (chapter_works) could not be read directly (Firestore rules denied client access); using saved Chapter userEditions and embedded track covers.';
    }

    final books = <ChapterBookDetails>[];
    final seenChapterWorkIds = <String>{};

    for (final doc in librarySnap.docs) {
      final data = doc.data();
      if (data['removed'] == true) continue;

      final workId = doc.id;
      var chapterWork = chapterWorksById[workId];
      if (chapterWork == null) {
        try {
          final workDoc = await db
              .collection('chapter_works')
              .doc(workId)
              .get(_fromServer);
          if (workDoc.exists && workDoc.data() != null) {
            chapterWork = workDoc.data()!;
            chapterWorksById[workId] = chapterWork;
          }
        } catch (_) {
          // Ignore if direct read is unavailable for this doc.
        }
      }

      // If this library doc has a legacy workId, try matching it to chapter_works
      // by title/author so we still get Chapter's catalog details & audiobook cover.
      String? matchedChapterId;
      if (chapterWork == null && chapterWorksById.isNotEmpty) {
        final libTitle = (data['title'] as String?)?.trim() ?? '';
        final libAuthors = ((data['authorNames'] as List?) ?? const [])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        matchedChapterId = ChapterBookRecordBuilder.findMatchingChapterWorkId(
          title: libTitle,
          authors: libAuthors,
          chapterWorksById: chapterWorksById,
        );
        if (matchedChapterId != null) {
          chapterWork = chapterWorksById[matchedChapterId];
        }
      } else if (chapterWork != null) {
        matchedChapterId = workId;
      }

      if (matchedChapterId != null) {
        seenChapterWorkIds.add(matchedChapterId);
      }

      final built = ChapterBookRecordBuilder.buildBookDetails(
        workId: workId,
        libraryData: data,
        chapterWorkData: chapterWork,
        userEditionsById: userEditionsById,
        latestAudioProgress: _latest(latestAudioProgressByWork[workId]),
        audioPlaces: latestAudioProgressByWork[workId] ?? const {},
        readDates: readDates[workId],
        catalog: chapterWorksById,
      );
      if (built != null) {
        books.add(built);
      }
    }

    // Also include any chapter_works entries not yet on the user's library shelf
    // so local audiobooks can still match Chapter's curated catalog. They are
    // streamed only when a shelf book owns them through Chapter's links: the
    // whole book a shelf part belongs to (`partOfIds`, A Storm of Swords from
    // Steel and Snow), or a book a shelf collection holds (`contains`, Bound
    // and Unbound from Bound and Unbound).
    final owned = ChapterBookRecordBuilder.ownedThroughLinks(
      shelfWorkIds: seenChapterWorkIds,
      chapterWorksById: chapterWorksById,
    );
    for (final entry in chapterWorksById.entries) {
      if (seenChapterWorkIds.contains(entry.key)) continue;
      final built = ChapterBookRecordBuilder.buildBookDetails(
        workId: entry.key,
        libraryData: null,
        chapterWorkData: entry.value,
        userEditionsById: userEditionsById,
        latestAudioProgress: _latest(latestAudioProgressByWork[entry.key]),
        audioPlaces: latestAudioProgressByWork[entry.key] ?? const {},
        streamable: owned.contains(entry.key),
        catalog: chapterWorksById,
      );
      if (built != null) {
        books.add(built);
      }
    }

    return books;
  }

  /// The latest of [places], on any edition.
  static ({int sec, DateTime recordedAt})? _latest(PlacesByEdition? places) =>
      places?.values.reduce(
        (a, b) => b.recordedAt.isAfter(a.recordedAt) ? b : a,
      );

  /// The latest audio position per book and edition ('' when not known),
  /// from the reader's progress events. Empty when they can't be read: a
  /// sync still brings the books.
  static Future<Map<String, PlacesByEdition>> _latestAudioProgress(
    DocumentReference<Map<String, dynamic>> userRef,
    Map<String, Map<String, dynamic>> userEditionsById,
  ) async {
    final latest = <String, PlacesByEdition>{};
    try {
      final events = await userRef
          .collection('progressEvents')
          .get(_fromServer);
      for (final doc in events.docs) {
        final data = doc.data();
        final workId = data['workId'] as String?;
        final edition = userEditionsById[data['editionId']];
        final pos = data['position'];
        final recordedAt = _date(data['recordedAt']);
        if (workId == null || recordedAt == null || pos is! Map) continue;
        final isAudio =
            pos['type'] == 'audio' ||
            ChapterBookRecordBuilder.isAudiobookFormat(edition?['format']);
        final sec = (pos['seconds'] as num?)?.toInt();
        if (!isAudio || sec == null) continue;
        final places = latest[workId] ??= {};
        final id = data['editionId'] is String
            ? data['editionId'] as String
            : '';
        final existing = places[id];
        if (existing == null || recordedAt.isAfter(existing.recordedAt)) {
          places[id] = (sec: sec, recordedAt: recordedAt);
        }
      }
    } catch (e) {
      debugPrint('[ChapterSync] progressEvents read skipped: $e');
    }
    return latest;
  }

  /// When each book's latest read started and finished. Throws when the
  /// read-throughs can't be read: no dates would mean they were removed.
  static Future<Map<String, ChapterReadDates>> _readDates(
    DocumentReference<Map<String, dynamic>> userRef,
  ) async {
    final docs = await userRef.collection('readThroughs').get(_fromServer);
    return latestReadDates(docs.docs.map((d) => d.data()));
  }

  /// The dates of the last read (highest `ordinal`) of each book.
  @visibleForTesting
  static Map<String, ChapterReadDates> latestReadDates(
    Iterable<Map<String, dynamic>> readThroughs,
  ) {
    final ordinals = <String, int>{};
    final out = <String, ChapterReadDates>{};
    for (final data in readThroughs) {
      final workId = data['workId'];
      if (workId is! String) continue;
      final ordinal = (data['ordinal'] as num?)?.toInt() ?? 0;
      if (ordinal < (ordinals[workId] ?? -1)) continue;
      ordinals[workId] = ordinal;
      out[workId] = (
        startedAt: _date(data['startedAt']),
        finishedAt: data['outcome'] == 'finished'
            ? _date(data['finishedAt'])
            : null,
      );
    }
    return out;
  }

  static DateTime? _date(Object? raw) =>
      raw is String ? DateTime.tryParse(raw) : null;

  @override
  Future<Map<String, ChapterBookProgress>> fetchProgress(
    AppSettings settings,
  ) async {
    final app = await _ensureApp(settings);
    final user = FirebaseAuth.instanceFor(app: app).currentUser;
    if (user == null) {
      throw StateError('Sign in to Chapter first before refreshing.');
    }
    return progressOf(
      FirebaseFirestore.instanceFor(app: app).collection('users').doc(user.uid),
    );
  }

  /// The reader's status, place and dates for every book, from their
  /// documents in Chapter.
  @visibleForTesting
  static Future<Map<String, ChapterBookProgress>> progressOf(
    DocumentReference<Map<String, dynamic>> userRef,
  ) async {
    final (library, positions, dates) = await (
      userRef.collection('library').get(_fromServer),
      _latestAudioProgress(userRef, const {}),
      _readDates(userRef),
    ).wait;
    return {
      for (final doc in library.docs)
        if (doc.data()['removed'] != true)
          doc.id: ChapterBookProgress(
            readingStatus: doc.data()['status'] as String?,
            statusChangedAt: _date(doc.data()['statusChangedAt']),
            rating: (doc.data()['rating'] as num?)?.toDouble(),
            activeReadThroughId: doc.data()['activeReadThroughId'] as String?,
            audioProgressSec: _latest(positions[doc.id])?.sec,
            audioProgressRecordedAt: _latest(positions[doc.id])?.recordedAt,
            audioPlaces: positions[doc.id] ?? const {},
            startedAt: dates[doc.id]?.startedAt,
            finishedAt: dates[doc.id]?.finishedAt,
          ),
    };
  }

  Future<DocumentReference<Map<String, dynamic>>> _userDoc(
    AppSettings settings,
  ) async {
    final app = await _ensureApp(settings);
    final user = FirebaseAuth.instanceFor(app: app).currentUser;
    if (user == null) throw StateError('Sign in to Chapter first.');
    return FirebaseFirestore.instanceFor(app: app)
        .collection('users')
        .doc(user.uid);
  }

  @override
  Future<ChapterReadingData> fetchReadingData(AppSettings settings) async =>
      readingDataOf(await _userDoc(settings));

  /// Everything insights and goals are worked out from, in the reader's
  /// documents in Chapter.
  @visibleForTesting
  static Future<ChapterReadingData> readingDataOf(
    DocumentReference<Map<String, dynamic>> userDoc,
  ) async {
    Future<Map<String, Map<String, dynamic>>> all(String name) async => {
      for (final d in (await userDoc.collection(name).get(_fromServer)).docs)
        d.id: d.data(),
    };
    final docs = await Future.wait([
      for (final name in const [
        'sessions',
        'sessionTombstones',
        'readThroughs',
        'progressEvents',
        'userEditions',
        'library',
        'goals',
      ])
        all(name),
    ]);
    return ChapterReadingData.fromDocs(
      uid: userDoc.id,
      sessions: docs[0],
      deletedSessionIds: docs[1].keys,
      readThroughs: docs[2],
      events: docs[3],
      editions: docs[4],
      library: docs[5],
      goals: docs[6],
    );
  }

  @override
  Future<void> writeGoal(
    AppSettings settings,
    String id,
    Map<String, dynamic> fields,
  ) async => writeGoalTo(await _userDoc(settings), id, fields);

  /// Saves [fields] of goal [id] in the reader's documents.
  @visibleForTesting
  static Future<void> writeGoalTo(
    DocumentReference<Map<String, dynamic>> userDoc,
    String id,
    Map<String, dynamic> fields,
  ) async {
    final ref = userDoc.collection('goals').doc(id);
    const timeout = Duration(seconds: 20);
    final clocks = (await ref.get(_fromServer).timeout(timeout))
        .data()?['fieldClock'];
    await ref
        .set({
          ...ChapterProgressDocs.lww(
            fields,
            ChapterHlc.next(
              DateTime.now(),
              clocks is Map ? clocks.values : const [],
            ),
          ),
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true))
        .timeout(timeout);
  }

  @override
  Future<ListeningWriteResult> writeListeningSession(
    AppSettings settings,
    ListeningSession session,
  ) async {
    if (settings.chapterMode == ChapterConnectionMode.disabled) {
      return ListeningWriteResult.signedOut;
    }
    final app = await _ensureApp(settings);
    final user = FirebaseAuth.instanceFor(app: app).currentUser;
    if (user == null) return ListeningWriteResult.signedOut;
    final db = FirebaseFirestore.instanceFor(app: app);
    return ChapterProgressWriter(db.collection('users').doc(user.uid))
        .write(session);
  }
}

/// Writes a [ListeningSession] into `users/{uid}` the way Chapter's own
/// `recordProgress` / `completeSession` would (P39): one session, one
/// progress event, and, for a book not being read, the book set to Reading
/// with a new read-through. Everything goes in one batch.
class ChapterProgressWriter {
  ChapterProgressWriter(this.userDoc, {DateTime Function()? clock})
    : _now = clock ?? DateTime.now;

  final DocumentReference<Map<String, dynamic>> userDoc;
  final DateTime Function() _now;

  static const _timeout = Duration(seconds: 20);

  Future<ListeningWriteResult> write(ListeningSession s) async {
    if (s.dates case final dates?) {
      try {
        return await _writeDates(
          s.workId,
          dates,
          finished: s.isCompleted,
        ).timeout(_timeout);
      } catch (e) {
        debugPrint('[ChapterSync] Read dates not written yet: $e');
        return ListeningWriteResult.failed;
      }
    }
    if (s.deleteRead) {
      try {
        return await _deleteRead(s.workId).timeout(_timeout);
      } catch (e) {
        debugPrint('[ChapterSync] Read not deleted yet: $e');
        return ListeningWriteResult.failed;
      }
    }
    if (s.markNotStarted) {
      try {
        return await _markNotStarted(s).timeout(_timeout);
      } catch (e) {
        debugPrint('[ChapterSync] Want to Read not written yet: $e');
        return ListeningWriteResult.failed;
      }
    }
    try {
      return await _write(s).timeout(_timeout);
    } catch (e) {
      // A lost answer to a write that went through: the session is there.
      try {
        final existing = await _sentAs(s).get(_fromServer).timeout(_timeout);
        if (existing.exists) return ListeningWriteResult.written;
      } catch (_) {}
      debugPrint('[ChapterSync] Listening session not written yet: $e');
      return ListeningWriteResult.failed;
    }
  }

  /// Sets the dates of the book's latest read, as Chapter's book page does.
  Future<ListeningWriteResult> _writeDates(
    String workId,
    ReadDates dates, {
    required bool finished,
  }) async {
    final throughs = await userDoc
        .collection('readThroughs')
        .where('workId', isEqualTo: workId)
        .get(_fromServer);
    int ordinal(Map<String, dynamic> d) => (d['ordinal'] as num?)?.toInt() ?? 0;
    final docs = [...throughs.docs]
      ..sort((a, b) => ordinal(b.data()).compareTo(ordinal(a.data())));
    // Chapter has no read of it to date.
    if (docs.isEmpty) return ListeningWriteResult.written;
    final data = docs.first.data();
    // A read finished in Chapter isn't the one under way here.
    final isFinished = data['outcome'] == 'finished';
    if (isFinished && !finished) return ListeningWriteResult.written;
    final clocks = data['fieldClock'];
    await docs.first.reference.set({
      ...ChapterProgressDocs.readDates(
        dates,
        finished: isFinished,
        clock: ChapterHlc.next(
          _now(),
          clocks is Map ? clocks.values : const [],
        ),
      ),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    return ListeningWriteResult.written;
  }

  /// Deletes the book's latest read, as Chapter's book page does.
  Future<ListeningWriteResult> _deleteRead(String workId) async {
    final libraryRef = userDoc.collection('library').doc(workId);
    final library = (await libraryRef.get(_fromServer)).data();
    if (library == null || library['removed'] == true) {
      return ListeningWriteResult.notOnShelf;
    }
    final reads = userDoc.collection('readThroughs');
    final docs = await reads
        .where('workId', isEqualTo: workId)
        .get(_fromServer);
    final deletion = ChapterProgressDocs.deleteLatestRead(
      {for (final d in docs.docs) d.id: d.data()},
      library,
      now: _now(),
    );
    if (deletion == null) return ListeningWriteResult.written;
    final batch = userDoc.firestore.batch();
    void set(
      DocumentReference<Map<String, dynamic>> ref,
      Map<String, dynamic> change,
    ) => batch.set(ref, {
      ...change,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    set(reads.doc(deletion.readId), deletion.read);
    if (deletion.library case final change?) set(libraryRef, change);
    await batch.commit();
    return ListeningWriteResult.written;
  }

  /// Puts a book marked not started here back to Want to Read, unless its
  /// status was changed in Chapter since.
  Future<ListeningWriteResult> _markNotStarted(ListeningSession s) async {
    final ref = userDoc.collection('library').doc(s.workId);
    final data = (await ref.get(_fromServer)).data();
    if (data == null || data['removed'] == true) {
      return ListeningWriteResult.notOnShelf;
    }
    final changedAt = DateTime.tryParse('${data['statusChangedAt']}');
    if (data['status'] == 'wantToRead' ||
        (changedAt != null && changedAt.isAfter(s.startedAt))) {
      return ListeningWriteResult.written;
    }
    final clocks = data['fieldClock'];
    await ref.set({
      ...ChapterProgressDocs.markWantToRead(
        now: s.startedAt,
        clock: ChapterHlc.next(
          _now(),
          clocks is Map ? clocks.values : const [],
        ),
      ),
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    return ListeningWriteResult.written;
  }

  /// The document that says [s] was written.
  DocumentReference<Map<String, dynamic>> _sentAs(ListeningSession s) =>
      s.stillListening
      ? userDoc.collection('progressEvents').doc(s.eventId)
      : userDoc.collection('sessions').doc(s.id);

  Future<ListeningWriteResult> _write(ListeningSession s) async {
    if ((await _sentAs(s).get(_fromServer)).exists) {
      return ListeningWriteResult.written;
    }

    final libraryRef = userDoc.collection('library').doc(s.workId);
    final librarySnap = await libraryRef.get(_fromServer);
    final library = librarySnap.data();
    if (!librarySnap.exists || library == null || library['removed'] == true) {
      return ListeningWriteResult.notOnShelf;
    }

    final now = _now();
    final batch = userDoc.firestore.batch();
    final serverTime = FieldValue.serverTimestamp();
    final libraryClock = library['fieldClock'] is Map
        ? (library['fieldClock'] as Map).values
        : const <Object?>[];

    // Logging progress implies reading (Chapter's recordProgress): reuse the
    // open read-through, else start a new one after the last.
    final status = library['status'] as String?;
    final activeId = library['activeReadThroughId'] as String?;
    String? readThroughId;
    Map<String, dynamic>? openThrough;
    var openActive = false;
    if (activeId != null) {
      final rt = await userDoc
          .collection('readThroughs')
          .doc(activeId)
          .get(_fromServer);
      final data = rt.data();
      if (rt.exists && data != null && data['outcome'] == 'inProgress') {
        readThroughId = activeId;
        openThrough = data;
        openActive = true;
      } else if (status == 'reading' && !rt.exists) {
        // Reading without its read-through saved yet: keep using its id.
        readThroughId = activeId;
        openActive = true;
      }
    }
    if (!openActive) {
      final throughs = await userDoc
          .collection('readThroughs')
          .where('workId', isEqualTo: s.workId)
          .get(_fromServer);
      var ordinal = 0;
      for (final d in throughs.docs) {
        final o = (d.data()['ordinal'] as num?)?.toInt() ?? 0;
        if (o > ordinal) ordinal = o;
      }
      readThroughId = newUuidV7(now: now);
      batch.set(userDoc.collection('readThroughs').doc(readThroughId), {
        ...ChapterProgressDocs.newReadThrough(
          workId: s.workId,
          ordinal: ordinal + 1,
          now: now,
          clock: ChapterHlc.next(now, const []),
        ),
        'updatedAt': serverTime,
      });
    }
    if (s.isCompleted) {
      // Listened to the end with every chapter finished: the book is read,
      // as when the reader marks it read in Chapter. Its read-through is
      // closed as finished.
      final throughClock = openThrough?['fieldClock'] is Map
          ? (openThrough!['fieldClock'] as Map).values
          : const <Object?>[];
      batch.set(userDoc.collection('readThroughs').doc(readThroughId), {
        ...ChapterProgressDocs.finishReadThrough(
          finishedAt: s.endedAt,
          clock: ChapterHlc.next(now, throughClock),
        ),
        'updatedAt': serverTime,
      }, SetOptions(merge: true));
      batch.set(libraryRef, {
        ...ChapterProgressDocs.markRead(
          now: now,
          clock: ChapterHlc.next(now, libraryClock),
          newReadThroughId: openActive ? null : readThroughId,
        ),
        'updatedAt': serverTime,
      }, SetOptions(merge: true));
    } else if (status != 'reading' || !openActive) {
      batch.set(libraryRef, {
        ...ChapterProgressDocs.markReading(
          now: now,
          clock: ChapterHlc.next(now, libraryClock),
          newReadThroughId: openActive ? null : readThroughId,
        ),
        'updatedAt': serverTime,
      }, SetOptions(merge: true));
    }

    // The audiobook edition: the one known from sync, else the reader's own
    // audiobook edition of this book, else a new one (`audio_<workId>`), so
    // print and ebook editions are never touched.
    var editionId = s.editionId;
    var editionSaved = false;
    if (editionId == null) {
      final eds = await userDoc
          .collection('userEditions')
          .where('workId', isEqualTo: s.workId)
          .get(_fromServer);
      for (final d in eds.docs) {
        final data = d.data();
        if (ChapterBookRecordBuilder.isAudiobookFormat(data['format']) &&
            data['owned'] != false) {
          editionId = d.id;
          editionSaved = true;
          break;
        }
      }
      editionId ??= 'audio_${s.workId}';
    }
    if (!editionSaved) {
      final edRef = userDoc.collection('userEditions').doc(editionId);
      if (!(await edRef.get(_fromServer)).exists) {
        batch.set(edRef, {
          ...ChapterProgressDocs.audioUserEdition(
            workId: s.workId,
            format: s.editionFormat ?? 'audiobook',
            audioDurationSec: s.totalDurationSec,
            publisher: s.editionPublisher,
            clock: ChapterHlc.next(now, const []),
          ),
          'updatedAt': serverTime,
        });
      }
    }

    if (!s.stillListening) {
      batch.set(_sentAs(s), {
        ...ChapterProgressDocs.session(
          s,
          readThroughId: readThroughId!,
          editionId: editionId,
        ),
        'updatedAt': serverTime,
      });
    }
    final event = ChapterProgressDocs.progressEvent(
      s,
      readThroughId: readThroughId!,
      editionId: editionId,
    );
    if (event != null) {
      batch.set(userDoc.collection('progressEvents').doc(s.eventId), {
        ...event,
        'updatedAt': serverTime,
      });
    }
    await batch.commit();
    return ListeningWriteResult.written;
  }
}

/// Builds [ChapterBookDetails] strictly from Chapter's own catalog (`chapter_works`)
/// and user library/editions, prioritizing audiobook edition cover art.
class ChapterBookRecordBuilder {
  static bool isAudiobookFormat(Object? format) {
    final fmt = format?.toString().trim().toLowerCase();
    return fmt == 'audiobook' || fmt == 'audible';
  }

  static String? _nonEmptyString(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static int? _parseYear(Object? raw) {
    if (raw is num) return raw.toInt();
    if (raw is String) {
      final match = RegExp(r'\b(\d{4})\b').firstMatch(raw);
      if (match != null) return int.tryParse(match.group(1)!);
    }
    return null;
  }

  static List<String> _extractAuthors(
    Map<String, dynamic>? chapterWorkData,
    Map<String, dynamic>? libraryData,
  ) {
    final fromWorkAuthors = <String>[];
    final rawAuthors = chapterWorkData?['authors'];
    if (rawAuthors is List) {
      for (final item in rawAuthors) {
        if (item is Map) {
          final name = _nonEmptyString(item['name']);
          if (name != null) fromWorkAuthors.add(name);
        } else if (item is String) {
          final name = _nonEmptyString(item);
          if (name != null) fromWorkAuthors.add(name);
        }
      }
    }
    if (fromWorkAuthors.isNotEmpty) return fromWorkAuthors;

    final rawAuthorNames =
        chapterWorkData?['authorNames'] ?? libraryData?['authorNames'];
    if (rawAuthorNames is List) {
      return rawAuthorNames
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }

  static (String?, double?) _extractSeries(
    Map<String, dynamic>? chapterWorkData,
    Map<String, dynamic>? libraryData,
  ) {
    final rawSeries = chapterWorkData?['series'];
    if (rawSeries is List && rawSeries.isNotEmpty) {
      Map<dynamic, dynamic>? chosen;
      for (final entry in rawSeries) {
        if (entry is Map) {
          chosen ??= entry;
          if (entry['isPrimary'] == true) {
            chosen = entry;
            break;
          }
        }
      }
      if (chosen != null) {
        final name =
            _nonEmptyString(chosen['name']) ??
            _nonEmptyString(chosen['seriesName']);
        final pos = (chosen['position'] as num?)?.toDouble();
        if (name != null) return (name, pos);
      }
    }
    final libName = _nonEmptyString(libraryData?['seriesName']);
    final libPos = (libraryData?['seriesPosition'] as num?)?.toDouble();
    return (libName, libPos);
  }

  static String? findMatchingChapterWorkId({
    required String title,
    required List<String> authors,
    required Map<String, Map<String, dynamic>> chapterWorksById,
  }) {
    final targetTitle = ChapterBookMatcher.normalize(title);
    if (targetTitle.isEmpty) return null;
    final targetAuthor = ChapterBookMatcher.normalize(authors.join(' '));

    bool sameAuthor(Map<String, dynamic> work) {
      if (targetAuthor.isEmpty) return true;
      final workAuthors = _extractAuthors(work, null);
      if (workAuthors.isEmpty) return true;
      final normWorkAuthors = ChapterBookMatcher.normalize(
        workAuthors.join(' '),
      );
      return normWorkAuthors.contains(targetAuthor) ||
          targetAuthor.contains(normWorkAuthors);
    }

    for (final entry in chapterWorksById.entries) {
      final workTitle = ChapterBookMatcher.normalize(
        _nonEmptyString(entry.value['title']) ?? '',
      );
      if (workTitle.isEmpty || workTitle != targetTitle) continue;
      if (sameAuthor(entry.value)) return entry.key;
    }

    // Titles that differ only in "Part 1", "Book 2" or "Volume 3" wording,
    // such as "A Dance with Dragons, Part 1: Dreams and Dust" for Chapter's
    // "A Dance with Dragons: Dreams and Dust". Only a single such book counts,
    // so parts told apart by their number alone are never mixed up.
    final targetLoose = _looseTitle(title);
    if (targetLoose.isEmpty) return null;
    String? found;
    for (final entry in chapterWorksById.entries) {
      final workLoose = _looseTitle(
        _nonEmptyString(entry.value['title']) ?? '',
      );
      if (workLoose != targetLoose || !sameAuthor(entry.value)) continue;
      if (found != null) return null;
      found = entry.key;
    }
    return found;
  }

  /// [title]'s words without part, book or volume numbers, in order.
  static String _looseTitle(String title) =>
      ChapterBookMatcher.normalize(title)
          .replaceAll(RegExp(r'\b(part|book|volume|vol)\s+\d+\b'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();

  /// The catalogue books a reader has through the books on their shelf
  /// ([shelfWorkIds]): the whole book of each shelf part (`partOfIds`) and
  /// each book a shelf collection holds (`contains`).
  static Set<String> ownedThroughLinks({
    required Set<String> shelfWorkIds,
    required Map<String, Map<String, dynamic>> chapterWorksById,
  }) {
    final out = <String>{};
    for (final id in shelfWorkIds) {
      final work = chapterWorksById[id];
      if (work == null) continue;
      for (final key in const ['partOfIds', 'contains']) {
        final ids = work[key];
        if (ids is! List) continue;
        for (final linked in ids) {
          if (linked is String && linked.isNotEmpty) out.add(linked);
        }
      }
    }
    return out..removeAll(shelfWorkIds);
  }

  static ChapterBookDetails? buildBookDetails({
    required String workId,
    required Map<String, dynamic>? libraryData,
    required Map<String, dynamic>? chapterWorkData,
    required Map<String, Map<String, dynamic>> userEditionsById,
    ({int sec, DateTime recordedAt})? latestAudioProgress,
    PlacesByEdition audioPlaces = const {},
    ChapterReadDates? readDates,
    bool streamable = true,
    Map<String, Map<String, dynamic>> catalog = const {},
  }) {
    final activeEditionId = _nonEmptyString(libraryData?['activeEditionId']);

    // Gather userEditions belonging to this workId.
    final matchingUserEditions = <Map<String, dynamic>>[];
    if (activeEditionId != null &&
        userEditionsById.containsKey(activeEditionId)) {
      matchingUserEditions.add(userEditionsById[activeEditionId]!);
    }
    for (final entry in userEditionsById.entries) {
      if (entry.key == activeEditionId) continue;
      if (entry.value['workId'] == workId) {
        matchingUserEditions.add(entry.value);
      }
    }

    Map<String, dynamic>? audioUserEdition;
    for (final ed in matchingUserEditions) {
      if (isAudiobookFormat(ed['format'])) {
        audioUserEdition = ed;
        break;
      }
    }
    final activeUserEdition = activeEditionId != null
        ? userEditionsById[activeEditionId]
        : null;

    // Gather audiobook edition from chapter_works.editions[] if present.
    Map<String, dynamic>? audioCatalogEdition;
    final rawEditions = chapterWorkData?['editions'];
    if (rawEditions is List) {
      for (final rawEd in rawEditions) {
        if (rawEd is Map && isAudiobookFormat(rawEd['format'])) {
          final edMap = Map<String, dynamic>.from(rawEd);
          if (activeEditionId != null && edMap['id'] == activeEditionId) {
            audioCatalogEdition = edMap;
            break;
          }
          audioCatalogEdition ??= edMap;
        }
      }
    }
    // The audio to stream: the chosen audio edition's Drive files, else the
    // first audio edition that has some. Only a book on the reader's shelf
    // ([streamable]) is listed for streaming.
    var driveFileIds = streamable
        ? _driveFileIdsOf(audioCatalogEdition)
        : const <String>[];
    if (streamable && driveFileIds.isEmpty && rawEditions is List) {
      for (final rawEd in rawEditions) {
        if (rawEd is Map && isAudiobookFormat(rawEd['format'])) {
          driveFileIds = _driveFileIdsOf(rawEd);
          if (driveFileIds.isNotEmpty) break;
        }
      }
    }

    final recordings = streamable
        ? ChapterBookDetails.placed(
            _recordingsOf(
              chapterWorkData,
              workId: workId,
              activeEditionId: activeEditionId,
              userEditionsById: userEditionsById,
              audioUserEdition: audioUserEdition,
            ),
            audioPlaces,
          )
        : const <BookRecording>[];

    // With several recordings the title is the book's, not one recording's.
    final title =
        (recordings.isEmpty
            ? _nonEmptyString(audioCatalogEdition?['title'])
            : null) ??
        _nonEmptyString(chapterWorkData?['title']) ??
        _nonEmptyString(libraryData?['title']);
    if (title == null) return null;

    final subtitle =
        _nonEmptyString(audioCatalogEdition?['subtitle']) ??
        _nonEmptyString(chapterWorkData?['subtitle']) ??
        _nonEmptyString(libraryData?['subtitle']);

    final authors = _extractAuthors(chapterWorkData, libraryData);
    final (seriesName, seriesPosition) = _extractSeries(
      chapterWorkData,
      libraryData,
    );

    final narrators = _narratorsOf(audioCatalogEdition);
    final narrator = narrators.isEmpty ? null : narrators.join(', ');

    final genres = <String>[];
    final workGenres = chapterWorkData?['genres'];
    if (workGenres is List) {
      genres.addAll(
        workGenres.map((e) => e.toString().trim()).where((e) => e.isNotEmpty),
      );
    }
    if (genres.isEmpty && libraryData?['genres'] is List) {
      genres.addAll(
        (libraryData!['genres'] as List)
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty),
      );
    }

    final description =
        _nonEmptyString(audioCatalogEdition?['description']) ??
        _nonEmptyString(chapterWorkData?['description']);

    // Cover image priority:
    // 1. User's audiobook edition cover
    // 2. Chapter catalog's audiobook edition cover
    // 3. Active userEdition cover (fallback)
    // 4. Chapter catalog work cover (fallback)
    // 5. Library entry cover (fallback)
    final audioCoverUrl =
        _nonEmptyString(audioUserEdition?['coverUrl']) ??
        _nonEmptyString(audioCatalogEdition?['coverUrl']);
    final fallbackCoverUrl =
        _nonEmptyString(activeUserEdition?['coverUrl']) ??
        _nonEmptyString(chapterWorkData?['coverUrl']) ??
        _nonEmptyString(libraryData?['coverUrl']);
    final coverUrl = audioCoverUrl ?? fallbackCoverUrl;

    final publisher =
        _nonEmptyString(audioUserEdition?['publisher']) ??
        _nonEmptyString(audioCatalogEdition?['publisher']) ??
        _nonEmptyString(activeUserEdition?['publisher']);

    final audioDurationSec =
        _audioLengthOf(
          audioUserEdition,
          _catalogEditionOf(audioUserEdition, rawEditions),
        ) ??
        (audioCatalogEdition?['audioDurationSec'] as num?)?.toInt() ??
        (activeUserEdition?['audioDurationOverride'] as num?)?.toInt() ??
        (activeUserEdition?['audioDurationSec'] as num?)?.toInt();

    final firstPublishedYear =
        _parseYear(chapterWorkData?['firstPublishedDate']) ??
        _parseYear(libraryData?['firstPublishedYear']);

    final linked = linkedTitles(
      _nonEmptyString(chapterWorkData?['id']) ?? workId,
      chapterWorkData,
      catalog,
    );
    return ChapterBookDetails(
      workId: workId,
      title: title,
      subtitle: subtitle,
      authors: authors,
      narrator: narrator,
      description: description,
      coverUrl: coverUrl,
      seriesName: seriesName,
      seriesPosition: seriesPosition,
      genres: genres.toSet().toList(),
      firstPublishedYear: firstPublishedYear,
      rating: (libraryData?['rating'] as num?)?.toDouble(),
      readingStatus: _nonEmptyString(libraryData?['status']),
      publisher: publisher,
      audioDurationSec: audioDurationSec,
      pageCount:
          (chapterWorkData?['pageCount'] as num?)?.toInt() ??
          (libraryData?['pageCount'] as num?)?.toInt(),
      hasAudiobookCover: audioCoverUrl != null,
      audiobookEditionId: _nonEmptyString(audioUserEdition?['_docId']),
      partOfId: _nonEmptyString(
        (chapterWorkData?['partOf'] as Map?)?['bookId'],
      ),
      partNumber: ((chapterWorkData?['partOf'] as Map?)?['number'] as num?)
          ?.toInt(),
      partOfTitle: _nonEmptyString(
        (chapterWorkData?['partOf'] as Map?)?['title'],
      ),
      activeReadThroughId: _nonEmptyString(libraryData?['activeReadThroughId']),
      audioProgressSec: latestAudioProgress?.sec,
      audioProgressRecordedAt: latestAudioProgress?.recordedAt,
      statusChangedAt: DateTime.tryParse('${libraryData?['statusChangedAt']}'),
      startedAt: readDates?.startedAt,
      finishedAt: readDates?.finishedAt,
      driveFileIds: driveFileIds,
      partTitles: linked.parts,
      containedTitles: linked.contained,
      collectedInTitles: linked.collectedIn,
      recordings: recordings,
    );
  }

  static List<String> _narratorsOf(Map? edition) => [
    if (edition?['contributors'] case final List all)
      for (final c in all)
        if (c is Map && c['role'] == 'narrator') ?_nonEmptyString(c['name']),
  ];

  /// The catalogue's copy of the reader's edition [mine]; null when it isn't
  /// there.
  static Map<dynamic, dynamic>? _catalogEditionOf(
    Map<String, dynamic>? mine,
    Object? editions,
  ) {
    if (mine == null || editions is! List) return null;
    final id = _nonEmptyString(mine['_docId']);
    final isbn = _nonEmptyString(mine['isbn13']);
    final maps = editions.whereType<Map<dynamic, dynamic>>();
    return maps.where((e) => id != null && e['id'] == id).firstOrNull ??
        maps
            .where(
              (e) =>
                  isbn != null &&
                  e['isbn13'] == isbn &&
                  isAudiobookFormat(e['format']),
            )
            .firstOrNull;
  }

  /// How long an audiobook edition is: what the reader set, else what the
  /// catalogue says now, else their copy from when they added it, which an
  /// admin's correction doesn't reach until Chapter next opens the book.
  static int? _audioLengthOf(
    Map<String, dynamic>? mine,
    Map<dynamic, dynamic>? catalog,
  ) => [
    mine?['audioDurationOverride'],
    catalog?['audioDurationSec'],
    mine?['audioDurationSec'],
  ].whereType<num>().where((n) => n > 0).firstOrNull?.toInt();

  /// The audiobook editions of [work], the main one first; none when it has
  /// fewer than two. The main one is the reader's active edition, else the
  /// first with audio, else the first.
  static List<BookRecording> _recordingsOf(
    Map<String, dynamic>? work, {
    required String workId,
    required String? activeEditionId,
    required Map<String, Map<String, dynamic>> userEditionsById,
    required Map<String, dynamic>? audioUserEdition,
  }) {
    final editions = <String, Map>{};
    if (work?['editions'] case final List all) {
      for (final e in all) {
        if (e is! Map || !isAudiobookFormat(e['format'])) continue;
        final id = _nonEmptyString(e['id']);
        if (id != null) editions.putIfAbsent(id, () => e);
      }
    }
    if (editions.length < 2) return const [];
    bool hasAudio(String? id) => _driveFileIdsOf(editions[id]).isNotEmpty;
    final main = hasAudio(activeEditionId)
        ? activeEditionId!
        : editions.keys.where(hasAudio).firstOrNull ??
              (editions.containsKey(activeEditionId)
                  ? activeEditionId!
                  : editions.keys.first);
    final bookTitle = _nonEmptyString(work?['title']);
    BookRecording recording(String id) {
      final e = editions[id]!;
      final saved = userEditionsById[id];
      final mine = saved?['workId'] == workId ? saved : null;
      // Listening from before the recordings were told apart may be on an
      // edition of the reader's that isn't in the catalogue.
      final own = _nonEmptyString(audioUserEdition?['_docId']);
      final title = _nonEmptyString(e['title']);
      return BookRecording(
        id: id,
        title: title == bookTitle ? null : title,
        subtitle:
            _nonEmptyString(e['subtitle']) ??
            _nonEmptyString(work?['subtitle']),
        narrators: _narratorsOf(e),
        publisher:
            _nonEmptyString(mine?['publisher']) ??
            _nonEmptyString(e['publisher']),
        coverUrl:
            _nonEmptyString(mine?['coverUrl']) ??
            _nonEmptyString(e['coverUrl']),
        durationSec: _audioLengthOf(mine, e),
        driveFileIds: _driveFileIdsOf(e),
        editionId:
            mine == null &&
                id == main &&
                own != null &&
                !editions.containsKey(own)
            ? own
            : id,
        isMain: id == main,
      );
    }

    return [
      recording(main),
      for (final id in editions.keys)
        if (id != main) recording(id),
    ];
  }

  /// The titles of the books Chapter links to [work] (id [id]) in [catalog]:
  /// its parts when it is published in parts, the books it collects, and the
  /// books collecting it.
  static ({
    List<String> parts,
    List<String> contained,
    List<String> collectedIn,
  })
  linkedTitles(
    String id,
    Map<String, dynamic>? work,
    Map<String, Map<String, dynamic>> catalog,
  ) {
    String? titleOf(Map<String, dynamic>? w) => _nonEmptyString(w?['title']);
    final parts = <(num, String)>[];
    final collectedIn = <String>[];
    for (final other in catalog.values) {
      final partOf = other['partOf'];
      if (partOf is Map && partOf['bookId'] == id) {
        final title = titleOf(other);
        if (title != null) parts.add(((partOf['number'] as num?) ?? 0, title));
      }
      final holds = other['contains'];
      if (holds is List && holds.contains(id)) {
        final title = titleOf(other);
        if (title != null) collectedIn.add(title);
      }
    }
    parts.sort((a, b) => a.$1.compareTo(b.$1));
    final contained = <String>[];
    final holds = work?['contains'];
    if (holds is List) {
      for (final heldId in holds) {
        final title = titleOf(catalog[heldId]);
        if (title != null) contained.add(title);
      }
    }
    return (
      parts: [for (final p in parts) p.$2],
      contained: contained,
      collectedIn: collectedIn,
    );
  }

  /// An edition's `driveFileIds`, in order, without blanks or repeats.
  static List<String> _driveFileIdsOf(Map? edition) {
    final raw = edition?['driveFileIds'];
    if (raw is! List) return const [];
    final out = <String>[];
    for (final v in raw) {
      final id = v is String ? v.trim() : '';
      if (id.isNotEmpty && !out.contains(id)) out.add(id);
    }
    return out;
  }
}

/// Matches local audiobook tracks with books fetched from Chapter's Firestore.
class ChapterBookMatcher {
  static final _stopWords = <String>{
    'the',
    'a',
    'an',
    'of',
    'and',
    'unabridged',
    'abridged',
    'audiobook',
    'book',
  };

  static String normalize(String input) {
    var out = input.toLowerCase();
    // Clean filename-encoded parentheses like ___40_TOG_Book_2__41_
    out = out.replaceAll(RegExp(r'_{1,3}40_.*?_{1,3}41_?'), ' ');
    out = out.replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), ' ');
    out = out.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
    out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
    return out;
  }

  static Set<String> _tokens(String input) {
    return normalize(input)
        .split(' ')
        .where((w) => w.isNotEmpty && !_stopWords.contains(w))
        .toSet();
  }

  /// Computes a [0.0 .. 1.0] similarity score between a local [Audiobook] and
  /// a [ChapterBookDetails] record.
  static double scoreMatch(Audiobook book, ChapterBookDetails candidate) {
    final candTitleNorm = normalize(candidate.title);
    if (candTitleNorm.isEmpty) return 0;

    final trackTitles = <String>{
      normalize(book.title),
      if (book.album != null) normalize(book.album!),
      normalize(book.fileName.replaceAll(RegExp(r'\.[^.]+$'), '')),
    }..removeWhere((s) => s.isEmpty);

    var bestTitleScore = 0.0;
    final candTokens = _tokens(candidate.title);

    for (final trackTitle in trackTitles) {
      if (trackTitle == candTitleNorm) {
        bestTitleScore = 1.0;
        break;
      }
      if (trackTitle.contains(candTitleNorm) ||
          candTitleNorm.contains(trackTitle)) {
        final minLen = math.min(trackTitle.length, candTitleNorm.length);
        final maxLen = math.max(trackTitle.length, candTitleNorm.length);
        if (maxLen > 0) {
          bestTitleScore = math.max(
            bestTitleScore,
            0.78 + 0.17 * (minLen / maxLen),
          );
        }
      }
      final trackTokens = _tokens(trackTitle);
      if (trackTokens.isNotEmpty && candTokens.isNotEmpty) {
        final intersection = trackTokens.intersection(candTokens).length;
        final union = trackTokens.union(candTokens).length;
        final jaccard = union == 0 ? 0.0 : intersection / union;
        bestTitleScore = math.max(bestTitleScore, jaccard);
      }
    }

    if (bestTitleScore < 0.45) return bestTitleScore * 0.6;

    // Author boost when both sides have author information.
    var authorBoost = 0.0;
    final localAuthor = book.author;
    if (localAuthor != null &&
        localAuthor.trim().isNotEmpty &&
        candidate.authors.isNotEmpty) {
      final localAuthorTokens = _tokens(localAuthor);
      final candAuthorTokens = _tokens(candidate.authors.join(' '));
      if (localAuthorTokens.isNotEmpty && candAuthorTokens.isNotEmpty) {
        final overlap = localAuthorTokens.intersection(candAuthorTokens).length;
        if (overlap > 0) {
          authorBoost = 0.2;
        } else {
          // Different known authors -> penalize slightly to avoid false positives.
          authorBoost = -0.15;
        }
      }
    }

    return (bestTitleScore * 0.85 + authorBoost).clamp(0.0, 1.0);
  }

  static ChapterBookDetails? findBestMatch(
    Audiobook book,
    List<ChapterBookDetails> candidates, {
    double threshold = 0.62,
  }) {
    ChapterBookDetails? best;
    var bestScore = 0.0;
    for (final candidate in candidates) {
      final score = scoreMatch(book, candidate);
      if (score > bestScore) {
        bestScore = score;
        best = candidate;
      }
    }
    return bestScore >= threshold ? best : null;
  }

  static List<Audiobook> applyMatches(
    List<Audiobook> books,
    List<ChapterBookDetails> chapterBooks,
  ) {
    final byWorkId = <String, ChapterBookDetails>{
      for (final cb in chapterBooks) cb.workId: cb,
    };

    return books.map((book) {
      if (book.chapterMatchManual && book.chapterMatch != null) {
        final refreshed = byWorkId[book.chapterMatch!.workId];
        return refreshed != null
            ? book.copyWith(
                chapterMatch: refreshed.forRecording(
                  book.chapterMatch!.recordingId,
                ),
              )
            : book;
      }
      final match = findBestMatch(book, chapterBooks);
      if (match != null) {
        return book.copyWith(chapterMatch: match, chapterMatchManual: false);
      }
      return book;
    }).toList();
  }
}

class ChapterSyncService {
  ChapterSyncService({ChapterDataSource? dataSource})
    : _dataSource = dataSource ?? FirestoreChapterDataSource();

  final ChapterDataSource _dataSource;

  String? get lastSyncWarning => _dataSource.lastSyncWarning;

  Future<ChapterSessionInfo?> currentSession(AppSettings settings) =>
      _dataSource.currentSession(settings);

  Future<ChapterSessionInfo> signInEmulatorTestAccount(AppSettings settings) =>
      _dataSource.signInEmulatorTestAccount(settings);

  Future<ChapterSessionInfo> signInWithGoogle(AppSettings settings) =>
      _dataSource.signInWithGoogle(settings);

  Future<void> signOut(AppSettings settings) => _dataSource.signOut(settings);

  Future<List<ChapterBookDetails>> fetchLibrary(AppSettings settings) =>
      _dataSource.fetchUserBooks(settings);

  Future<Map<String, ChapterBookProgress>> fetchProgress(
    AppSettings settings,
  ) => _dataSource.fetchProgress(settings);

  Future<ChapterReadingData> fetchReadingData(AppSettings settings) =>
      _dataSource.fetchReadingData(settings);

  Future<void> writeGoal(
    AppSettings settings,
    String id,
    Map<String, dynamic> fields,
  ) => _dataSource.writeGoal(settings, id, fields);

  Future<ListeningWriteResult> writeListeningSession(
    AppSettings settings,
    ListeningSession session,
  ) => _dataSource.writeListeningSession(settings, session);
}
