// release_check 单测（2026-11-27：本仓发布线独立 + 列表接口读取）：
// - 请求打到本仓（asulada/dsh-Chat）的列表接口，不能指回上游
// - 列表里跳过没有 APK 的条目，pre-release 照收
// - 列表全无 APK 时退回 releases/latest
// - 附件匹配三套命名（host-Chat-v*.apk / dshchat-*_N-android.apk / dsh-Chat-<ver>.apk）
// - 只连 GitHub（不再探 Gitee）；列表与 latest 都失败才抛异常
// - 版本比较 compareVersions 边界；预发布段（`-asulada.N`）照 semver §11 排序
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
    expect(seen.single, contains('asulada/dsh-Chat'));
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

  test('识别 release.yml 新命名（dsh-Chat- 前缀）', () async {
    final client = MockClient((r) async => _json([
          _rel('v2.0.2-asulada.1', [
            _apk('dsh-Chat-2.0.2-asulada.1.apk'),
            _ipa('dshchat-2.0.2-asulada.1_68-ios-unsigned.ipa'),
          ]),
        ]));
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v2.0.2-asulada.1');
    expect(rel.apkName, 'dsh-Chat-2.0.2-asulada.1.apk');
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
      // 列表接口：只有 IPA，没有 APK。
      return _json([_rel('v2.0.0', [_ipa('x-ios-unsigned.ipa')])]);
    });
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v2.0.0');
    expect(rel.apkName, 'dshchat-2.0.0_39-android.apk');
  });

  test('只打 api.github.com，且带 User-Agent（缺 UA 会被 GitHub 403）', () async {
    final seen = <String>[];
    String? ua;
    final client = MockClient((r) async {
      seen.add(r.url.host);
      ua = r.headers['User-Agent'] ?? r.headers['user-agent'];
      return _json([
        _rel('v2.0.0', [_apk('dshchat-2.0.0_39-android.apk')]),
      ]);
    });
    final rel = await fetchLatestRelease(client: client);
    expect(rel.tag, 'v2.0.0');
    expect(seen, everyElement('api.github.com'));
    expect(seen, isNot(contains('gitee.com')));
    expect(ua, isNotNull);
    expect(ua, isNotEmpty);
  });

  test('列表与 latest 都失败就抛异常', () async {
    final client = MockClient((r) async => http.Response('err', 503));
    expect(() => fetchLatestRelease(client: client), throwsException);
  });

  test('compareVersions：三段整数逐位比（相等/更高/更低/补零）', () {
    expect(compareVersions('1.0.14', '1.0.14'), 0);
    expect(compareVersions('1.0.15', '1.0.14'), 1);
    expect(compareVersions('1.0.14', '1.0.15'), -1);
    expect(compareVersions('1.1.0', '1.0.99'), 1);
    expect(compareVersions('2.0.0', '1.9.9'), 1);
    expect(compareVersions('1.0', '1.0.0'), 0);
  });

  test('compareVersions：预发布段照 semver §11 排序', () {
    // 同基线上：asulada.2 > asulada.1，asulada.10 > asulada.9（数字段按数值）
    expect(compareVersions('1.0.38-asulada.2', '1.0.38-asulada.1'), 1);
    expect(compareVersions('1.0.38-asulada.10', '1.0.38-asulada.9'), 1);
    // 预发布 < 同基座的正式版
    expect(compareVersions('1.0.38-asulada.9', '1.0.38'), -1);
    expect(compareVersions('1.0.38', '1.0.38-asulada.9'), 1);
    // 基座大就大，跟后缀无关（上游抬版本后本仓的 asulada.1 也跟着更大）
    expect(compareVersions('1.0.39-asulada.1', '1.0.38'), 1);
    // 前缀全同、段数少的更小
    expect(compareVersions('1.0.38-asulada.1.1', '1.0.38-asulada.1'), 1);
  });

  test('isNewerThan：tag 形态与本机 versionName+versionCode 形态都吃', () {
    expect(isNewerThan('v1.0.38-asulada.2', '1.0.38-asulada.1+40'), isTrue);
    expect(isNewerThan('v1.0.38-asulada.1', '1.0.38-asulada.2+41'), isFalse);
    expect(isNewerThan('v1.0.38-asulada.1', '1.0.38-asulada.1+40'), isFalse);
    // 老装机是 2.0.0 独立版本线、远端回到 1.0.x 上游线：不提示降级
    expect(isNewerThan('v1.0.38-asulada.3', '2.0.0+39'), isFalse);
    // 上游抬线后，本仓的 asulada.1 比旧基座新
    expect(isNewerThan('v1.0.39-asulada.1', '1.0.38-asulada.7+46'), isTrue);
  });

  test('带后缀的 tag，versionParts 只取三段基座（展示用）', () {
    const rel = ReleaseInfo(tag: 'v1.0.38-asulada.2', apkUrl: '', apkName: '');
    expect(rel.versionParts, [1, 0, 38]);
  });
}
