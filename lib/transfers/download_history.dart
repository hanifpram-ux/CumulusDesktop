enum DownloadHistoryStatus { completed, incomplete, failed }

/// One row of the persisted, cross-session download record — separate from
/// TransferItem (which only lives for the current TransferQueue/session).
/// Written to disk after every progress update for downloads so that if the
/// app is closed mid-download, the next launch can tell an in-progress file
/// apart from a finished one and offer to resume it.
class DownloadHistoryEntry {
  DownloadHistoryEntry({
    required this.id,
    required this.serverId,
    required this.remoteKey,
    required this.localPath,
    required this.remoteSize,
    required this.downloadedBytes,
    required this.status,
    required this.updatedAt,
  });

  final String id;
  final String serverId;
  final String remoteKey;
  final String localPath;
  final int remoteSize;
  final int downloadedBytes;
  final DownloadHistoryStatus status;
  final DateTime updatedAt;

  DownloadHistoryEntry copyWith({
    int? downloadedBytes,
    DownloadHistoryStatus? status,
    DateTime? updatedAt,
  }) {
    return DownloadHistoryEntry(
      id: id,
      serverId: serverId,
      remoteKey: remoteKey,
      localPath: localPath,
      remoteSize: remoteSize,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      status: status ?? this.status,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'serverId': serverId,
        'remoteKey': remoteKey,
        'localPath': localPath,
        'remoteSize': remoteSize,
        'downloadedBytes': downloadedBytes,
        'status': status.name,
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory DownloadHistoryEntry.fromJson(Map<String, dynamic> json) {
    return DownloadHistoryEntry(
      id: json['id'] as String,
      serverId: json['serverId'] as String,
      remoteKey: json['remoteKey'] as String,
      localPath: json['localPath'] as String,
      remoteSize: json['remoteSize'] as int,
      downloadedBytes: json['downloadedBytes'] as int,
      status: DownloadHistoryStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => DownloadHistoryStatus.failed,
      ),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? DateTime.now(),
    );
  }
}
