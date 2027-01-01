import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../storage/storage_client.dart';
import 'transfer_models.dart';

/// Generic worker-pool transfer engine, replacing the duplicated
/// uploadEntries()/downloadMultiple() implementations in manager.js with one
/// parameterized engine. Concurrency defaults to 20 (clamped 1-50), matching
/// the original.
///
/// Unlike the JS version — which fully buffers the file into memory to
/// compute the SigV4 payload hash before sending, and buffers the whole
/// response into a Blob on download — this passes File handles straight
/// through to the StorageClient, which streams to/from disk (and, for large
/// S3 uploads, splits into multipart chunks), so a desktop-sized
/// upload/download never has to hold a multi-GB file in RAM.
class TransferQueue extends ChangeNotifier {
  TransferQueue({
    required this.direction,
    required this.client,
    required this.items,
    required this.maxConcurrent,
    this.onItemUpdate,
  }) {
    _startTime = DateTime.now();
    _spawnWorkers();
  }

  final TransferDirection direction;
  final StorageClient client;
  final List<TransferItem> items;
  final int maxConcurrent;

  /// Called whenever an item with a non-null [TransferItem.historyId]
  /// changes status or progress, so the caller can mirror it into the
  /// cross-session DownloadHistoryEntry store. Not called for items without
  /// a historyId (e.g. uploads).
  final void Function(TransferItem item)? onItemUpdate;

  /// Status changes (started/finished/failed) are reported immediately.
  void _notifyItem(int idx) {
    _dirty.remove(idx);
    final item = items[idx];
    if (item.historyId != null) onItemUpdate?.call(item);
    notifyListeners();
  }

  /// Byte-progress updates arrive every few KB per transfer — thousands per
  /// second across a big batch — so they're coalesced and flushed at most
  /// every [_progressInterval] to keep the UI thread free.
  void _notifyProgress(int idx) {
    _dirty.add(idx);
    _progressTimer ??= Timer(_progressInterval, _flushProgress);
  }

  void _flushProgress() {
    _progressTimer = null;
    if (_dirty.isEmpty) return;
    for (final idx in _dirty) {
      final item = items[idx];
      if (item.historyId != null) onItemUpdate?.call(item);
    }
    _dirty.clear();
    notifyListeners();
  }

  static const _progressInterval = Duration(milliseconds: 150);
  final Set<int> _dirty = {};
  Timer? _progressTimer;

  late DateTime _startTime;
  int _nextIndex = 0;
  int _activeWorkers = 0;
  int successCount = 0;
  int failCount = 0;
  int doneCount = 0;
  int totalBytesTransferred = 0;
  bool completed = false;
  bool closed = false;

  /// Live cancel token for whichever item is currently in flight, keyed by
  /// item id. Pausing and cancelling both go through this token — the only
  /// difference is what the caller does after the resulting
  /// TransferCancelledException: pause leaves the item paused for a manual
  /// resume, cancel marks it failed for a manual retry.
  final Map<int, CancelToken> _activeCancelTokens = {};

  int get totalCount => items.length;

  double get elapsedSeconds => DateTime.now().difference(_startTime).inMilliseconds / 1000;

  int _sizeOf(TransferItem i) => i.total > 0 ? i.total : i.sizeHint;

  /// Bytes sent so far, counting in-flight progress (uploads only — download
  /// totals aren't known until each file starts).
  int get _uploadedBytes => items.fold(0, (sum, i) => sum + (i.status == TransferStatus.success ? _sizeOf(i) : i.loaded));
  int get _uploadTotalBytes => items.fold(0, (sum, i) => sum + _sizeOf(i));

  String get speedLabel {
    final elapsed = elapsedSeconds;
    if (elapsed <= 0) return '—';
    final bytes = direction == TransferDirection.upload ? _uploadedBytes : totalBytesTransferred;
    return '${_formatBytes((bytes / elapsed).round())}/s';
  }

