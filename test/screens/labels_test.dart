import 'package:flutter_test/flutter_test.dart';
import 'package:prologue/utils/duration_format.dart';

/// Times, dates and sizes as they are written on screen.
void main() {
  Duration d({int h = 0, int m = 0, int s = 0}) =>
      Duration(hours: h, minutes: m, seconds: s);

  group('Works', () {
    test('clock times', () {
      expect(formatClockDuration(d(m: 3, s: 5)), '03:05');
      expect(formatClockDuration(d(h: 2, m: 3, s: 5)), '2:03:05');
    });

    test('lengths', () {
      expect(formatHumanDuration(d(h: 5, m: 48)), '5h 48m');
      expect(formatHumanDuration(d(h: 5)), '5h');
      expect(formatChapterDuration(d(m: 14, s: 20)), '14m 20s');
      expect(formatChapterDuration(d(h: 1, m: 5)), '1h 5m');
    });

    test('time left, one or many', () {
      expect(formatLongRemainingDuration(d(h: 12, m: 20)), '12hrs 20mins left');
      expect(formatLongRemainingDuration(d(h: 1, m: 1)), '1hr 1min left');
      expect(formatLongRemainingDuration(d(m: 45)), '45mins left');
    });

    test('progress reads the same everywhere', () {
      String label(double f, {bool started = true, bool done = false}) =>
          formatProgressLabel(
            fraction: f,
            hasStarted: started,
            isCompleted: done,
            total: d(h: 10),
            remaining: d(h: 5, m: 48),
          );
      expect(label(0.42), '42% · 5h 48m left');
      expect(label(0, started: false), '10h');
      expect(label(1, done: true), 'Finished · 10h');
    });

    test('file sizes', () {
      expect(formatFileSize(512), '512 B');
      expect(formatFileSize(1536), '1.5 KB');
      expect(formatFileSize(3 * 1024 * 1024 * 1024), '3.0 GB');
    });

    test('dates', () {
      expect(formatDate(DateTime(2026, 12, 30)), 'Dec 30, 2026');
    });
  });

  group('Edge case', () {
    test('nothing left and less than a minute', () {
      expect(formatLongRemainingDuration(Duration.zero), '0mins left');
      expect(formatLongRemainingDuration(d(s: 40)), '40s left');
      expect(formatChapterDuration(Duration.zero), '0s');
      expect(formatFileSize(0), '0 B');
    });
  });

  group('Wrong input', () {
    test('a time below zero reads as zero', () {
      expect(formatClockDuration(const Duration(seconds: -5)), '00:00');
      expect(formatHumanDuration(const Duration(seconds: -5)), '0s');
      expect(
        formatLongRemainingDuration(const Duration(minutes: -5)),
        '0mins left',
      );
    });
  });

  group('Nothing there', () {
    test('a book of unknown length', () {
      String label({bool started = true, bool done = false}) =>
          formatProgressLabel(
            fraction: 0.4,
            hasStarted: started,
            isCompleted: done,
          );
      expect(label(), '40%');
      expect(label(started: false), '');
      expect(label(done: true), 'Finished');
    });
  });
}
