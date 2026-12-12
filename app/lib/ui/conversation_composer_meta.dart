import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import '../core/conversation_status_projection.dart';
import '../core/localized_text.dart';
import '../core/l10n.dart';
import '../core/official_account_quota.dart' show extractStartPlanWindows;
import '../core/payload_guard.dart';
import '../core/theme.dart';
import '../core/usage_format.dart';
import '../transport/conversation.dart';
import 'coding_plan_reset.dart';
import 'conversation_composer.dart';
import 'conversation_status_capsules.dart';

class ContextDetailsCard extends StatelessWidget {
  final ConversationState state;
  final Map<String, dynamic>? entitlement;
  final bool entitlementLoading;
  final Map<String, dynamic>? resetStatus;
  final Future<void> Function(String resetType)? onUseReset;

  /// 核销请求在飞：入口按钮禁用并转圈——核销不可撤回，在飞期间再点
  /// 一次确认会带新幂等键多扣一张机会。
  final bool resetUseInFlight;
  final List<Map>? cachedBreakdown;

  /// 压缩上下文动作（compact-command-1：官方 contextUsage 压缩按钮
  /// 对位——空载荷 compact 命令）；null=不显示。
  final VoidCallback? onCompact;

  /// ① 上下文组成下钻（早前批次）：null=无 sessionId 不显示入口。
  final VoidCallback? onDrillDown;

  /// 当前模型所在套餐的档位（官方 provider id 口径）：`start-plan` 按 Start
  /// Plan 的余额桶画「今日余额」，其余按 Coding Plan 四档画「剩余额度」。
  /// null＝当前模型不在套餐 provider 上（自定义 API）：额度拿不到时不出声。
  final String? planKind;

  /// 额度快照拉取失败（页面按退避自动重试）：拿不到额度时据此给一句原因。
  final bool entitlementFailed;
  const ContextDetailsCard({
    required this.state,
    this.entitlement,
    this.entitlementLoading = false,
    this.planKind,
    this.entitlementFailed = false,
    this.resetStatus,
    this.onUseReset,
    this.resetUseInFlight = false,
    this.cachedBreakdown,
    this.onCompact,
    this.onDrillDown,
  });

  /// 来源圆点取色序（官方 7 类；与 _sourceLabels 键一致——确定性映射，
  /// 跨重启稳定；批3 修 hashCode 换色 bug 引入）。
  static const _sourceLabelsOrder = <String>[
    'messages',
    'system_prompt',
    'meta_user_context',
    'skills',
    'tool_prompt',
    'system_tool_schemas',
    'mcp_tool_schemas',
  ];

  static const _sourceLabels = <String, String>{
    'messages': '消息',
    'system_prompt': '系统提示词',
    'meta_user_context': '其他',
    'skills': '技能',
    'tool_prompt': '工具提示词',
    'system_tool_schemas': '系统工具',
    'mcp_tool_schemas': 'MCP 工具',
  };

