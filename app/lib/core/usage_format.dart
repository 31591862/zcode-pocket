/// 用量页纯函数层（③重构，2026-10-17）。
///
/// 全部对照 ZCode 官方开源实现 官方实现落地：
/// - 限额查找/百分比反转：packages/ui/src/lib/codingPlanQuotaPresentation.ts
///   （服务端 percentage 为**已使用占比**，展示端须反转为剩余）。
/// - zai team 用 CREDIT_LIMIT、bigmodel 用 TOKENS_LIMIT，二者等价（同文件注释）。
/// - 热力图 levels 0-4：packages/shared/src/usage-stats.ts appUsageHeatmapCellSchema。
library;

import 'l10n.dart';
import 'payload_guard.dart';

/// Token/Credit 类配额的等价 type 集合（官方 TOKEN_LIMIT_TYPES）。
const _tokenLimitTypes = {'TOKENS_LIMIT', 'CREDIT_LIMIT'};

/// 工具类配额 type（官方 TOOL_LIMIT_TYPES）。
const _toolLimitTypes = {'TIME_LIMIT'};

Map<String, dynamic>? findQuotaLimit(
  List<dynamic>? limits, {
  required bool tokenKind,
  int? unit,
  int? number,
}) {
  if (limits == null) return null;
  final kinds = tokenKind ? _tokenLimitTypes : _toolLimitTypes;
  for (final raw in limits) {
    if (raw is! Map) continue;
    final type = '${raw['type'] ?? ''}';
    if (!kinds.contains(type)) continue;
    // 形态漂移成字符串时按数字解析，不在 build 期抛 TypeError。
    if (unit != null && intOf(raw['unit']) != unit) continue;
    if (number != null && intOf(raw['number']) != number) continue;
    return raw.cast<String, dynamic>();
  }
  return null;
}

/// 工具调用档取**每月**那条（官方 CodingPlanContextUsage.tsx：
/// `TIME_LIMIT` unit=5 number=1；官方契约里工具类只有这一种）。精确匹配不到
/// 时只在「恰好一条 TIME_LIMIT 且它不带 unit/number」的旧形态下兜底（官方
/// 端到端夹具就是这种形状）；带别的 unit、或多条都对不上时不显示——官方
/// 明确不得用 limits 数组下标兜底。此前取第一条 TIME_LIMIT。
Map<String, dynamic>? monthlyToolQuotaLimit(List<dynamic>? limits) {
  final exact = findQuotaLimit(limits, tokenKind: false, unit: 5, number: 1);
  if (exact != null) return exact;
  final tools = [
    for (final raw in limits ?? const [])
      if (raw is Map && '${raw['type'] ?? ''}' == 'TIME_LIMIT')
        raw.cast<String, dynamic>(),
  ];
  if (tools.length != 1) return null;
  final only = tools.single;
  final unit = intOf(only['unit']);
  final number = intOf(only['number']);
  if (unit != null && unit != 5) return null;
  if (number != null && number != 1) return null;
  return only;
}

/// 套餐额度拿不到时的一句人话（官方四档 `unavailableReason` 对位，
/// CodingPlanContextUsage.tsx `unavailableMessage`）。此前整段「剩余额度」
/// 静默消失，用户不知道是没开通、没登录还是网络问题。中文四句照抄官方原文
/// ——官方自己就是三句带句号、「暂无有效编程套餐」不带，不为统一标点改原文；
/// 英文走词表里的既有译法，其中两句与官方英文措辞略有出入。
String planQuotaUnavailableHint(String reason) => switch (reason.trim()) {
  'not_configured' => tr('未找到已连接的编程套餐账号。'),
  'not_authenticated' => tr('登录后查看剩余额度。'),
  'no_plan' => tr('暂无有效编程套餐'),
  _ => tr('暂无可展示的权益数据。'),
};

