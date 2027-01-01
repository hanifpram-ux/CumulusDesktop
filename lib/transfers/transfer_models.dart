enum TransferDirection { upload, download }

enum TransferStatus { pending, running, paused, success, failed, cancelled }

/// One file's transfer job. For uploads, [sourcePath] is the local file path
/// and [remoteKey] is the destination object key. For downloads, [remoteKey]
/// is the source object key and [sourcePath] is the local destination path.
class TransferItem {
  TransferItem({
    required this.id,
    required this.displayName,
    required this.remoteKey,
    required this.localPath,
    this.sizeHint = 0,
    this.status = TransferStatus.pending,
    this.loaded = 0,
    this.total = 0,
    this.errorMessage,
    this.historyId,
  });

  final int id;
  final String displayName;
  final String remoteKey;
  final String localPath;
  final int sizeHint;

  /// Links this item to a DownloadHistoryEntry.id so TransferQueue's
  /// onItemUpdate callback can keep the cross-session history record in
  /// sync as the download progresses. Null for items not backed by history
  /// (uploads, or downloads started before this existed).
  final String? historyId;

  TransferStatus status;
  int loaded;
  int total;
  String? errorMessage;

  /// Set while a pause is requested but the in-flight chunk hasn't yielded
  /// yet; the worker checks this between chunks/parts and stops there,
  /// leaving whatever has landed on disk (for downloads) in place so a
  /// resume can continue with an HTTP Range request instead of restarting.
  bool pauseRequested = false;

  /// Set when the item should stop entirely (not just pause) — the worker
  /// treats this the same as a failure so the item lands in the Failed tab
  /// and can be retried like any other failure.
  bool cancelRequested = false;

  TransferItem copyWith({
    TransferStatus? status,
    int? loaded,
    int? total,
    String? errorMessage,
  }) {
    return TransferItem(
      id: id,
      displayName: displayName,
      remoteKey: remoteKey,
      localPath: localPath,
      sizeHint: sizeHint,
      status: status ?? this.status,
      loaded: loaded ?? this.loaded,
      total: total ?? this.total,
      errorMessage: errorMessage,
      historyId: historyId,
    )
      ..pauseRequested = pauseRequested
      ..cancelRequested = cancelRequested;
  }
}

enum TransferTab { all, pending, success, failed }
