import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'transfer_queue.dart';

/// Holds the currently active upload/download TransferQueue, if any — mirrors
/// manager.js keeping #upload-progress and #download-progress as separate
/// panels/state. A new queue replaces the previous one for that direction
/// (matching the original: starting a new batch tears down the old panel).
///
/// The queue itself is a ChangeNotifier — widgets displaying it should wrap
/// with ListenableBuilder/AnimatedBuilder to react to its own progress
/// updates rather than expecting this provider to re-emit on every tick.
class ActiveTransferNotifier extends Notifier<TransferQueue?> {
  @override
  TransferQueue? build() => null;

  void start(TransferQueue queue) {
    state?.close();
    state = queue;
  }

  void closeAndClear() {
    state?.close();
    state = null;
  }
}

final activeUploadQueueProvider = NotifierProvider<ActiveTransferNotifier, TransferQueue?>(
  ActiveTransferNotifier.new,
);

final activeDownloadQueueProvider = NotifierProvider<ActiveTransferNotifier, TransferQueue?>(
  ActiveTransferNotifier.new,
);
