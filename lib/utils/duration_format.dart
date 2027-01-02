import 'package:intl/intl.dart';

/// "Dec 30, 2026", on the reader's calendar.
String formatDate(DateTime at) => DateFormat.yMMMd().format(at.toLocal());

String formatClockDuration(Duration duration) {
  final safe = duration.isNegative ? Duration.zero : duration;
  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60);
  final seconds = safe.inSeconds.remainder(60);

  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

String formatHumanDuration(Duration duration) {
  final safe = duration.isNegative ? Duration.zero : duration;
  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60);
  if (hours > 0 && minutes > 0) return '${hours}h ${minutes}m';
  if (hours > 0) return '${hours}h';
  if (minutes > 0) return '${minutes}m';
  return '${safe.inSeconds}s';
}

String formatChapterDuration(Duration duration) {
  final safe = duration.isNegative ? Duration.zero : duration;
  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60);
  final seconds = safe.inSeconds.remainder(60);
  if (hours > 0 && minutes > 0) return '${hours}h ${minutes}m';
  if (hours > 0) return '${hours}h';
  if (minutes > 0 && seconds > 0) return '${minutes}m ${seconds}s';
  if (minutes > 0) return '${minutes}m';
  return '${safe.inSeconds}s';
}

String formatLongRemainingDuration(Duration duration) {
  final safe = duration.isNegative ? Duration.zero : duration;
  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60);
  final hrLabel = hours == 1 ? 'hr' : 'hrs';
  final minLabel = minutes == 1 ? 'min' : 'mins';
  if (hours > 0 && minutes > 0) {
    return '$hours$hrLabel $minutes$minLabel left';
  }
  if (hours > 0) return '$hours$hrLabel left';
  if (minutes > 0) return '$minutes$minLabel left';
  if (safe.inSeconds > 0) return '${safe.inSeconds}s left';
  return '0mins left';
}

/// "42% · 5h 10m left", "Finished · 9h" or just the length: how far through
/// a book is, wherever it is listed.
String formatProgressLabel({
  required double fraction,
  required bool hasStarted,
  required bool isCompleted,
  Duration? total,
  Duration? remaining,
}) {
  final length = total == null ? null : formatHumanDuration(total);
  if (isCompleted) return length == null ? 'Finished' : 'Finished · $length';
  if (!hasStarted) return length ?? '';
  final percent = '${(fraction * 100).round()}%';
  return remaining == null
      ? percent
      : '$percent · ${formatHumanDuration(remaining)} left';
}

String formatFileSize(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  return '${value.toStringAsFixed(unitIndex == 0 ? 0 : 1)} ${units[unitIndex]}';
}