  String get etaLabel {
    if (completed) return '';
    final elapsed = elapsedSeconds;
    if (direction == TransferDirection.upload) {
      final done = _uploadedBytes;
      if (done <= 0 || elapsed < 2) return '—';
      final remaining = (_uploadTotalBytes - done) / (done / elapsed);
      return '${_formatDuration(remaining.round())} left';
    }
    if (doneCount == 0) return '—';
    final rate = doneCount / elapsed;
    if (rate <= 0) return '—';
    return '${_formatDuration(((totalCount - doneCount) / rate).round())} left';
  }

  static String _formatDuration(int seconds) {
    if (seconds < 60) return '${seconds}s';
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final sec = seconds % 60;
    if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
    return '${m}m ${sec.toString().padLeft(2, '0')}s';
  }

  List<TransferItem> itemsForTab(TransferTab tab) {
    switch (tab) {
      case TransferTab.all:
        return items;
      case TransferTab.pending:
        return items
            .where((i) =>
                i.status == TransferStatus.pending ||
                i.status == TransferStatus.running ||
                i.status == TransferStatus.paused)
            .toList();
      case TransferTab.success:
        return items.where((i) => i.status == TransferStatus.success).toList();
      case TransferTab.failed:
        return items.where((i) => i.status == TransferStatus.failed || i.status == TransferStatus.cancelled).toList();
    }
  }

  /// True once every item has reached a terminal state (success/failed/
  /// cancelled) — a paused item is deliberately not terminal, since it's
  /// waiting on the user to resume or cancel it rather than being "done".
  bool get _allItemsSettled => items.every((i) =>
      i.status == TransferStatus.success || i.status == TransferStatus.failed || i.status == TransferStatus.cancelled);

  /// Tops the worker pool back up to [maxConcurrent] for whatever is still
  /// unclaimed. Called at construction and again from [enqueue], so items
  /// added to a running queue (e.g. a second drag-and-drop while the first is
  /// still uploading) join the same pool instead of replacing it.
  void _spawnWorkers() {
    final unclaimed = items.length - _nextIndex;
    final toSpawn = (maxConcurrent.clamp(1, 50) - _activeWorkers).clamp(0, unclaimed);
    if (toSpawn == 0 && _activeWorkers == 0) {
      completed = _allItemsSettled;
      notifyListeners();
      return;
    }
    for (var i = 0; i < toSpawn; i++) {
      _activeWorkers++;
      _worker().whenComplete(() {
        _activeWorkers--;
        if (_activeWorkers == 0) {
          completed = _allItemsSettled;
          notifyListeners();
        }
      });
    }
  }

  /// Appends [newItems] to this queue and starts them right away. A queue
  /// that had already finished restarts its clock so speed/ETA reflect the
  /// new batch rather than the idle time since the last one.
  void enqueue(List<TransferItem> newItems) {
    if (closed || newItems.isEmpty) return;
    if (completed) _startTime = DateTime.now();
    items.addAll(newItems);
    completed = false;
    notifyListeners();
    _spawnWorkers();
  }

  Future<void> _worker() async {
    while (true) {
      if (closed) return;
      final idx = _nextIndex;
      if (idx >= items.length) return;
      _nextIndex++;
      // Items seeded with a non-pending status (e.g. a history entry reopened
      // as "paused" so the UI shows a Resume button rather than auto-running)
      // are left alone until the caller explicitly resumes/retries them.
      if (items[idx].status != TransferStatus.pending) continue;
      await _process(items[idx]);
    }
  }