/// 服务端 percentage=已使用占比 → 剩余占比（官方 getQuotaRemainingPercentage
/// 返回 null）；`percentage` 缺失或不是数字＝null，展示端显示「--」。
double? quotaRemainingOrNull(Map<String, dynamic>? limit) {
  final used = numOf(limit?['percentage'])?.toDouble();
  if (used == null || !used.isFinite) return null;
  return (100 - used).clamp(0.0, 100.0).toDouble();
}

/// [quotaRemainingOrNull] 的 0 兜底版（进度条取值、缓存快照等要 double 的地方）。
double quotaRemainingPercent(Map<String, dynamic>? limit) =>
    quotaRemainingOrNull(limit) ?? 0;

/// 剩余百分比的展示口径：一律保留一位小数（按产品要求
/// 「用量卡都可以显示一位小数」）。此前照官方 formatQuotaRemainingPercentage
/// 「≥10 取整、<10 留一位小数」，同一张卡里有的带小数有的不带；取整还会把
/// 9.6 读成「10%」、0.4 读成「0%」（像已用尽）。null（拿不到数值）显示「--」。
String formatQuotaPercent(double? remaining) {
  if (remaining == null) return '--';
  return remaining.clamp(0.0, 100.0).toStringAsFixed(1);
}

/// Start Plan remaining 口径（桌面 buildZaiStartPlanRemaining：percentage=
/// **0-1 剩余比例**，与 Coding Pro 的 0-100 已用占比口径相反）。用量页此前
/// 对 Start Plan 快照误按"已用"反转 → 恒显示 ~99%（用户报告"剩余额度
/// 百分比不会刷新"的根因）；桌面 quota_banner 对同字段即按剩余比例取用
/// （startPlanQuotaBuckets.ts）。percentage 缺失（总量 0 桶）返回 null。
double? startPlanRemainingPercent(Map<String, dynamic>? limit) {
  final p = (limit?['percentage'] as num?)?.toDouble();
  if (p == null || !p.isFinite) return null;
  return (p * 100).clamp(0.0, 100.0);
}

/// 剩余额度绝对值（remaining.count：个人套餐=主限额剩余；
/// Start Plan=各桶 remaining_units 合计）。
num? quotaRemainingCount(Map<String, dynamic>? limit) {
  final c = limit?['count'];
  return c is num ? c : null;
}

/// 「已用/总量」展示行（实测定案：usage=总额度、currentValue=已用；
/// 5h 窗口无计数只有百分比→null）。
(String, String)? quotaUsageFraction(Map<String, dynamic>? limit) {
  if (limit == null) return null;
  final total = numOf(limit['usage']);
  final used = numOf(limit['currentValue']);
  if (total == null || used == null || total <= 0) return null;
  return (_fmtNum(used), _fmtNum(total));
}

String _fmtNum(num v) {
  if (v >= 1e8) return _fmtScaled(v / 1e8, '亿');
  if (v >= 1e4) return _fmtScaled(v / 1e4, '万');
  final i = v.toInt();
  return i == v ? '$i' : v.toStringAsFixed(1);
}

/// 保留至多 1 位小数，整数值不带 .0（官方 22.4亿 口径）。
String _fmtScaled(double v, String unit) {
  final s = v.toStringAsFixed(1);
  return '${s.endsWith('.0') ? s.substring(0, s.length - 2) : s}$unit';
}

/// Token 量格式化（22.4亿 / 3.7亿 / 8562万）。
String formatTokens(num v) => _fmtNum(v);

/// 精确计数格式化（2026-11-16 用户需求：Start Plan 剩余额度显示精确
/// 数字而非 3亿 粗粒度）——整数加千分位分隔，小数原样。
String formatExactCount(num v) {
  final i = v.truncate();
  if (v != i) return '$v';
  final digits = i.abs().toString();
  final buf = StringBuffer();
  for (var idx = 0; idx < digits.length; idx++) {
    if (idx > 0 && (digits.length - idx) % 3 == 0) buf.write(',');
    buf.write(digits[idx]);
  }
  return i < 0 ? '-\${buf.toString()}' : buf.toString();
}

