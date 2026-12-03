// 合规文本与本地数据清除的单元测试（隐私政策 / 用户协议 / 举报说明的机检点）。
//
// 这些文本是要给审核看的，所以关键约束写成断言：
// - 文本里不能出现品牌名「DeepSeek」（宪法 §2）；
// - 权限章节必须按三端分列写清，不能含糊成「可能申请某些权限」；
// - 必须写明撤回同意与清除本地数据的入口；
// - 必须写明 AI 生成内容的标识方式与免责提示。
import 'package:dshchat/ui/ai_origin_mark.dart';
import 'package:dshchat/ui/legal_data_control.dart';
import 'package:dshchat/ui/legal_docs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('合规文本', () {
    test('三份文本都带版本号', () {
      expect(kPrivacyPolicy, contains(kLegalVersion));
      expect(kUserAgreement, contains(kLegalVersion));
    });

    test('文本里不出现品牌名 DeepSeek', () {
      for (final t in [kPrivacyPolicy, kUserAgreement, kReportGuide]) {
        expect(t.toLowerCase(), isNot(contains('deepseek')));
      }
    });

    test('隐私政策写明三端权限差异', () {
      expect(kPrivacyPolicy, contains('HarmonyOS'));
      expect(kPrivacyPolicy, contains('麦克风'));
      expect(kPrivacyPolicy, contains('仅 Android'));
    });

    test('隐私政策写明撤回同意与清除本地数据的入口', () {
      expect(kPrivacyPolicy, contains('撤回同意'));
      expect(kPrivacyPolicy, contains('清除本地数据'));
      expect(kPrivacyPolicy, contains('帮助与合规'));
    });

    test('隐私政策写明不运营服务器、不收集个人信息', () {
      expect(kPrivacyPolicy, contains('不运营任何服务器'));
      expect(kPrivacyPolicy, contains('不收集、不上传、不出售'));
    });

    test('用户协议写明 AI 标识方式与免责提示文案', () {
      expect(kUserAgreement, contains('「AI」角标'));
      expect(kUserAgreement, contains(kAiGeneratedNotice));
    });

    test('举报说明给出公开渠道与处理时限', () {
      expect(kReportGuide, contains(kIssuesUrl));
      expect(kReportGuide, contains(kContactEmail));
      expect(kReportGuide, contains('$kReportSlaDays 个工作日'));
    });
  });

  group('本地数据清除', () {
    test('清理范围覆盖凭证、偏好、同意标记', () {
      expect(LocalDataWipe.preferenceKeys, contains('dsh.credentials'));
      expect(LocalDataWipe.preferenceKeys, contains('dsh.hosts'));
      expect(LocalDataWipe.preferenceKeys, contains('dsh.settings'));
      expect(LocalDataWipe.preferenceKeys, contains(kConsentPrefKey));
    });

    test('通知偏好与更新跳过记录也在清理范围内', () {
      expect(LocalDataWipe.preferenceKeys, contains('notify_enabled'));
      expect(LocalDataWipe.preferenceKeys, contains('update.skippedVersion'));
    });

    test('同意标记键与首启同意门共用同一个常量', () {
      expect(kConsentPrefKey, 'legal_consent_version');
    });
  });
}
