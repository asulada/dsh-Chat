import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:dshchat/bridge/asset_cache.dart';
import 'package:dshchat/bridge/gateway_rest.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory('build/test_asset_cache');
    if (root.existsSync()) root.deleteSync(recursive: true);
    root.createSync(recursive: true);
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  AssetCache make({int maxBytes = 1024, int maxEntryBytes = 512}) =>
      AssetCache(
        dir: root,
        maxBytes: maxBytes,
        maxEntryBytes: maxEntryBytes,
      );

  test('store 后可 fresh 读回，原子落盘不留 .tmp', () async {
    final cache = make();
    final bytes = Uint8List.fromList(utf8.encode('hello 缓存'));
    await cache.store('/w/a.md', bytes);
    expect(cache.cachedBytes('/w/a.md'), bytes);
    expect(cache.entryCount, 1);
    expect(cache.usageBytes, bytes.length);
    final leftovers = root
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.tmp'))
        .toList();
    expect(leftovers, isEmpty);
  });

  test('重复 store 覆盖同一 key，不重复占空间', () async {
    final cache = make();
    await cache.store('/w/a.md', Uint8List.fromList([1, 2, 3]));
    await cache.store('/w/a.md', Uint8List.fromList([4, 5]));
    expect(cache.entryCount, 1);
    expect(cache.cachedBytes('/w/a.md'), [4, 5]);
  });

  test('超单条上限不落盘', () async {
    final cache = make(maxEntryBytes: 2);
    await cache.store('/w/big', Uint8List.fromList([1, 2, 3]));
    expect(cache.entryCount, 0);
  });

  test('总容量淘汰最旧条目', () async {
    final cache = AssetCache(dir: root, maxBytes: 6, maxEntryBytes: 6);
    await cache.store('a', Uint8List.fromList([1, 2, 3]));
    await cache.store('b', Uint8List.fromList([4, 5, 6]));
    await cache.store('c', Uint8List.fromList([7, 8, 9]));
    expect(cache.usageBytes <= 6, isTrue);
    expect(cache.cachedBytes('a'), isNull); // a 最旧被淘汰
    expect(cache.cachedBytes('c'), isNotNull);
  });

  test('loadImmutable：首次取字节并落盘，第二次不再调 fetch', () async {
    final cache = make();
    var calls = 0;
    final key = 'chat:sha256:abc';
    final first = await cache.loadImmutable(key, () async {
      calls++;
      return Uint8List.fromList([9, 8, 7]);
    });
    expect(first, [9, 8, 7]);
    expect(calls, 1);
    // 用一个新实例读同一目录，模拟进程重启：仍能命中、不再 fetch。
    final reopened = AssetCache(dir: root, maxBytes: 1024, maxEntryBytes: 512);
    final second = await reopened.loadImmutable(key, () async {
      calls++;
      return Uint8List.fromList([1]);
    });
    expect(second, [9, 8, 7]);
    expect(calls, 1);
    expect(reopened.entryCount, 1);
  });

  test('loadImmutable：关闭缓存时不落盘，直接取字节', () async {
    final cache = make();
    AssetCache.enabled = false;
    try {
      final bytes = await cache.loadImmutable(
        'chat:x',
        () async => Uint8List.fromList([5]),
      );
      expect(bytes, [5]);
      expect(cache.entryCount, 0);
    } finally {
      AssetCache.enabled = true;
    }
  });

  test('清缓存后读不到、占用归零', () async {
    final cache = make();
    await cache.store('/w/a.md', Uint8List.fromList([1]));
    expect(await cache.clear(), 1);
    expect(cache.cachedBytes('/w/a.md'), isNull);
    expect(cache.usageBytes, 0);
    expect(cache.entryCount, 0);
  });

  test('坏头文件被当作未命中并跳过', () async {
    final cache = make();
    await cache.store('/w/a.md', Uint8List.fromList([1]));
    final file = root.listSync().whereType<File>().single;
    file.writeAsStringSync('not-json\nxx');
    expect(cache.cachedBytes('/w/a.md'), isNull);
    expect(cache.usageBytes, 0);
  });

  test('weakEtagOf 由 size + mtime 组成', () {
    expect(
      weakEtagOf(const ResolvedFile(rootId: 'r', path: 'a.md')),
      'W/"0-0"', // 缺 size/mtime 退 0：缓存比较仍可用
    );
    final etag = weakEtagOf(
      const ResolvedFile(
        rootId: 'r',
        path: 'a.md',
        size: 1024,
        modifiedAt: 1700000000000,
      ),
    );
    expect(etag, startsWith('W/"sg-')); // base36(1024)
    expect(
      etag,
      weakEtagOf(
        const ResolvedFile(
          rootId: 'r',
          path: 'a.md',
          size: 1024,
          modifiedAt: 1700000000000,
        ),
      ),
    );
  });

  test('formatBytes', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(48 << 20), '48 MB');
  });
}
