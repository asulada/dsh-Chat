/// 抽屉分组折叠的单测（2026-12-02）：一个项目会话太多时，默认只露三条。
///
/// 只测纯函数——折叠状态本身是 `DrawerOrgBody` 的 State，要 widget 测，
/// 这里保证「什么时候折、折完露几条」两条口径不漂。
library;

import 'package:dshchat/design/tokens.dart';
import 'package:dshchat/ui/drawer_org.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('默认只露三条（token 口径）', () {
    expect(DsSpacing.drawerGroupCollapsedRows, 3);
  });

  test('刚好等于上限不折，多一条才折', () {
    expect(groupNeedsCollapse(3, limit: 3), isFalse);
    expect(groupNeedsCollapse(4, limit: 3), isTrue);
    expect(groupNeedsCollapse(0, limit: 3), isFalse);
  });

  test('折叠后露 limit 条，展开后全露，不足上限时折叠态也全露', () {
    expect(visibleGroupRows(10, expanded: false, limit: 3), 3);
    expect(visibleGroupRows(10, expanded: true, limit: 3), 10);
    expect(visibleGroupRows(2, expanded: false, limit: 3), 2);
  });
}
