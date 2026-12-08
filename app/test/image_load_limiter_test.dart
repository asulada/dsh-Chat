import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/bridge/image_load_limiter.dart';

void main() {
  group('ImageLoadLimiter', () {
    test('最多同时跑 maxConcurrent 个，其余 FIFO 排队', () async {
      final limiter = ImageLoadLimiter(maxConcurrent: 2);
      final gates = <Completer<void>>[];
      final started = <int>[];
      final futures = <Future<void>>[];
      for (var i = 0; i < 4; i++) {
        final gate = Completer<void>();
        gates.add(gate);
        futures.add(
          limiter.run(() async {
            started.add(i);
            await gate.future;
          }),
        );
      }
      await Future<void>.delayed(Duration.zero);
      expect(started, [0, 1]);
      expect(limiter.active, 2);
      expect(limiter.waiting, 2);

      gates[0].complete();
      await Future<void>.delayed(Duration.zero);
      expect(started, [0, 1, 2]); // 队首先补位

      gates[1].complete();
      gates[2].complete();
      await Future<void>.delayed(Duration.zero);
      expect(started, [0, 1, 2, 3]);
      gates[3].complete();
      await Future.wait(futures);
      expect(limiter.active, 0);
      expect(limiter.waiting, 0);
    });

    test('任务抛错也会归还名额', () async {
      final limiter = ImageLoadLimiter(maxConcurrent: 1);
      await expectLater(
        limiter.run(() async => throw StateError('boom')),
        throwsStateError,
      );
      expect(limiter.active, 0);
      await limiter.run(() async {});
    });
  });

  group('FailureCooldown', () {
    test('窗口内 blocked，窗口外自动解除', () {
      var now = DateTime(2026, 12, 8, 12);
      final cd = FailureCooldown(
        window: const Duration(seconds: 10),
        clock: () => now,
      );
      expect(cd.blocked('/a.png'), isFalse);
      cd.record('/a.png');
      expect(cd.blocked('/a.png'), isTrue);
      expect(cd.blocked('/b.png'), isFalse);
      now = now.add(const Duration(seconds: 9));
      expect(cd.blocked('/a.png'), isTrue);
      now = now.add(const Duration(seconds: 2));
      expect(cd.blocked('/a.png'), isFalse);
      expect(cd.length, 0); // 过期即清
    });

    test('clear / clearAll', () {
      final cd = FailureCooldown();
      cd.record('a');
      cd.record('b');
      cd.clear('a');
      expect(cd.blocked('a'), isFalse);
      expect(cd.blocked('b'), isTrue);
      cd.clearAll();
      expect(cd.length, 0);
    });
  });

  group('LruByteCache', () {
    test('按字节淘汰最久未用；命中会 touch', () {
      final cache = LruByteCache(maxBytes: 10);
      cache.put('a', Uint8List.fromList([1, 2, 3, 4]));
      cache.put('b', Uint8List.fromList([5, 6, 7, 8]));
      expect(cache.totalBytes, 8);
      expect(cache.get('a'), isNotNull); // a 变成最近使用
      cache.put('c', Uint8List.fromList([9, 9, 9, 9])); // 12 > 10，淘汰 b
      expect(cache.get('b'), isNull);
      expect(cache.get('a'), isNotNull);
      expect(cache.get('c'), isNotNull);
      expect(cache.totalBytes, 8);
    });

    test('重复 key 覆盖、remove、clear', () {
      final cache = LruByteCache(maxBytes: 100);
      cache.put('a', Uint8List(10));
      cache.put('a', Uint8List(4));
      expect(cache.totalBytes, 4);
      expect(cache.length, 1);
      cache.remove('a');
      expect(cache.totalBytes, 0);
      cache.put('b', Uint8List(3));
      cache.clear();
      expect(cache.length, 0);
      expect(cache.totalBytes, 0);
    });

    test('单条超上限时自己也留不住', () {
      final cache = LruByteCache(maxBytes: 4);
      cache.put('big', Uint8List(8));
      expect(cache.length, 0);
      expect(cache.totalBytes, 0);
    });
  });
}
