/// 下载管理页（ui/download_manager_page.dart）回归，2026-12-31。
///
/// 用临时目录预置「已暂停（有 .part）」和「已完成（整包）」两条记录，
/// 验证页面列任务、改状态行、给对应操作按钮；未连接时点「继续」给出提示。
library;

import 'dart:convert';
import 'dart:io';

import 'package:dshchat/bridge/download_center.dart';
import 'package:dshchat/bridge/large_file_download.dart';
import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/download_manager_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('dsh_dl_page_'));
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> seed(
    String rootId,
    String display,
    String mime, {
    required int expected,
    required int bytesOnDisk,
    required bool done,
  }) async {
    final downloads = Directory('${dir.path}/downloads')
      ..createSync(recursive: true);
    final id = largeFileTargetName(rootId, display);
    if (done) {
      File('${downloads.path}/$id')
          .writeAsBytesSync(List<int>.filled(bytesOnDisk, 1));
    } else {
      File('${downloads.path}/$id.part')
          .writeAsBytesSync(List<int>.filled(bytesOnDisk, 1));
    }
    File('${downloads.path}/$id.meta.json').writeAsStringSync(
      jsonEncode(<String, Object?>{
        'rootId': rootId,
        'wirePath': 'out/$display',
        'name': display,
        'mime': mime,
        'expectedBytes': expected,
        'createdAt': 1,
        'updatedAt': 2,
        'receivedBytes': bytesOnDisk,
        'totalBytes': expected,
        'status': done ? 'done' : 'running',
        'error': null,
      }),
    );
  }

  testWidgets('空态：没有任务时给说明', (tester) async {
    final center = DownloadCenter(rootDir: dir);
    await tester.runAsync(() => center.ensureLoaded());
    await tester.pumpWidget(
      MaterialApp(
        home: DownloadManagerPage(
          colors: const DsColors(false),
          gateway: null,
          center: center,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('下载管理'), findsOneWidget);
    expect(find.text('还没有大文件下载任务'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow), findsNothing);
  });

  testWidgets('列出已暂停与已完成任务，按钮与状态行对应', (tester) async {
    await seed(
      'root-1',
      'movie.mp4',
      'video/mp4',
      expected: 1000,
      bytesOnDisk: 400,
      done: false,
    );
    await seed(
      'root-2',
      'report.pdf',
      'application/pdf',
      expected: 2048,
      bytesOnDisk: 2048,
      done: true,
    );
    final center = DownloadCenter(rootDir: dir);
    await tester.runAsync(() => center.ensureLoaded());
    await tester.pumpWidget(
      MaterialApp(
        home: DownloadManagerPage(
          colors: const DsColors(false),
          gateway: null,
          center: center,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('movie.mp4'), findsOneWidget);
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.text('已暂停 · 已下载 400 B / 1000 B'), findsOneWidget);
    expect(find.text('已完成 · 2 KB'), findsOneWidget);
    // 已暂停：继续 + 删除；已完成：打开 + 分享 + 删除；运行中才有暂停。
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    expect(find.byIcon(Icons.pause), findsNothing);
    expect(find.byIcon(Icons.open_in_new), findsOneWidget);
    expect(find.byIcon(Icons.share_outlined), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
    expect(find.text('清除已完成'), findsOneWidget);

    // 未连接网关时点「继续」：只提示，不改任务状态。
    await tester.tap(find.byIcon(Icons.play_arrow));
    await tester.pump();
    expect(find.text('未连接，暂时不能继续下载'), findsOneWidget);
    expect(center.byId(largeFileTargetName('root-1', 'movie.mp4'))!.status,
        DownloadStatus.paused);
  });
}