  Future<void> _process(TransferItem item, {int resumeFromByte = 0}) async {
    final idx = items.indexOf(item);
    items[idx] = item.copyWith(status: TransferStatus.running, loaded: resumeFromByte, errorMessage: null);
    items[idx].pauseRequested = false;
    items[idx].cancelRequested = false;
    _notifyItem(idx);

    final cancelToken = CancelToken();
    _activeCancelTokens[item.id] = cancelToken;

    try {
      if (direction == TransferDirection.upload) {
        await _uploadOne(idx, cancelToken);
      } else {
        await _downloadOne(idx, cancelToken, resumeFromByte: resumeFromByte);
      }
      successCount++;
      items[idx] = items[idx].copyWith(status: TransferStatus.success, loaded: items[idx].total);
    } on TransferCancelledException {
      if (items[idx].pauseRequested) {
        items[idx] = items[idx].copyWith(status: TransferStatus.paused);
      } else {
        failCount++;
        items[idx] = items[idx].copyWith(status: TransferStatus.cancelled, errorMessage: 'Cancelled');
      }
    } catch (e) {
      failCount++;
      items[idx] = items[idx].copyWith(status: TransferStatus.failed, errorMessage: e.toString());
    } finally {
      _activeCancelTokens.remove(item.id);
    }

    if (items[idx].status != TransferStatus.paused) doneCount++;
    _notifyItem(idx);
  }

  Future<void> _uploadOne(int idx, CancelToken cancelToken) async {
    final item = items[idx];
    final file = File(item.localPath);
    final size = await file.length();
    items[idx] = items[idx].copyWith(total: size);

    final contentType = guessContentType(item.displayName);
    await client.uploadFile(
      item.remoteKey,
      file,
      contentType,
      cancelToken: cancelToken,
      onProgress: (loaded, total) {
        items[idx] = items[idx].copyWith(loaded: loaded, total: total > 0 ? total : size);
        _notifyProgress(idx);
      },
    );
    totalBytesTransferred += size;
  }

  /// Downloads with automatic retry on transient failures (dropped
  /// connection, stall, 5xx). Each retry resumes from whatever is already on
  /// disk with a Range request, so a network blip near the end of a large
  /// file costs seconds, not the whole file.
  Future<void> _downloadOne(int idx, CancelToken cancelToken, {int resumeFromByte = 0}) async {
    final item = items[idx];
    final outFile = File(item.localPath);
    for (var attempt = 1;; attempt++) {
      final from = attempt == 1 ? resumeFromByte : (await outFile.exists() ? await outFile.length() : 0);
      try {
        await client.downloadFile(
          item.remoteKey,
          outFile,
          resumeFromByte: from,
          cancelToken: cancelToken,
          onProgress: (loaded, total) {
            items[idx] = items[idx].copyWith(loaded: loaded, total: total);
            _notifyProgress(idx);
          },
        );
        break;
      } catch (e) {
        final cancelled = e is TransferCancelledException || cancelToken.isCancelled;
        if (cancelled || attempt >= maxTransferAttempts || !isTransientTransferError(e)) rethrow;
        await Future<void>.delayed(retryDelay(attempt));
        if (cancelToken.isCancelled) throw TransferCancelledException();
      }
    }
    totalBytesTransferred += await outFile.length() - resumeFromByte;
  }

  /// Pauses a running item: cancels the in-flight request but leaves any
  /// bytes already written to disk in place, so [resume] can continue with
  /// an HTTP Range request instead of starting over.
  void pause(int itemId) {
    final idx = items.indexWhere((i) => i.id == itemId);
    if (idx == -1 || items[idx].status != TransferStatus.running) return;
    items[idx].pauseRequested = true;
    _activeCancelTokens[itemId]?.cancel();
  }

  /// Resumes a paused download from the last byte written to disk. Upload
  /// pausing/resuming isn't range-resumable (there's no partial-object
  /// concept to resume from on the server side for a plain PUT), so a paused
  /// upload restarts from byte 0 — still far cheaper than restarting the
  /// whole queue.
  Future<void> resume(int itemId) async {
    final idx = items.indexWhere((i) => i.id == itemId);
    if (idx == -1 || items[idx].status != TransferStatus.paused) return;
    completed = false;
    final resumeFromByte = direction == TransferDirection.download ? items[idx].loaded : 0;
    notifyListeners();
    await _process(items[idx], resumeFromByte: resumeFromByte);
    if (_allItemsSettled) {
      completed = true;
      notifyListeners();
    }
  }

