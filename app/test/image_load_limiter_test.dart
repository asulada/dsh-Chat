import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/ui/image_load_limiter.dart';

/// 让挂起的微任务跑完（名额转手、任务启动都靠微任务）。
Future<void> drain() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

Uint8List bytes(int n) => Uint8List(n);

void main() {
  group('ImageLoadLimiter：并发闸', () {
    test('同时最多跑 maxConcurrent 个，其余排队（先进先出）', () async {
      final limiter = ImageLoadLimiter(maxConcurrent: 2);
      final gates = List.generate(4, (_) => Completer<void>());
      final started = <int>[];
      final running = <Future<void>>[];
      for (var i = 0; i < 4; i++) {
        running.add(
          limiter.run(() async {
            started.add(i);
            await gates[i].future;
          }),
        );
      }
      await drain();
      expect(started, [0, 1], reason: '第三张必须等名额');
      expect(limiter.active, 2);
      expect(limiter.waiting, 2);

      gates[1].complete();
      await drain();
      expect(started, [0, 1, 2], reason: '名额转给队首');

      gates[0].complete();
      gates[2].complete();
      await drain();
      expect(started, [0, 1, 2, 3]);

      gates[3].complete();
      await Future.wait(running);
      expect(limiter.active, 0);
      expect(limiter.waiting, 0);
    });

    test('任务抛错也把名额还回去', () async {
      final limiter = ImageLoadLimiter(maxConcurrent: 1);
      await expectLater(
        limiter.run(() async => throw StateError('boom')),
        throwsStateError,
      );
      expect(limiter.active, 0);
      // 名额确实回来了：下一个任务能跑。
      expect(await limiter.run(() async => 42), 42);
    });
  });

  group('FailureCooldown：限流冷却', () {
    test('窗口内 blocked，过期自动解除', () {
      var now = DateTime(2026, 12, 7, 23, 0, 0);
      final cooldown = FailureCooldown(
        window: const Duration(seconds: 10),
        clock: () => now,
      );
      expect(cooldown.blocked('/w/a.png'), isFalse);

      cooldown.record('/w/a.png');
      expect(cooldown.blocked('/w/a.png'), isTrue);
      expect(cooldown.blocked('/w/b.png'), isFalse, reason: '只挡失败过的那条');

      now = now.add(const Duration(seconds: 9));
      expect(cooldown.blocked('/w/a.png'), isTrue);

      now = now.add(const Duration(seconds: 2));
      expect(cooldown.blocked('/w/a.png'), isFalse, reason: '过期即解，且顺手清表');
      expect(cooldown.length, 0);
    });

    test('clear 立刻解除', () {
      final cooldown = FailureCooldown();
      cooldown.record('/w/a.png');
      cooldown.clear('/w/a.png');
      expect(cooldown.blocked('/w/a.png'), isFalse);
    });
  });

  group('LruByteCache：上限淘汰', () {
    test('超上限淘汰最久未用的那条', () {
      final cache = LruByteCache(maxBytes: 10);
      cache.put('/a', bytes(4));
      cache.put('/b', bytes(4));
      expect(cache.totalBytes, 8);

      cache.put('/c', bytes(4)); // 12 > 10 → 挤掉最早且没被碰过的 /a
      expect(cache.get('/a'), isNull);
      expect(cache.get('/b'), isNotNull);
      expect(cache.get('/c'), isNotNull);
      expect(cache.totalBytes, 8);
    });

    test('命中会刷新「最近用过」（get 也算 touch）', () {
      final cache = LruByteCache(maxBytes: 10);
      cache.put('/a', bytes(4));
      cache.put('/b', bytes(4));
      cache.get('/a'); // /a 变成最近用过
      cache.put('/c', bytes(4));
      expect(cache.get('/a'), isNotNull, reason: '/a 刚被读过，不该被淘汰');
      expect(cache.get('/b'), isNull);
    });

    test('同 key 覆盖不重复计数；单条超上限会被自己挤掉', () {
      final cache = LruByteCache(maxBytes: 10);
      cache.put('/a', bytes(4));
      cache.put('/a', bytes(6));
      expect(cache.totalBytes, 6);
      expect(cache.length, 1);

      // 一条就超上限：连它自己一起被淘汰（宁可重下，也别为了缓存炸内存），
      // 顺带把之前那条 6 字节的也挤掉了。
      cache.put('/huge', bytes(32));
      expect(cache.get('/huge'), isNull, reason: '超上限不缓存');
      expect(cache.get('/a'), isNull);
      expect(cache.totalBytes, 0);
    });

    test('clear 清空', () {
      final cache = LruByteCache();
      cache.put('/a', bytes(4));
      cache.clear();
      expect(cache.length, 0);
      expect(cache.totalBytes, 0);
    });
  });
}
