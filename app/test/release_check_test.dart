// release_check 单测（2026-11-27：本仓发布线独立 + 列表接口读取）：
// - 请求打到本仓（asulada/host-Chat）的列表接口，不能指回上游
// - 列表里跳过没有 APK 的条目，pre-release 照收
// - 列表全无 APK 时退回 releases/latest
// - 附件匹配两套历史命名（host-Chat-v*.apk / dshchat-*_N-android.apk）
// - Gitee 失败回退 GitHub；两站都失败抛异常
// - 版本比较 isNewerVersion 边界；后缀版 tag 的解析陷阱
import 'dart:convert';

import 'package:dshchat/bridge/release_check.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json'},
    );

Map<String, Object?> _rel(
  String tag,
  List<Map<String, Object?>> assets, {
  bool prerelease = false,
}) =>
    {
      'tag_name': tag,
      'body': 'notes',
      'prerelease': prerelease,
      'assets': assets,
    };

Map<String, Object?> _apk(
  String name, {
  String url = 'https://example.com/a.apk',
  int size = 1024,
}) =>
    {'name': name, 'browser_download_url': url, 'size': size};

Map<String, Object?> _ipa(String name) =>
    {'name': name, 'browser_download_url': 'https://example.com/a.ipa'};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('请求打到本仓的列表接口（仓名不能指回上游）', () async {
    final seen = <String>[];
    final client = MockClient((r) async {
      seen.add(r.url.toString());
      return _json([
        _rel('v2.0.0', [_apk('dshchat-2.0.0_39-android.apk')]),
      ]);
    });
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v2.0.0');
    expect(seen, hasLength(1));
    expect(seen.single, contains('asulada/host-Chat'));
    expect(seen.single, contains('releases?per_page=5'));
    expect(seen.single, isNot(contains('westanke')));
  });

  test('识别 sync-gitee-release.sh 命名（dshchat- 前缀）', () async {
    final client = MockClient((r) async => _json([
          _rel('v2.0.0', [
            _apk('dshchat-2.0.0_39-android.apk', size: 27053056),
          ]),
        ]));
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v2.0.0');
    expect(rel.versionParts, [2, 0, 0]);
    expect(rel.apkName, 'dshchat-2.0.0_39-android.apk');
    expect(rel.size, 27053056);
  });

  test('仍识别 release.sh 旧命名（host-Chat- 前缀）', () async {
    final client = MockClient((r) async => _json([
          _rel('v1.0.13', [_apk('host-Chat-v1.0.13.apk')]),
        ]));
    expect(
      (await fetchLatestRelease(client: client)).apkName,
      'host-Chat-v1.0.13.apk',
    );
  });

  test('列表里跳过没有 APK 的条目，pre-release 照收', () async {
    final client = MockClient((r) async => _json([
          // 最新一版只有未签名 IPA（iOS 那条），不该被当成可升级目标。
          _rel('v2.0.1', [_ipa('dshchat-2.0.1_40-ios-unsigned.ipa')]),
          _rel(
            'v2.0.0',
            [_apk('dshchat-2.0.0_39-android.apk')],
            prerelease: true,
          ),
        ]));
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v2.0.0');
    expect(rel.versionParts, [2, 0, 0]);
  });

  test('列表全无 APK 时退回 releases/latest', () async {
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/releases/latest')) {
        return _json(_rel('v2.0.0', [_apk('dshchat-2.0.0_39-android.apk')]));
      }
      // 列表接口：两站都只有 IPA。
      return _json([_rel('v2.0.0', [_ipa('x-ios-unsigned.ipa')])]);
    });
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v2.0.0');
    expect(rel.apkName, 'dshchat-2.0.0_39-android.apk');
  });

  test('Gitee 挂了回退 GitHub 列表', () async {
    final client = MockClient((r) async {
      if (r.url.host.endsWith('gitee.com')) {
        return http.Response('gateway timeout', 504);
      }
      return _json([
        _rel('v2.0.0', [_apk('dshchat-2.0.0_39-android.apk')]),
      ]);
    });
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v2.0.0');
  });

  test('两站都失败抛异常', () async {
    final client = MockClient((r) async => http.Response('err', 503));
    expect(() => fetchLatestRelease(client: client), throwsException);
  });

  test('isNewerVersion 逐位比较：相等/更高/更低/补零', () {
    expect(isNewerVersion([1, 0, 14], [1, 0, 14]), isFalse);
    expect(isNewerVersion([1, 0, 15], [1, 0, 14]), isTrue);
    expect(isNewerVersion([1, 0, 14], [1, 0, 15]), isFalse);
    expect(isNewerVersion([1, 1, 0], [1, 0, 99]), isTrue);
    expect(isNewerVersion([2, 0, 0], [1, 9, 9]), isTrue);
    expect(isNewerVersion([2, 0, 0], [2, 0, 0]), isFalse);
  });

  test('后缀版 tag 会被解析成与前一段并列（所以别用 -ohos 后缀）', () {
    const rel = ReleaseInfo(
      tag: 'v2.0.0-ohos.1',
      apkUrl: '',
      apkName: '',
    );
    expect(rel.versionParts, [2, 0, 0]);
    expect(isNewerVersion(rel.versionParts, [2, 0, 0]), isFalse);
  });
}
