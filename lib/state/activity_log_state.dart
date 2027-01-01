import 'package:flutter_riverpod/flutter_riverpod.dart';

enum LogLevel { info, success, error, warning }

class LogEntry {
  const LogEntry({required this.timestamp, required this.message, required this.level});
  final DateTime timestamp;
  final String message;
  final LogLevel level;
}

/// Port of manager.js's log() — an in-memory, session-only activity log
/// (no persistence, matching the original: refreshing loses history).
class ActivityLogNotifier extends Notifier<List<LogEntry>> {
  @override
  List<LogEntry> build() => [];

  void log(String message, [LogLevel level = LogLevel.info]) {
    state = [...state, LogEntry(timestamp: DateTime.now(), message: message, level: level)];
  }
}

final activityLogProvider = NotifierProvider<ActivityLogNotifier, List<LogEntry>>(ActivityLogNotifier.new);
