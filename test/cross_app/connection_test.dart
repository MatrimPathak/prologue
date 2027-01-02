import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// On Wi-Fi where one of the server's addresses never answers, the database
/// library gets through only when told to try them side by side. It reads
/// that once, so it must be set by the first code of the app that runs.
void main() {
  group('Past bug', () {
    test('the phone online but nothing syncing: every address is tried', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(
        manifest,
        contains(RegExp(r'android:name="\.PrologueApplication"')),
      );
      final application = File(
        'android/app/src/main/kotlin/com/chapterreads/prologue/PrologueApplication.kt',
      ).readAsStringSync();
      for (final setting in const [
        'GRPC_EXPERIMENTAL_ENABLE_NEW_PICK_FIRST',
        'GRPC_PF_USE_HAPPY_EYEBALLS',
      ]) {
        expect(application, contains('System.setProperty("$setting", "true")'));
      }
      expect(application, contains('companion object {\n        init {'));
    });

    test('an hour later, renewing the sign-in does not stop the sync', () {
      const folder = 'android/app/src/main/kotlin/com/chapterreads/prologue';
      final application = File('$folder/PrologueApplication.kt')
          .readAsStringSync();
      expect(application, contains('AccountConnections.install(this)'));
      final connections = File('$folder/AccountConnections.kt')
          .readAsStringSync();
      for (final server in const [
        'securetoken.googleapis.com',
        'firebaseappcheck.googleapis.com',
        'firebaseinstallations.googleapis.com',
      ]) {
        expect(connections, contains('"$server"'));
      }
      // Sign-in sends a header without a value, which the engine refuses.
      expect(
        connections,
        contains('if (value != null) to.setRequestProperty(key, value)'),
      );
      // Books are streamed from Drive as before.
      expect(connections, isNot(contains('drive')));
    });
  });
}
