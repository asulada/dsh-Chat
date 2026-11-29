/// 合规正文页：隐私政策 / 用户协议 / 投诉与举报。
///
/// 只做「把 legal_docs.dart 的文本按设置页风格显示」，不承载业务逻辑。
/// 入口有三处：首次启动同意页、设置 → 帮助与合规、协议里的交叉引用。
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/tokens.dart';
import 'legal_docs.dart';
import 'window_class.dart';

/// 文档种类：决定标题与正文。
enum LegalDocKind { privacy, agreement, report }

class LegalPage extends StatelessWidget {
  const LegalPage({super.key, required this.kind, required this.colors});

  final LegalDocKind kind;
  final DsColors colors;

  String get _title => switch (kind) {
        LegalDocKind.privacy => '隐私政策',
        LegalDocKind.agreement => '用户协议',
        LegalDocKind.report => '投诉与举报',
      };

  String get _body => switch (kind) {
        LegalDocKind.privacy => kPrivacyPolicy,
        LegalDocKind.agreement => kUserAgreement,
        LegalDocKind.report => kReportGuide,
      };

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Scaffold(
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: c.bgBase,
        elevation: 0,
        title: Text(
          _title,
          style: DsTypography.pageTitle.copyWith(color: c.labelPrimary),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpacing.settingsPadH,
            vertical: DsSpacing.settingsPadV,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: readableColumnWidth(MediaQuery.sizeOf(context).width),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SelectableText(
                    _body,
                    style: DsTypography.small.copyWith(
                      color: c.labelPrimary,
                      height: 1.7,
                    ),
                  ),
                  if (kind == LegalDocKind.report) ...[
                    const SizedBox(height: 20),
                    _openIssuesButton(context, c),
                  ],
                  const SizedBox(height: 28),
                  Text(
                    '版本 $kLegalVersion',
                    style: DsTypography.caption.copyWith(
                      color: c.labelTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 举报页给一个「在浏览器打开受理页」的按钮：审核员/用户不用手抄链接。
  Widget _openIssuesButton(BuildContext context, DsColors c) {
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        onPressed: () async {
          final ok = await launchUrl(
            Uri.parse(kIssuesUrl),
            mode: LaunchMode.externalApplication,
          );
          if (ok || !context.mounted) return;
          // 打不开浏览器时退回剪贴板，链接仍可复制。
          await Clipboard.setData(const ClipboardData(text: kIssuesUrl));
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已复制举报地址，请用浏览器打开')),
          );
        },
        icon: Icon(Icons.open_in_new, size: 18, color: c.brand),
        label: Text(
          '打开举报受理页',
          style: DsTypography.small.copyWith(color: c.brand),
        ),
      ),
    );
  }
}