  /// Cancels a running or paused item outright: the in-flight request (if
  /// any) is aborted and the item lands in the Failed tab, same as any other
  /// failure, so it can be retried like normal.
  void cancel(int itemId) {
    final idx = items.indexWhere((i) => i.id == itemId);
    if (idx == -1) return;
    final status = items[idx].status;
    if (status == TransferStatus.running) {
      items[idx].cancelRequested = true;
      _activeCancelTokens[itemId]?.cancel();
    } else if (status == TransferStatus.paused || status == TransferStatus.pending) {
      failCount++;
      doneCount++;
      items[idx] = items[idx].copyWith(status: TransferStatus.cancelled, errorMessage: 'Cancelled');
      notifyListeners();
    }
  }

  bool _isRetryable(TransferStatus status) => status == TransferStatus.failed || status == TransferStatus.cancelled;

  /// Re-runs a single failed/cancelled item from scratch, mirroring the
  /// individual retry button. Unlike [resume], this always starts over at
  /// byte 0 — a failure or explicit cancel doesn't guarantee the partial
  /// download on disk (if any) is still valid, so any leftover bytes are
  /// discarded first.
  Future<void> retry(int itemId) async {
    final idx = items.indexWhere((i) => i.id == itemId);
    if (idx == -1 || !_isRetryable(items[idx].status)) return;
    failCount--;
    doneCount--;
    completed = false;
    notifyListeners();
    if (direction == TransferDirection.download) {
      final outFile = File(items[idx].localPath);
      if (await outFile.exists()) await outFile.delete();
    }
    await _process(items[idx]);
    if (_allItemsSettled) {
      completed = true;
      notifyListeners();
    }
  }

  /// Re-runs all failed/cancelled items through a fresh worker pool, mirroring "Retry All Failed".
  Future<void> retryAllFailed() async {
    final failedIndexes = <int>[
      for (var i = 0; i < items.length; i++)
        if (_isRetryable(items[i].status)) i,
    ];
    if (failedIndexes.isEmpty) return;

    if (direction == TransferDirection.download) {
      for (final idx in failedIndexes) {
        final outFile = File(items[idx].localPath);
        if (await outFile.exists()) await outFile.delete();
      }
    }

    for (final _ in failedIndexes) {
      failCount--;
      doneCount--;
    }
    completed = false;
    notifyListeners();

    var cursor = 0;
    Future<void> worker() async {
      while (cursor < failedIndexes.length) {
        final idx = failedIndexes[cursor++];
        await _process(items[idx]);
      }
    }

    final workers = List.generate(maxConcurrent.clamp(1, failedIndexes.length), (_) => worker());
    await Future.wait(workers);
    completed = _allItemsSettled;
    notifyListeners();
  }

  void close() {
    closed = true;
    _progressTimer?.cancel();
    _progressTimer = null;
    for (final token in _activeCancelTokens.values) {
      token.cancel();
    }
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unitIndex = 0;
    while (value >= 1024 && unitIndex < units.length - 1) {
      value /= 1024;
      unitIndex++;
    }
    return '${value.toStringAsFixed(unitIndex > 0 ? 1 : 0)} ${units[unitIndex]}';
  }

  static String guessContentType(String filename) {
    final ext = filename.contains('.') ? filename.split('.').last.toLowerCase() : '';
    const map = {
      'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'gif': 'image/gif',
      'webp': 'image/webp', 'svg': 'image/svg+xml', 'bmp': 'image/bmp',
      'mp4': 'video/mp4', 'webm': 'video/webm', 'mov': 'video/quicktime',
      'mp3': 'audio/mpeg', 'wav': 'audio/wav', 'ogg': 'audio/ogg', 'flac': 'audio/flac',
      'pdf': 'application/pdf',
      'zip': 'application/zip', 'json': 'application/json', 'xml': 'application/xml',
      'csv': 'text/csv', 'txt': 'text/plain', 'md': 'text/markdown',
      'html': 'text/html', 'css': 'text/css', 'js': 'application/javascript',
    };
    return map[ext] ?? 'application/octet-stream';
  }
}
