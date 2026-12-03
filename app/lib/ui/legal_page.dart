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
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        _linkButton(
                          context,
                          c,
                          label: '打开举报受理页',
                          icon: Icons.open_in_new,
                          uri: kIssuesUrl,
                        ),
                        _linkButton(
                          context,
                          c,
                          label: '发送举报邮件',
                          icon: Icons.mail_outline,
                          uri: _reportMailUri(),
                        ),
                      ],
                    ),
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

  /// mailto 里的中文主题要让 Uri 自己编码，手拼字符串可能带非法字符。
  static String _reportMailUri() =>
      Uri(
        scheme: 'mailto',
        path: kContactEmail,
        queryParameters: const {'subject': '举报'},
      ).toString();

  /// 举报页的直达按钮：审核员/用户不用手抄链接；打不开就退回剪贴板。
  Widget _linkButton(
    BuildContext context,
    DsColors c, {
    required String label,
    required IconData icon,
    required String uri,
  }) {
    return OutlinedButton.icon(
      onPressed: () async {
        final ok = await launchUrl(
          Uri.parse(uri),
          mode: LaunchMode.externalApplication,
        );
        if (ok || !context.mounted) return;
        await Clipboard.setData(ClipboardData(text: uri));
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已复制地址，请用浏览器或邮件应用打开')),
        );
      },
      icon: Icon(icon, size: 18, color: c.brand),
      label: Text(
        label,
        style: DsTypography.small.copyWith(color: c.brand),
      ),
    );
  }
}