/// 时长格式化（13 小时 5 分钟 / 42 分钟 / <1 分钟）。
String formatDurationMs(num ms) {
  final totalMin = (ms / 60000).floor();
  if (totalMin <= 0) return tr('不足 1 分钟');
  if (totalMin < 60) return '$totalMin ${tr('分钟')}';
  final h = totalMin ~/ 60;
  final m = totalMin % 60;
  return m == 0 ? '$h ${tr('小时')}' : '$h ${tr('小时')} $m ${tr('分钟')}';
}

/// 额度重置时间：当日仅 HH:mm，非当日 MM-dd HH:mm。用量页、会话用量卡、
/// 用量速览三处同一口径（按产品要求显示到几点几分；
/// 此前会话卡与速览用紧凑写法、非当日只给日期，官方 adaptive 口径同此）。
String formatResetTime(Object? millis) {
  if (millis is! num) return '';
  final t = DateTime.fromMillisecondsSinceEpoch(millis.toInt()).toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  final now = DateTime.now();
  final sameDay =
      t.year == now.year && t.month == now.month && t.day == now.day;
  final hm = '${two(t.hour)}:${two(t.minute)}';
  return sameDay ? hm : '${two(t.month)}-${two(t.day)} $hm';
}

// ── 订阅行（个人套餐 tab）─────────────────────────────────────────

/// 官方套餐名规则（ZCode 官方开源实现/packages/services/src/usage-stats/providers/
/// bigmodelUsageQuotaMapper.ts:81-84 formatPlanName）：
/// "GLM Coding " + 首字母大写、其余小写。level 空时回退 productName 原样
/// （命名优先级同官方徽标 ZCode 官方开源实现/packages/ui/src/
/// WorkspaceSidebarFooterPlanBadgeHelpers.ts:51-53：quota.level 优先、
/// details[0].productName 回退）；两者皆空 → null。
String? formatPlanName({String? level, String? productName}) {
  final l = level?.trim() ?? '';
  if (l.isNotEmpty) {
    final collapsed = l.replaceAll(RegExp(r'[-_\s]+'), ' ').trim();
    final norm = collapsed.toLowerCase();
    if (norm == 'coding plan' || norm == 'codingplan') {
      return 'GLM Coding Plan';
    }
    if (norm == 'start' || norm == 'start plan' || norm == 'startplan') {
      return 'Start Plan';
    }
    final stripped = norm.startsWith('glm coding ')
        ? collapsed.substring('glm coding '.length).trim()
        : collapsed;
    if (stripped.isEmpty) return 'GLM Coding Plan';
    final words = stripped
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
        .join(' ');
    return 'GLM Coding $words';
  }
  final p = productName?.trim() ?? '';
  return p.isEmpty ? null : p;
}

/// billingCycle 常见值中文映射，未知值原样返回
/// （官方类型 string | null，refs usage-stats.ts:141）。
String formatBillingCycle(Object? cycle) {
  if (cycle is! String) return '';
  final raw = cycle.trim();
  // 2026-12-11 用户反馈：Start Plan 订阅行直接露出 `one_time` 原始枚举。
  // 官方 `billingCycle` 用下划线命名，这里按人话映射（一次性 = One-time，
  // 官方词表同译）；未知值保留原样，不做猜测。
  return switch (raw.toLowerCase()) {
    'monthly' => tr('按月'),
    'quarterly' => tr('按季'),
    'yearly' => tr('按年'),
    'one_time' || 'one-time' || 'one_off' || 'one-off' || 'oneoff' =>
      tr('一次性'),
    _ => raw,
  };
}

/// 订阅时间字段 → yyyy-MM-dd。官方类型为 ISO 日期 string
/// （refs usage-stats.ts:137-143），实际通道也可能回传毫秒时间戳
/// （num 或数字串），均兼容；无法解析 → ''。
String formatSubscriptionDate(Object? v) {
  if (v is num) return _epochToYmd(v.toInt());
  if (v is String) {
    final s = v.trim();
    if (s.isEmpty) return '';
    final ms = int.tryParse(s);
    if (ms != null) return _epochToYmd(ms);
    return s.length >= 10 ? s.substring(0, 10) : '';
  }
  return '';
}

