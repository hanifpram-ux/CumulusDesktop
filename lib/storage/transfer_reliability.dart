import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'storage_models.dart';

/// Reliability building blocks for uploads/downloads, modelled on what a
/// browser's network stack gives the Cumulus extension for free:
///
///  * [TransferSlots] — a cap on real in-flight transfer requests (Chrome
///    caps connections per host), so "20 parallel files" never turns into
///    80 sockets once multipart parts are counted.
///  * [StallWatchdog] — aborts a request whose bytes stop moving (dropped
///    Wi-Fi, sleep/resume, half-open TCP), which otherwise hangs forever.
///  * [buildTransferDio] — a separate connection pool for bulk transfers, so
///    browsing (listing, HEAD) never queues behind a big upload batch.
///  * [isTransientTransferError] — what's worth retrying.

/// FIFO async semaphore with an adjustable limit.
///
/// Requests acquire a slot *before* they're signed, so an S3 signature is
/// always fresh when the bytes actually start flowing (a request that sat in
/// an HTTP client's internal queue for >15 minutes would be rejected as
/// expired).
class TransferSlots {
  TransferSlots(this._max);

  int _max;
  int _active = 0;
  final Queue<Completer<void>> _waiters = Queue();

  int get max => _max;
  int get active => _active;

  set max(int value) {
    _max = value.clamp(1, 200);
    _drain();
  }

  Future<T> run<T>(Future<T> Function() task) async {
    await _acquire();
    try {
      return await task();
    } finally {
      _active--;
      _drain();
    }
  }

  Future<void> _acquire() {
    if (_active < _max && _waiters.isEmpty) {
      _active++;
      return Future.value();
    }
    final c = Completer<void>();
    _waiters.add(c);
    return c.future;
  }

  void _drain() {
    while (_active < _max && _waiters.isNotEmpty) {
      _active++;
      _waiters.removeFirst().complete();
    }
  }
}

/// Thrown when a transfer was aborted because no bytes moved for a while.
/// Treated as transient, so the request is retried (downloads resume).
class TransferStalledException extends StorageNetworkException {
  TransferStalledException(Duration idle) : super('Transfer stalled: no data for ${idle.inSeconds}s');
}

/// Cancels a request whose byte counter hasn't moved for [timeout]. Use its
/// [token] for the request and call [progress] from the progress callback.
/// Cancelling the caller's own [userToken] (pause/cancel) still works.
class StallWatchdog {
  StallWatchdog(CancelToken? userToken, {this.timeout = defaultTimeout}) {
    if (userToken != null) {
      if (userToken.isCancelled) {
        token.cancel('user');
      } else {
        userToken.whenCancel.then((_) {
          if (!token.isCancelled) token.cancel('user');
        });
      }
    }
    _arm();
  }

  static const defaultTimeout = Duration(seconds: 90);

  final Duration timeout;
  final CancelToken token = CancelToken();
  bool _stalled = false;
  Timer? _timer;

  bool get stalled => _stalled;

  void _arm() {
    _timer?.cancel();
    _timer = Timer(timeout, () {
      _stalled = true;
      if (!token.isCancelled) token.cancel('stalled');
    });
  }

  void progress() {
    if (!_stalled) _arm();
  }

  void dispose() => _timer?.cancel();

  /// Runs [request] under the watchdog, turning a watchdog abort into a
  /// [TransferStalledException] (retryable) rather than a user cancellation.
  Future<T> guard<T>(Future<T> Function(CancelToken token) request) async {
    try {
      return await request(token);
    } catch (e) {
      if (_stalled) throw TransferStalledException(timeout);
      rethrow;
    } finally {
      dispose();
    }
  }
}

/// Dio for bulk transfers: own connection pool, bounded connect time, a
/// bounded wait for response headers, and longer keep-alive so consecutive
/// multipart parts reuse TLS connections instead of re-handshaking.
Dio buildTransferDio() {
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 30),
    // Time from "body fully sent" to response headers — not total duration.
    receiveTimeout: const Duration(minutes: 2),
    validateStatus: (_) => true,
  ));
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () => HttpClient()
      ..idleTimeout = const Duration(seconds: 20)
      ..connectionTimeout = const Duration(seconds: 30),
  );
  return dio;
}

/// Dio for small API calls (listing, HEAD, copy, delete): fails within a
/// minute instead of hanging the UI on a dead connection.
Dio buildApiDio() => Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 60),
      validateStatus: (_) => true,
    ));

/// Network errors, timeouts, stalls, 408/429 and 5xx are worth retrying;
/// auth/permission/not-found errors are not.
bool isTransientTransferError(Object e) {
  if (e is StorageException) {
    final code = e.statusCode;
    return code == 0 || code == 408 || code == 429 || code >= 500;
  }
  if (e is DioException) return !CancelToken.isCancel(e);
  return e is StorageNetworkException || e is SocketException || e is HttpException || e is TimeoutException;
}

final _jitter = Random();

/// Exponential backoff with jitter: ~1s, 2s, 4s, 8s, 16s (capped at 30s),
/// plus up to 1s random so twenty transfers that failed together on a
/// network blip don't all hit the server again in the same instant.
Duration retryDelay(int attempt) {
  final base = min(30, 1 << (attempt - 1));
  return Duration(milliseconds: base * 1000 + _jitter.nextInt(1000));
}

/// Streams a download body to [destFile], aborting with a retryable
/// [TransferStalledException] if no bytes arrive for [idle].
Future<void> writeResponseToFile(
  ResponseBody body,
  File destFile, {
  required bool append,
  Duration idle = StallWatchdog.defaultTimeout,
}) async {
  await destFile.parent.create(recursive: true);
  final sink = destFile.openWrite(mode: append ? FileMode.append : FileMode.write);
  try {
    await body.stream.timeout(idle, onTimeout: (s) => s.addError(TransferStalledException(idle))).forEach(sink.add);
  } finally {
    await sink.close();
  }
}
