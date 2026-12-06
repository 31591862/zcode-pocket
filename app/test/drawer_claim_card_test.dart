import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_pocket/core/theme.dart';
import 'package:zcode_pocket/state/app_state.dart';
import 'package:zcode_pocket/state/app_state_scope.dart';
import 'package:zcode_pocket/state/marketing_catalog.dart';
import 'package:zcode_pocket/ui/drawer_claim_card.dart';

/// fork 自研抽屉领取卡受上游 1.1.0「官方福利功能」总开关约束（与上游
/// 首页领取卡/福利中心同门同判）：关闭态（默认）零卡零查询——连已缓存
/// 的投放也不展示并作废；开启后才出卡，再关闭即清卡。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(MarketingCatalog.instance.clear);

  const seed = MarketingPlan(
    campaignId: 'cmp-drawer',
    planId: 'plan-drawer',
    name: '限时体验套餐 GLM',
    modelName: 'GLM-X',
    grantUnits: 1000000,
    unitType: 'token',
    endsAt: null,
    effectiveAt: null,
  );

  Future<void> pumpCard(WidgetTester tester, AppState app) async {
    await tester.pumpWidget(
      AppStateScope(
        app: app,
        child: MaterialApp(
          theme: buildAppTheme(),
          home: const Scaffold(body: DrawerClaimCard()),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('总开关关闭（默认）：有缓存投放也不出卡，且缓存被作废', (
    tester,
  ) async {
    final app = AppState()..loaded = true;
    addTearDown(app.dispose);
    MarketingCatalog.instance
      ..plan = seed
      ..fetchedAt = DateTime.now();

    await pumpCard(tester, app);

    expect(find.text('领取'), findsNothing);
    expect(MarketingCatalog.instance.plan, isNull);
  });

  testWidgets('总开关开启：缓存投放命中即出卡；再关闭即清卡', (tester) async {
    final app = AppState()..loaded = true;
    addTearDown(app.dispose);
    // 默认存储在测试环境里写盘不返回（上游用例同样不 await）：内存位与
    // 通知在写盘前同步生效。
    app.uiPrefs.setWelfareEnabled(true);
    MarketingCatalog.instance
      ..plan = seed
      ..fetchedAt = DateTime.now();

    await pumpCard(tester, app);
    expect(find.text('领取'), findsOneWidget);

    app.uiPrefs.setWelfareEnabled(false);
    await tester.pump();
    expect(find.text('领取'), findsNothing);
    expect(MarketingCatalog.instance.plan, isNull);
  });
}