String formatSubscriptionDateTime(Object? v) {
  if (v is num) return _epochToYmdHm(v.toInt());
  if (v is String) {
    final s = v.trim();
    if (s.isEmpty) return '';
    final ms = int.tryParse(s);
    if (ms != null) return _epochToYmdHm(ms);
    // 官方 expireTime 实际是 ISO 8601 串（可能带 Z/时区）。此前直接原样
    // 返回，带时刻的订阅行会露出 UTC ISO 原文；解析后转本地到分钟。
    final parsed = DateTime.tryParse(s);
    if (parsed != null) {
      return _epochToYmdHm(parsed.toLocal().millisecondsSinceEpoch);
    }
    return s.length >= 10 ? s.substring(0, 10) : '';
  }
  return '';
}

String _epochToYmdHm(int ms) {
  // 防御同 _epochToYmd：裸数字串不是毫秒时间戳。
  if (ms < 100000000000) return '';
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

String _epochToYmd(int ms) {
  // 防御：裸数字串（如压缩日期 20261101）不是毫秒时间戳——
  // 真实订阅时间戳毫秒值恒大于 1e11（1973 年之后）。
  if (ms < 100000000000) return '';
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)}';
}

/// 订阅行逐条文案：details 数组是 productName/billingCycle/renewTime/
/// expireTime 的官方载体（ZCode 官方开源实现/packages/shared/src/usage-stats.ts:132-152
/// UsageEntitlementSubscription/UsageEntitlementSubscriptionDetail），逐条
/// 列出、最多 [maxLines] 条；totalCount=details 总数（供"等 N 项"提示）。
/// 首条套餐名按官方徽标规则取 quota.level 优先、productName 回退，其余条
/// 仅 productName。details 缺失时退回顶层 renewTime/expireTime + level
/// （旧数据形态兜底，保持既有"续费/到期"展示不回退）。
({List<String> lines, int totalCount}) subscriptionDetailLines(
  Object? quotaLevel,
  Map<String, dynamic> subscription, {
  int maxLines = 2,
  bool expireWithTime = false,
}) {
  final raw = subscription['details'];
  final details = raw is List
      ? raw.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList()
      : const <Map<String, dynamic>>[];
  if (details.isEmpty) {
    final name = formatPlanName(
      level: quotaLevel is String ? quotaLevel : null,
    );
    final renew = formatSubscriptionDate(subscription['renewTime']);
    final expire = expireWithTime
        ? formatSubscriptionDateTime(subscription['expireTime'])
        : formatSubscriptionDate(subscription['expireTime']);
    final line = [
      ?name,
      if (renew.isNotEmpty) '${tr('续费')} $renew',
      if (expire.isNotEmpty) '${tr('到期')} $expire',
    ].join(' · ');
    return (
      lines: line.isEmpty ? const <String>[] : [line],
      totalCount: line.isEmpty ? 0 : 1,
    );
  }
  final lines = <String>[];
  for (var i = 0; i < details.length && lines.length < maxLines; i++) {
    final d = details[i];
    final productName = d['productName'];
    final name = formatPlanName(
      level: i == 0 && quotaLevel is String ? quotaLevel : null,
      productName: productName is String ? productName : null,
    );
    final cycle = formatBillingCycle(d['billingCycle']);
    final renew = formatSubscriptionDate(d['renewTime']);
    final expire = expireWithTime
        ? formatSubscriptionDateTime(d['expireTime'])
        : formatSubscriptionDate(d['expireTime']);
    final line = [
      ?name,
      if (cycle.isNotEmpty) cycle,
      if (renew.isNotEmpty) '${tr('续费')} $renew',
      if (expire.isNotEmpty) '${tr('到期')} $expire',
    ].join(' · ');
    if (line.isNotEmpty) lines.add(line);
  }
  return (lines: lines, totalCount: details.length);
}
