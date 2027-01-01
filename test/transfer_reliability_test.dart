import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cumulus_desktop/storage/transfer_reliability.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TransferSlots', () {
    test('never runs more than max tasks and serves waiters in order', () async {
      final slots = TransferSlots(2);
      var running = 0;
      var peak = 0;
      final order = <int>[];

      Future<void> task(int i) => slots.run(() async {
            order.add(i);
            running++;
            peak = running > peak ? running : peak;
            await Future<void>.delayed(const Duration(milliseconds: 10));
            running--;
          });

      await Future.wait([for (var i = 0; i < 6; i++) task(i)]);
      expect(peak, 2);
      expect(order, [0, 1, 2, 3, 4, 5]);
      expect(slots.active, 0);
    });

    test('raising max lets queued tasks start immediately', () async {
      final slots = TransferSlots(1);
      final gate = Completer<void>();
      var started = 0;
      final first = slots.run(() async {
        started++;
        await gate.future;
      });
      final second = slots.run(() async => started++);
      await Future<void>.delayed(Duration.zero);
      expect(started, 1);

      slots.max = 2;
      await second;
      expect(started, 2);
      gate.complete();
      await first;
    });

    test('a failing task releases its slot', () async {
      final slots = TransferSlots(1);
      await expectLater(slots.run(() async => throw StateError('x')), throwsStateError);
      expect(await slots.run(() async => 'next'), 'next');
    });
  });

  group('StallWatchdog', () {
    // A fake request that only ends when its cancel token fires.
    Future<void> hangUntilCancelled(CancelToken token) async {
      final e = await token.whenCancel;
      throw e;
    }

    test('aborts a request with no progress as a retryable stall', () async {
      final watchdog = StallWatchdog(null, timeout: const Duration(milliseconds: 50));
      Object? error;
      try {
        await watchdog.guard(hangUntilCancelled);
      } catch (e) {
        error = e;
      }
      expect(error, isA<TransferStalledException>());
      expect(isTransientTransferError(error!), isTrue);
    });

    test('progress keeps a slow-but-moving request alive', () async {
      final watchdog = StallWatchdog(null, timeout: const Duration(milliseconds: 60));
      final result = await watchdog.guard((token) async {
        for (var i = 0; i < 5; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          watchdog.progress();
        }
        return 'done';
      });
      expect(result, 'done');
    });

    test('a user cancel is not reported as a stall', () async {
      final userToken = CancelToken();
      final watchdog = StallWatchdog(userToken, timeout: const Duration(seconds: 5));
      Timer(const Duration(milliseconds: 10), userToken.cancel);
      Object? error;
      try {
        await watchdog.guard(hangUntilCancelled);
      } catch (e) {
        error = e;
      }
      expect(error, isA<DioException>());
      expect(CancelToken.isCancel(error as DioException), isTrue);
      expect(watchdog.stalled, isFalse);
    });
  });

  test('writeResponseToFile fails a download whose body stops arriving', () async {
    final dir = Directory.systemTemp.createTempSync('cumulus_stall_dl');
    addTearDown(() => dir.deleteSync(recursive: true));
    final controller = StreamController<Uint8List>();
    controller.add(Uint8List.fromList([1, 2, 3]));
    final body = ResponseBody(controller.stream, 200);

    await expectLater(
      writeResponseToFile(body, File('${dir.path}/x.bin'), append: false, idle: const Duration(milliseconds: 50)),
      throwsA(isA<TransferStalledException>()),
    );
    expect(await File('${dir.path}/x.bin').readAsBytes(), [1, 2, 3]);
    await controller.close();
  });

  test('retry delay grows, is jittered and capped', () {
    expect(retryDelay(1).inMilliseconds, inInclusiveRange(1000, 2000));
    expect(retryDelay(3).inMilliseconds, inInclusiveRange(4000, 5000));
    expect(retryDelay(10).inMilliseconds, inInclusiveRange(30000, 31000));
  });
}
