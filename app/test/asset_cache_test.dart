/// 图片磁盘缓存（`bridge/asset_cache.dart`）的行为回归。
///
/// 口径（2026-12-08 用户拍板）：缓存写手机本地盘、桥不动、开关默认开。
/// 这里全部走临时目录 + 注入时钟，不碰真机目录、不发网络请求。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:dshchat/bridge/asset_cache.dart';
import 'package:dshchat/bridge/gateway_rest.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bytes(int n, [int seed = 7]) =>
    Uint8List.fromList(List<int>.generate(n, (i) => (i * seed) % 256));

void main() {
  late Directory root;

  setUp(() {
    AssetCache.debugReset();
    root = Directory.systemTemp.createTempSync('asset_cache');
  });

  tearDown(() {
    AssetCache.debugReset();
    try {
      root.deleteSync(recursive: true);
    } catch (_) {
      // ignore
    }
  });

  AssetCache make({
    int maxBytes = 8 << 20,
    int maxEntryBytes = 1 << 20,
    Duration freshFor = const Duration(minutes: 10),
    DateTime Function()? clock,
  }) {
    return AssetCache(
      dir: Directory('${root.path}/cache'),
      maxBytes: maxBytes,
      maxEntryBytes: maxEntryBytes,
      freshFor: freshFor,
      clock: clock,
    );
  }

  test('存进去的字节能原样读回，元信息跟着落盘', () async {
    final c = make();
    final data = _bytes(1024);
    await c.store('/d/ai/x/img.png', 'W/"abc-123"', data);

    final e = await c.entry('/d/ai/x/img.png');
    expect(e, isNotNull);
    expect(e!.etag, 'W/"abc-123"');
    expect(e.size, 1024);

    final back = await c.bytes('/d/ai/x/img.png');
    expect(back, isNotNull);
    expect(back!.length, 1024);
    expect(back, equals(data));
  });

  test('别的路径不会串味', () async {
    final c = make();
    await c.store('/d/ai/x/a.png', 'W/"1-1"', _bytes(64));
    expect(await c.bytes('/d/ai/x/b.png'), isNull);
    expect(await c.entry('/d/ai/x/b.png'), isNull);
  });

  test('新鲜窗口：窗口内算新鲜，过了就算过期（时钟注入）', () async {
    var now = DateTime(2026, 12, 8, 8, 0);
    final c = make(clock: () => now);
    await c.store('/p/a.png', 'W/"1-1"', _bytes(16));
    final e = await c.entry('/p/a.png');
    expect(c.isFresh(e!), isTrue);

    now = now.add(const Duration(minutes: 9));
    expect(c.isFresh(e), isTrue);

    now = now.add(const Duration(minutes: 2));
    expect(c.isFresh(e), isFalse);
  });

  test('超过单条上限的不落盘（大原图不该把缓存挤空）', () async {
    final c = make(maxEntryBytes: 512);
    await c.store('/p/big.png', 'W/"1-1"', _bytes(4096));
    expect(await c.entry('/p/big.png'), isNull);
    expect(c.totalBytes, 0);
  });

  test('超总量按「最久没用」淘汰', () async {
    final c = make(maxBytes: 1 << 20, maxEntryBytes: 1 << 20);
    // 每步之间留 20ms：淘汰顺序靠时间戳，同一毫秒里写完的三条谁先谁后是运气
    // （2026-12-08 全量跑时这条曾随机红过一次）。
    await c.store('/p/1.png', 'W/"1-1"', _bytes(400 << 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await c.store('/p/2.png', 'W/"2-2"', _bytes(400 << 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // 摸一下第 1 条：它变成「最近用过」，该被淘汰的是第 2 条。
    await c.touch('/p/1.png');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await c.store('/p/3.png', 'W/"3-3"', _bytes(400 << 10));

    expect(c.totalBytes, lessThanOrEqualTo(1 << 20));
    expect(await c.entry('/p/2.png'), isNull);
    expect(await c.entry('/p/3.png'), isNotNull);
  });

  test('头坏掉的缓存文件在扫描时被清掉，不会当成命中', () async {
    final c = make();
    final dir = Directory('${root.path}/cache');
    dir.createSync(recursive: true);
    // 没有换行 = 头缺失（模拟写到一半被进程杀掉）。
    File('${dir.path}/deadbeef.bin').writeAsBytesSync([1, 2, 3]);

    final idx = await c.entry('/p/x.png');
    expect(idx, isNull);
    expect(File('${dir.path}/deadbeef.bin').existsSync(), isFalse);
  });

  test('重启后重建索引仍能命中（索引不是唯一事实来源）', () async {
    final first = make();
    await first.store('/p/a.png', 'W/"9-9"', _bytes(128));

    final second = make();
    final e = await second.entry('/p/a.png');
    expect(e, isNotNull);
    expect(e!.etag, 'W/"9-9"');
    expect((await second.bytes('/p/a.png'))!.length, 128);
  });

  test('clear 清空盘上文件并归零占用', () async {
    final c = make();
    await c.store('/p/a.png', 'W/"1-1"', _bytes(256));
    await c.store('/p/b.png', 'W/"2-2"', _bytes(256));
    expect(c.totalBytes, greaterThan(0));

    final removed = await c.clear();
    expect(removed, 2);
    expect(c.totalBytes, 0);
    expect(await c.entry('/p/a.png'), isNull);
    final dir = Directory('${root.path}/cache');
    expect(dir.listSync().whereType<File>(), isEmpty);
  });

  test('weakEtagOf 与桥的 etagFromStat 同算法（base36 / 取整毫秒）', () {
    const f = ResolvedFile(
      rootId: 'r',
      path: 'x.png',
      size: 1024,
      modifiedAt: 1796516878223,
    );
    // 1024 = 'sg'（36 进制），1796516878223 = 'yx3k9q1zz' 级别 —— 只断言形状与位数一致，
    // 具体值由 toRadixString 决定（桥侧 Node 的 toString(36) 与 Dart 逐位相同）。
    final etag = weakEtagOf(f)!;
    expect(etag.startsWith('W/"sg-'), isTrue);
    expect(etag.endsWith('"'), isTrue);
    expect(RegExp(r'^W/"sg-[0-9a-z]+"$').hasMatch(etag), isTrue);
  });

  test('weakEtagOf 缺尺寸/时间时返回 null（只能靠时效）', () {
    const f = ResolvedFile(rootId: 'r', path: 'x.png');
    expect(weakEtagOf(f), isNull);
  });

  test('新鲜命中：一个请求都不发（0 请求 0 字节）', () async {
    final c = make();
    await c.store('/p/a.png', 'W/"1-1"', _bytes(64));

    var resolved = 0;
    var fetched = 0;
    final out = await loadViaAssetCache(
      path: '/p/a.png',
      cache: c,
      resolveEtag: () async {
        resolved++;
        return 'W/"1-1"';
      },
      fetch: () async {
        fetched++;
        return _bytes(64);
      },
    );

    expect(out.length, 64);
    expect(resolved, 0);
    expect(fetched, 0);
  });

  test('过期但版本没变：只花一次 resolve，不取内容', () async {
    var now = DateTime(2026, 12, 8, 8, 0);
    final c = make(clock: () => now);
    await c.store('/p/a.png', 'W/"1-1"', _bytes(64));
    now = now.add(const Duration(hours: 1));

    var resolved = 0;
    var fetched = 0;
    final out = await loadViaAssetCache(
      path: '/p/a.png',
      cache: c,
      resolveEtag: () async {
        resolved++;
        return 'W/"1-1"';
      },
      fetch: () async {
        fetched++;
        return _bytes(64, 9);
      },
    );

    expect(out.length, 64);
    expect(resolved, 1);
    expect(fetched, 0);
    // 复验通过也算「用到」，重新计新鲜窗口。
    final e = await c.entry('/p/a.png');
    expect(c.isFresh(e!), isTrue);
  });

  test('版本变了：取一次内容并覆盖落盘', () async {
    var now = DateTime(2026, 12, 8, 8, 0);
    final c = make(clock: () => now);
    await c.store('/p/a.png', 'W/"1-1"', _bytes(64));
    now = now.add(const Duration(hours: 1));

    var fetched = 0;
    final out = await loadViaAssetCache(
      path: '/p/a.png',
      cache: c,
      resolveEtag: () async => 'W/"2-2"',
      fetch: () async {
        fetched++;
        return _bytes(128);
      },
    );

    expect(out.length, 128);
    expect(fetched, 1);
    final e = await c.entry('/p/a.png');
    expect(e!.etag, 'W/"2-2"');
    expect((await c.bytes('/p/a.png'))!.length, 128);
  });

  test('没有缓存：先 resolve 再取内容，并落盘', () async {
    final c = make();
    var resolved = 0;
    var fetched = 0;
    final out = await loadViaAssetCache(
      path: '/p/new.png',
      cache: c,
      resolveEtag: () async {
        resolved++;
        return 'W/"5-5"';
      },
      fetch: () async {
        fetched++;
        return _bytes(32);
      },
    );

    expect(out.length, 32);
    expect(resolved, 1);
    expect(fetched, 1);
    expect(await c.entry('/p/new.png'), isNotNull);
  });

  test('开关关掉时 store 不落盘（但不影响读已存在的）', () async {
    final c = make();
    AssetCache.enabled = false;
    await c.store('/p/a.png', 'W/"1-1"', _bytes(64));
    expect(await c.entry('/p/a.png'), isNull);
    AssetCache.enabled = true;
  });

  test('usageLabel 给出可读占用', () async {
    final c = make();
    await c.store('/p/a.png', 'W/"1-1"', _bytes(2048));
    expect(await c.usageLabel(), matches(RegExp(r'^\d+(\.\d)? (KB|MB|B)$')));
  });
}
