import 'dart:convert';

import 'package:dshchat/bridge/release_notes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('compare 接口的提交标题被解析成变更条目', () async {
    final body = jsonEncode({
      'commits': [
        {
          'commit': {
            'message': 'feat(ui): 粘性收起条\n\n正文说明',
          },
        },
        {
          'commit': {
            'message': 'fix(ui): 免责提示贴底',
          },
        },
      ],
    });
    final client = MockClient((req) async {
      expect(req.url.path, contains('/compare/'));
      return http.Response.bytes(utf8.encode(body), 200);
    });
    final changes = await fetchReleaseChanges(
      'v1.0.42',
      fromTag: 'v1.0.41',
      client: client,
    );
    expect(changes, ['feat(ui): 粘性收起条', 'fix(ui): 免责提示贴底']);
  });

  test('重复标题只保留一条', () async {
    final body = jsonEncode({
      'commits': [
        {
          'commit': {
            'message': 'feat(ui): 粘性收起条',
          },
        },
        {
          'commit': {
            'message': 'feat(ui): 粘性收起条',
          },
        },
      ],
    });
    final client = MockClient((req) async => http.Response.bytes(utf8.encode(body), 200));
    final changes = await fetchReleaseChanges(
      'v1.0.42',
      fromTag: 'v1.0.41',
      client: client,
    );
    expect(changes, ['feat(ui): 粘性收起条']);
  });

  test('取不到变更时返回空列表而不是抛错', () async {
    final client = MockClient((req) async => http.Response('nope', 500));
    final changes = await fetchReleaseChanges(
      'v1.0.42',
      fromTag: 'v1.0.41',
      client: client,
    );
    expect(changes, isEmpty);
  });

  test('自动找基线：fork tag 的 -asulada.N 后缀也按 semver 比', () async {
    final releases = jsonEncode([
      {'tag_name': 'v1.0.46-asulada.3'},
      {'tag_name': 'v1.0.46-asulada.10'},
      {'tag_name': 'v1.0.46-asulada.2'},
      {'tag_name': 'v1.0.45-asulada.1'},
    ]);
    final compare = jsonEncode({
      'commits': [
        {
          'commit': {'message': 'fix(ui): 钉住卡让位'},
        },
      ],
    });
    final seen = <String>[];
    final client = MockClient((req) async {
      seen.add(req.url.path);
      if (req.url.path.endsWith('/releases')) {
        return http.Response.bytes(utf8.encode(releases), 200);
      }
      expect(req.url.path, contains('/compare/v1.0.46-asulada.3...v1.0.46-asulada.10'));
      return http.Response.bytes(utf8.encode(compare), 200);
    });
    final changes = await fetchReleaseChanges(
      'v1.0.46-asulada.10',
      client: client,
    );
    expect(seen.first, endsWith('/releases'));
    expect(changes, ['fix(ui): 钉住卡让位']);
  });
}