  @override
  Widget build(BuildContext context) {
    final usage = state.usage;
    final cw = usage?['contextWindow'];
    // 数字守卫（usedTokens 缺失而 maxTokens>0 时
    // used! 崩 build；String 形态漂移同炸——统一走 payload_guard 兜底）。
    final used = numOf(cw is Map ? cw['usedTokens'] : null) ?? 0;
    final max = numOf(cw is Map ? cw['maxTokens'] : null) ?? 0;
    final ratio = max > 0 ? (used / max).clamp(0.0, 1.0) : 0.0;
    final warn = ratio > 0.85;
    final cache = cw is Map ? cw['cache'] : null;
    final hitRate = cache is Map
        ? cache['hitRate'] ?? cache['latestHitRate']
        : null;
    final breakdown = cw is Map ? cw['breakdown'] : null;
    final liveItems = breakdown is List && breakdown.isNotEmpty
        ? breakdown.whereType<Map>().toList()
        : const <Map>[];
    // conflation 缺发时回退上次数据（用户拍板「一直展示」）
    final stale = liveItems.isEmpty && (cachedBreakdown?.isNotEmpty ?? false);
    final items = stale ? cachedBreakdown! : liveItems;
    final totalChars = items.fold<int>(
      0,
      (sum, it) => sum + intOrZero(it['chars']),
    );

    final quota = entitlement?['quota'];
    final limits = quota is Map ? listOf(quota['limits']) : null;
    final mcpAggregate = () {
      final mcp = entitlement?['mcpQuota'];
      return mcp is Map ? mcp['aggregate'] : null;
    }();
    // 2026-12-06 对齐官方悬停卡四档：补上此前漏画的**每周**档；工具调用取
    // 每月那条；进度条配色跟官方走（5 小时 chart-1、每周 chart-2、工具
    // chart-3、MCP chart-5；用量页与速览同日统一到同一档）。数值与重置时间
    // 也按官方：数值用前景色（此前染成分类色——浅色橙 ≈3.0:1、紫 ≈3.3:1，
    // 深色紫 ≈3.0:1，不达正文门槛），重置时间小一号次级色（与数值同色同重时
    // 会被读成当前时间）。重置时间只跟在带时间意义的档位后面、裸时间不带
    // 「重置」前缀（桌面同款）；工具/MCP 的时间留用量页（用户拍板维持）。
    // Start Plan 则按模型分组的余额桶画「今日余额」——此前只认 Coding Plan
    // 的档位，Start Plan 会话整段额度从不出现。
    final series = context.charts.series;
    final fiveHour = findQuotaLimit(
      limits,
      tokenKind: true,
      unit: 3,
      number: 5,
    );
    final weekly = findQuotaLimit(limits, tokenKind: true, unit: 6);
    final toolLimit = monthlyToolQuotaLimit(limits);
    // 重置时间跟在名称后面：当日只给时分，非当日给日期＋时分（2026-12-07
    // 用户真机验收拍板显示到几点几分；此前非当日只给日期）。
    String resetTextOf(Map<String, dynamic>? limit) =>
        formatResetTime(limit?['nextResetTime']);
    final quotaRows = planKind == 'start-plan'
        ? [
            for (final w in extractStartPlanWindows(entitlement))
              (
                label: w.label,
                percent: w.remainingPercent,
                resetText: w.resetText,
                color: context.colors.success,
              ),
          ]
        : <({String label, double? percent, String resetText,
              Color color,
            })>[
            if (fiveHour != null)
              (
                label: '5 小时',
                percent: quotaRemainingOrNull(fiveHour),
                resetText: resetTextOf(fiveHour),
                color: series[0],
              ),
            if (weekly != null)
              (
                label: '每周',
                percent: quotaRemainingOrNull(weekly),
                resetText: resetTextOf(weekly),
                color: series[1],
              ),
            if (toolLimit != null)
              (
                label: '工具调用',
                percent: quotaRemainingOrNull(toolLimit),
                resetText: '',
                color: series[2],
              ),
            if (mcpAggregate is Map)
              (
                label: 'ZCode MCP',
                percent: quotaRemainingOrNull(
                  mcpAggregate.cast<String, dynamic>(),
                ),
                resetText: '',
                color: series[4],
              ),
          ];
    // 套餐额度拿不到时说一句原因（官方 unavailableMessage 四档）；当前
    // 模型不在套餐 provider 上时没有「套餐额度」可言，不出声。
    final reason = '${entitlement?['unavailableReason'] ?? ''}'.trim();
    final String? quotaHint =
        planKind == null || entitlementLoading || quotaRows.isNotEmpty
        ? null
        : reason.isNotEmpty
        ? planQuotaUnavailableHint(reason)
        : (entitlementFailed ? tr('额度获取失败，稍后自动重试') : null);
    // 重置机会（官方 getCodingPlanResetStatus；FIVE_HOUR 与徽标展示对齐）。
    // 只计未过期的：卡片没有周期刷新，机会到期后不得继续显示为可用。
    final resetAvail = usableResetCountIn(resetStatus, 'FIVE_HOUR', DateTime.now());

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.colors.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
          border: Border.all(color: context.colors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 上下文容量
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '上下文容量',
                    style: TextStyle(
                      fontSize: AppType.uiSm,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${tr(formatTokens(used))}/${tr(formatTokens(max))}'
                  '${L10n.resolvedLocale == 'en-US' ? ' (' : '（'}'
                  '${(ratio * 100).toStringAsFixed(0)}%'
                  '${L10n.resolvedLocale == 'en-US' ? ')' : '）'}',
                  style: TextStyle(
                    fontSize: AppType.uiSm,
                    color: warn
                        ? context.colors.warning
                        : context.colors.foreground,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 5,
                backgroundColor: context.colors.sidebar,
                valueColor: AlwaysStoppedAnimation(
                  warn ? context.colors.warning : context.colors.linkBlue,
                ),
              ),
            ),
            // 压缩上下文动作（compact-command-1：官方 contextUsage 压缩
            // 按钮对位；进度反馈=时间线「正在压缩上下文」标记行）。
            // 2026-11-22 用户：胶囊形态保留（当时排障只回滚了口径，
            // 把胶囊一起丢了）——全宽品牌色胶囊（主题黑，用户拍板）、
            // 白字+图标，高 40。
            if (onCompact != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const ValueKey('compact-context'),
                  onPressed: onCompact,
                  icon: const Icon(Icons.compress, size: 18),
                  label: Text(tr('压缩上下文')),
                  style: FilledButton.styleFrom(
                    shape: const StadiumBorder(),
                    minimumSize: const Size.fromHeight(40),
                    textStyle: const TextStyle(
                      fontSize: AppType.uiBase,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
            // 用量构成
            if (items.isNotEmpty && totalChars > 0) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      stale ? tr('上下文来源（上次）') : tr('上下文来源'),
                      style: const TextStyle(
                        fontSize: AppType.uiSm,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  // ① 上下文组成下钻入口：7 粗类 → 11 细类逐项页面。
                  if (onDrillDown != null)
                    GestureDetector(
                      key: const ValueKey('ctxcomp-entry'),
                      onTap: onDrillDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            tr('组成明细'),
                            style: TextStyle(
                              fontSize: AppType.uiXs,
                              color: context.colors.linkBlue,
                            ),
                          ),
                          Icon(
                            Icons.chevron_right,
                            size: 13,
                            color: context.colors.linkBlue,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              // 按官方 BREAKDOWN_SOURCE_ORDER 排序后按占比渲染
              for (final it
                  in [...items]..sort(
                    (a, b) => (numOf(b['chars']) ?? 0).compareTo(
                      numOf(a['chars']) ?? 0,
                    ),
                  ))
                Builder(
                  builder: (_) {
                    final source = '${it['source']}';
                    final chars = intOrZero(it['chars']);
                    final pct = (chars / totalChars * 100);
                    // 批3 附带上报修复：原 source.hashCode 取色违反
                    // token 契约（String hashCode 进程随机种子——重启后同
                    // 一来源换色，6.5-1 同失效类）。改按官方 7 类 label 固定
                    // 序号索引，跨重启稳定；未知来源回落 source 长度取模。
                    final known = _sourceLabelsOrder.indexOf(source);
                    final idx = known >= 0
                        ? known
                        : source.length % context.charts.sourceColors.length;
                    final color = context.charts.sourceColors[idx];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _sourceLabels[source] ?? source,
                              style: const TextStyle(fontSize: AppType.uiSm),
                            ),
                          ),
                          Text(
                            '${pct >= 10 ? pct.toStringAsFixed(0) : pct.toStringAsFixed(1)}%'
                            ' · ${formatTokens(chars)}',
                            style: TextStyle(
                              fontSize: AppType.uiSm,
                              color: context.colors.foregroundSubtle,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],

            // 缓存命中率
            if (hitRate is num && hitRate > 0) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '缓存命中率',
                      style: TextStyle(fontSize: AppType.uiSm),
                    ),
                  ),
                  Text(
                    '${(hitRate > 1 ? hitRate : hitRate * 100).toStringAsFixed(1)}%',
                    style: TextStyle(
                      fontSize: AppType.uiSm,
                      color: context.colors.foreground,
                    ),
                  ),
                ],
              ),
            ],
            // 剩余额度（entitlement）：Coding Plan 四档／Start Plan 余额桶
            if (quotaRows.isNotEmpty || quotaHint != null) ...[
              const SizedBox(height: 12),
              Text(
                planKind == 'start-plan' ? tr('今日余额') : tr('剩余额度'),
                style: const TextStyle(
                  fontSize: AppType.uiSm,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              // 拿不到额度时标题仍在、原因放标题下——只剩一行灰字像卡片脚注。
              if (quotaRows.isEmpty)
                Padding(
                  key: const ValueKey('quota-unavailable-hint'),
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    quotaHint!,
                    style: TextStyle(
                      fontSize: AppType.uiSm,
                      color: context.colors.foregroundSubtle,
                    ),
                  ),
                ),
              for (final c in quotaRows) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 2),
                  child: Row(
                    children: [
                      // 重置时间跟在名称后面（小一号次级色），百分比独占右缘：
                      // 带不带重置时间，四行百分比都成一条直线（2026-12-06
                      // 用户拍板；此前时间跟在数值后面，数值右缘参差）。
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: tr(c.label)),
                              if (c.resetText.isNotEmpty)
                                TextSpan(
                                  text: ' · ${c.resetText}',
                                  style: TextStyle(
                                    fontSize: AppType.uiXs,
                                    fontWeight: FontWeight.w400,
                                    color: context.colors.foregroundSubtle,
                                  ),
                                ),
                            ],
                          ),
                          translate: false,
                          style: const TextStyle(fontSize: AppType.uiSm),
                        ),
                      ),
                      // 一律一位小数（设计定稿）；拿不到数值显示「--」。
                      Text(
                        c.percent == null
                            ? '--'
                            : '${formatQuotaPercent(c.percent)}%',
                        translate: false,
                        style: TextStyle(
                          fontSize: AppType.uiSm,
                          color: context.colors.foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: (c.percent ?? 0) / 100,
                    minHeight: 3,
                    backgroundColor: context.colors.sidebar,
                    valueColor: AlwaysStoppedAnimation(c.color),
                  ),
                ),
              ],
              // 重置额度（桌面同款徽标语义：可用次数 + 核销按钮）
              if (resetAvail > 0 && onUseReset != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            // 与用量页徽标同一个图标；emoji 在部分机型缺字形显示成方块。
                            Icon(
                              Icons.redeem_outlined,
                              size: 14,
                              color: context.colors.interactionAskForeground,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                '${tr('可重置额度')} ×$resetAvail',
                                style: TextStyle(
                                  fontSize: AppType.uiSm,
                                  color: context.colors.interactionAskForeground,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      TextButton.icon(
                        onPressed: resetUseInFlight
                            ? null
                            : () => onUseReset!('FIVE_HOUR'),
                        icon: resetUseInFlight
                            ? SizedBox(
                                width: 14,
                                height: 14,
                                // 进度环不跟按钮前景色走，须显式指定——否则是
                                // 主题前景色，与同排的蓝色文字不齐。
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: context.colors.interactionAskForeground,
                                ),
                              )
                            : const Icon(Icons.replay, size: 14),
                        label: Text(tr(resetUseInFlight ? '重置中…' : '重置5小时额度')),
                        style: TextButton.styleFrom(
                          foregroundColor:
                              context.colors.interactionAskForeground,
                          // 在飞是「进行中」不是「不可用」：保持原色，不用
                          // 禁用态的浅灰（浅色模式下几乎读不出来）。
                          disabledForegroundColor: resetUseInFlight
                              ? context.colors.interactionAskForeground
                              : null,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ],
                  ),
                ),
            ] else if (entitlementLoading)
              Padding(
                padding: EdgeInsets.only(top: 10),
                child: Text(
                  '正在获取额度…',
                  style: TextStyle(
                    fontSize: AppType.uiSm,
                    color: context.colors.foregroundSubtle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 文件改动状态胶囊所需的投影；完整 header 仍由会话页用于详情弹层。
typedef ConversationFileChangesStatus = ({
  int files,
  int additions,
  int deletions,
  bool reverted,
  bool discontinuous,
});

/// 输入侧状态胶囊区：Goal／Todo／文件改动／Activity 同排。
/// 上下文（2026-12-11 用户拍板）不再放胶囊——与输入栏状态环重复；
/// 权限模式与计划标记在 InputBar，长进度条只留在上下文详情卡。
/// 排版（2026-12-12 用户拍板）：胶囊不足一行时整组居中对齐；超出可
/// 视宽度时仍整行横向滚动（居中对齐不会吞掉两侧可达性）。
class InfoRow extends StatelessWidget {
  final ConversationState state;
  final ConversationFileChangesStatus? fileChanges;
  final GoalStatusProjection? goal;
  final TodoStatusProjection? todo;
  final ActivityStatusProjection? activity;
  final VoidCallback? onFileChangesTap;
  final VoidCallback? onGoalTap;
  final VoidCallback? onTodoTap;
  final VoidCallback? onActivityTap;

  const InfoRow({
    super.key,
    required this.state,
    this.fileChanges,
    this.goal,
    this.todo,
    this.activity,
    this.onFileChangesTap,
    this.onGoalTap,
    this.onTodoTap,
    this.onActivityTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    final pills = <Widget>[
      if (goal case final projection?)
        GoalStatusCapsule(
          projection: projection,
          onTap: onGoalTap ?? () {},
        ),
      if (todo case final projection?)
        TodoStatusCapsule(
          projection: projection,
          onTap: onTodoTap ?? () {},
        ),
      if (fileChanges case final changes?)
        Tooltip(
          message: tr('${changes.files} 个文件变更'),
          child: ToolbarPill(
          key: const ValueKey('latest-file-changes-entry'),
          icon: Icons.difference_outlined,
          iconColor: c.foregroundSubtle,
          label: MediaQuery.sizeOf(context).width < 600
              ? ''
              : '${changes.files} 个文件变更',
          outlined: true,
          onTap: onFileChangesTap,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (changes.reverted) ...[
                Text(
                  fileRewindUndoneLabel(),
                  key: const ValueKey('latest-file-changes-reverted'),
                  translate: false,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(fontSize: AppType.uiXs, color: c.warning),
                ),
                const SizedBox(width: 5),
              ],
              if (changes.discontinuous) ...[
                Icon(
                  Icons.info_outline,
                  size: 13,
                  color: c.warning,
                ),
                const SizedBox(width: 3),
                Text(
                  '独立修改片段',
                  key: const ValueKey('latest-file-changes-discontinuous'),
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(fontSize: AppType.uiXs, color: c.warning),
                ),
                const SizedBox(width: 5),
              ],
              Text(
                '+${changes.additions}',
                translate: false,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: AppType.uiXs,
                  fontWeight: FontWeight.w600,
                  color: c.diffAdded,
                ),
              ),
              const SizedBox(width: 3),
              Text(
                '-${changes.deletions}',
                translate: false,
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: AppType.uiXs,
                  fontWeight: FontWeight.w600,
                  color: c.diffRemoved,
                ),
              ),
            ],
          ),
          ),
        ),
      if (activity case final projection? when projection.isVisible)
        ActivityStatusCapsule(
          projection: projection,
          onTap: onActivityTap ?? () {},
        ),
    ];

    return Padding(
      // 上下 6dp 对称（2026-12-12 用户反馈：此前 2/6 且输入卡自带
      // 6dp 上距，胶囊底部视觉间距是上部的 6 倍）。会话页在胶囊区
      // 存在时把 InputBar.topGap 传 0，总间距即上下各 6dp。
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: SizedBox(
        width: double.infinity,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            key: const ValueKey('status-capsules-scroll'),
            scrollDirection: Axis.horizontal,
            // 横滑容器给孩子的约束是无限宽：用 minWidth 撑到可视宽度，
            // Row 再把剩余空间按 center 分配——胶囊少时居中，多时按内容
            // 宽度从左侧排布并可横滑。
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: constraints.hasBoundedWidth
                    ? constraints.maxWidth
                    : 0,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < pills.length; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    pills[i],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
