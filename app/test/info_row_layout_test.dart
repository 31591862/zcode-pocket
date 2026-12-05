import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_pocket/core/l10n.dart';
import 'package:zcode_pocket/core/theme.dart';
import 'package:zcode_pocket/state/app_state.dart';
import 'package:zcode_pocket/state/app_state_scope.dart';
import 'package:zcode_pocket/transport/conversation.dart';
import 'package:zcode_pocket/ui/conversation_composer_meta.dart';

/// 信息条（进度条｜数字｜压缩入口｜模式药丸｜计划标记）排布规则回归：
/// 固定件先量本体 → 模式药丸按本体宽度优先占位 → 进度条吃剩余 →
/// 真放不下药丸才让出文字（省略号）。
///
/// 2026-12-05 人工走查发现：旧排布在英文界面把模式药丸与进度条按弹性
/// 对半分，「Ask before changes」被腰斩成「Ask before …」（320dp+1.3 倍
/// 字号实锤；375dp 带压缩入口的常规英文界面同样截断）；且无用量数据时
/// 数字紧贴药丸边框。

Finder _pill() => find.byKey(const ValueKey('mode-switch'));
Finder _plan() => find.byKey(const ValueKey('plan-marker'));
Finder _progress() => find.byType(LinearProgressIndicator);
Finder _compact() => find.byKey(const ValueKey('compact-entry'));
Finder _pillLabel() =>
    find.descendant(of: _pill(), matching: find.byType(RichText));

ConversationState _usageState() => ConversationState()
  ..snapshot = {
    'usage': {
      'contextWindow': {'usedTokens': 5000, 'maxTokens': 200000},
    },
  };

Future<void> _pump(
  WidgetTester tester, {
  required double width,
  double scale = 1,
  ConversationState? state,
  bool plan = false,
}) async {
  tester.view.physicalSize = Size(width * 3, 3000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final hasUsage = state != null;
  await tester.pumpWidget(
    AppStateScope(
      app: AppState(),
      child: MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 1000),
              textScaler: TextScaler.linear(scale),
            ),
            child: InfoRow(
              state: hasUsage ? state : ConversationState(),
              sessionId: hasUsage ? 's-info-row' : null,
              modeLabel: '变更前确认',
              planEnabled: plan,
            ),
          ),
        ),
      ),
    ),
  );
}

/// 药丸文字是否被省略号截断。
bool _truncated(WidgetTester tester) => tester
    .renderObject<RenderParagraph>(_pillLabel().first)
    .didExceedMaxLines;

void main() {
  tearDown(L10n.resetForTest);

  group('信息条：模式药丸优先于进度条', () {
    testWidgets('英文：放得下就显示完整标签，进度条吃剩余', (tester) async {
      L10n.setTestLocale('en-US');
      // 先在极宽屏下量出药丸本体宽度与数字宽度。
      await _pump(tester, width: 1200, state: _usageState());
      expect(find.text('Ask before changes'), findsOneWidget);
      expect(_truncated(tester), isFalse);
      final pillWidth = tester.getSize(_pill()).width;
      final counterWidth = tester.getSize(find.text('5.0k/200k')).width;

      // 行内固定开销：左右边距 24 + 两段间距 12 + 压缩入口 26（压缩入口
      // 紧随数字，不留间距）。
      // 留给「进度条+药丸」的宽度取药丸本体的 1.2 倍——新排布放得下
      // （余 0.2 倍给进度条）；旧排布对半分只有 0.6 倍，必然截断。
      final width = pillWidth * 1.2 + counterWidth + 24 + 12 + 26;
      await _pump(tester, width: width, state: _usageState());

      expect(_truncated(tester), isFalse, reason: '放得下时标签完整');
      expect(
        tester.getSize(_pill()).width,
        moreOrLessEquals(pillWidth, epsilon: 0.5),
      );
      expect(
        tester.getSize(_progress()).width,
        moreOrLessEquals(pillWidth * 0.2, epsilon: 0.5),
        reason: '进度条只吃剩余，不再与药丸对半分',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('英文 320dp+1.3 倍字号：真放不下时药丸让出文字、不溢出',
        (tester) async {
      L10n.setTestLocale('en-US');
      await _pump(tester, width: 320, scale: 1.3, state: _usageState());

      expect(tester.takeException(), isNull);
      final pillRect = tester.getRect(_pill());
      final compactRect = tester.getRect(_compact());
      // 药丸顶到右边距、紧随压缩入口之后；进度条归零。
      expect(pillRect.right, moreOrLessEquals(320 - 12, epsilon: 0.5));
      expect(pillRect.left, moreOrLessEquals(compactRect.right + 6, epsilon: 0.5));
      expect(tester.getSize(_progress()).width, 0);
      // 文字让位后图标仍在（截断的是标签，不是整颗药丸）。
      expect(pillRect.width, greaterThanOrEqualTo(36));
    });

    testWidgets('中文有用量态：排布与改动前逐像素一致', (tester) async {
      L10n.setTestLocale('zh-CN');
      await _pump(tester, width: 375, state: _usageState());

      final progressRect = tester.getRect(_progress());
      final counterRect = tester.getRect(find.text('5.0k/200k'));
      final compactRect = tester.getRect(_compact());
      final pillRect = tester.getRect(_pill());

      // 进度条｜6｜数字｜压缩入口（紧随，图标盒自带留白）｜6｜药丸。
      expect(progressRect.left, 12);
      expect(
        progressRect.right,
        moreOrLessEquals(counterRect.left - 6, epsilon: 0.5),
      );
      expect(
        compactRect.left,
        moreOrLessEquals(counterRect.right, epsilon: 0.5),
      );
      expect(
        pillRect.left,
        moreOrLessEquals(compactRect.right + 6, epsilon: 0.5),
      );
      expect(pillRect.right, moreOrLessEquals(375 - 12, epsilon: 0.5));
      expect(find.text('变更前确认'), findsOneWidget);
      expect(_truncated(tester), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('中文无用量数据：数字与药丸之间留间距（此前紧贴）', (tester) async {
      L10n.setTestLocale('zh-CN');
      await _pump(tester, width: 375);

      final counterRect = tester.getRect(find.text('0/1000k'));
      final pillRect = tester.getRect(_pill());
      expect(
        pillRect.left - counterRect.right,
        moreOrLessEquals(6, epsilon: 0.5),
      );
      expect(_truncated(tester), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('计划标记开启：药丸优先占位后计划标记仍完整可见', (tester) async {
      L10n.setTestLocale('zh-CN');
      await _pump(tester, width: 320, scale: 1.3, state: _usageState(), plan: true);

      expect(tester.takeException(), isNull);
      final pillRect = tester.getRect(_pill());
      final planRect = tester.getRect(_plan());
      expect(planRect.left, moreOrLessEquals(pillRect.right + 6, epsilon: 0.5));
      expect(planRect.right, moreOrLessEquals(320 - 12, epsilon: 0.5));
      expect(_truncated(tester), isFalse, reason: '中文短标签在窄屏仍完整');
    });
  });
}
