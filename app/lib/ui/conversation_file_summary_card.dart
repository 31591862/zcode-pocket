import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import '../core/l10n.dart' show fileRewindUndoneLabel;
import '../core/localized_text.dart';
import '../core/payload_guard.dart';
import '../core/theme.dart';
import '../state/app_state_scope.dart';
import 'conversation_message_cells.dart';
import 'conversation_session_opener.dart';
import 'diff_viewer_page.dart';
import 'file_preview.dart';
import 'turn_model.dart';

IconData fileTypeIcon(String path) {
  final ext = path.split('.').last.toLowerCase();
  if (ext == 'html' || ext == 'htm') return Icons.public;
  if (const {'dart', 'js', 'ts', 'py', 'java', 'go', 'rs', 'c', 'cpp', 'kt'}.contains(ext)) {
    return Icons.code;
  }
  if (const {'png', 'jpg', 'jpeg', 'gif', 'svg', 'webp'}.contains(ext)) {
    return Icons.image_outlined;
  }
  if (const {'json', 'yaml', 'yml', 'xml', 'toml'}.contains(ext)) {
    return Icons.data_object;
  }
  if (ext == 'md') return Icons.description_outlined;
  return Icons.insert_drive_file_outlined;
}

/// 额度快照档位推断（验收#2 抽纯）：当前会话 provider 一票
/// 定档（非空即定，多会话不同套餐互不串档）＞挂起草稿 provider＞
/// 全局扫描保底（老行为兼容）。provider 形态如
/// `account:bigmodel-start-plan` / `account:bigmodel-individual-coding-plan`。

class FileSummaryCard extends StatefulWidget {
  final String? sessionId;
  final Map<String, dynamic>? header;
  final Map<String, dynamic>? fileChanges;

  /// 本回合子代理数（Paseo 参考 2026-10-23：轮尾「N 个子代理」胶囊；
  /// 0=不显示）。
  final int subagentCount;

  /// 轮尾操作行数据（2026-10-24 用户验收：对齐官方 deferAssistantActions
  /// ——文件卡在前、动作行紧随卡后；非空才渲染）。
  final Map<String, dynamic>? tailRow;
  final String? tailCopyText;

  /// 页面级状态（ #3）：lazy list 会 dispose 滚出视口的 State——
  /// 展开态与已载明细按轮 header rowId 存页面级，回滚零延迟。
  final Map<int, bool> openByCard;
  final Map<int, List<Map<String, dynamic>>> itemsByCard;

  /// 与 itemsByCard 配对的缓存指纹表（sessionId/logEpoch/rowId/entityId/
  /// version/state/计数），时间线卡片与底部常驻审查弹层共用，防陈旧缓存与同 rowId 串轮。
  final Map<int, String>? fingerprintsByCard;
  final String? logEpoch;
  final ConversationSessionOpener openSession;

  /// 嵌入常驻「最新一轮文件改动」审查弹层时默认展开、隐藏多余折叠箭头且
  /// 不尝试滚动宿主对话列表，保持原滚动位置不跳底。
  final bool initiallyOpen;
  final bool scrollIntoViewOnOpen;
  final bool collapsible;

  const FileSummaryCard({
    required this.sessionId,
    required this.header,
    required this.fileChanges,
    this.subagentCount = 0,
    this.tailRow,
    this.tailCopyText,
    required this.openByCard,
    required this.itemsByCard,
    this.fingerprintsByCard,
    this.logEpoch,
    required this.openSession,
    this.initiallyOpen = false,
    this.scrollIntoViewOnOpen = true,
    this.collapsible = true,
  });

  @override
  State<FileSummaryCard> createState() => FileSummaryCardState();
}

class FileSummaryCardState extends State<FileSummaryCard> {
  bool _loading = false;
  String? _error;
  int _loadEpoch = 0;

  int get _key =>
      intOf(widget.header?['rowId']) ?? widget.header.hashCode;

  static String _fingerprintFor({
    required String? sessionId,
    required String? logEpoch,
    required Map<String, dynamic>? header,
    required Map<String, dynamic>? fileChanges,
  }) {
    final fc = fileChanges;
    return '${sessionId ?? ''}|${logEpoch ?? ''}|'
        '${header?['rowId'] ?? ''}|${header?['entityId'] ?? ''}|'
        '${fc?['version'] ?? ''}|${fc?['state'] ?? ''}|'
        '${intOrZero(fc?['files'])}|${intOrZero(fc?['additions'])}|'
        '${intOrZero(fc?['deletions'])}';
  }

  String get _fingerprint => _fingerprintFor(
    sessionId: widget.sessionId,
    logEpoch: widget.logEpoch,
    header: widget.header,
    fileChanges: widget.fileChanges,
  );

  bool get _open => widget.collapsible ? (widget.openByCard[_key] ?? false) : true;
  set _open(bool v) {
    if (widget.collapsible) widget.openByCard[_key] = v;
  }

  List<Map<String, dynamic>> get _items {
    final fps = widget.fingerprintsByCard;
    if (fps != null && fps[_key] != _fingerprint) {
      return const [];
    }
    return widget.itemsByCard[_key] ?? const [];
  }

  set _items(List<Map<String, dynamic>> v) {
    widget.itemsByCard[_key] = v;
    widget.fingerprintsByCard?[_key] = _fingerprint;
  }

  Map<String, dynamic>? get _target {
    final header = widget.header;
    if (header == null) return null;
    // entityId 必填（strict）——缺失返回 null，明细
    ///加载与回滚降级为不可用（与 行菜单口径一致）。
    final entityId = '${header['entityId'] ?? ''}'.trim();
    if (entityId.isEmpty) return null;
    return {'rowId': header['rowId'], 'entityId': entityId};
  }

  /// 展开吸底（2026-10-24 用户验收：多文件展开内容超出视口时列表
  /// 不跟随；第二轮反馈"有时行有时不行"=首次展开明细异步加载，先跑
  /// 的 ensureVisible 落在 loading 态矮高度上——明细到达后补一次）。
  void _ensureVisibleBottom() {
    if (!widget.scrollIntoViewOnOpen) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        // ignore: use_build_context_synchronously
        context,
        duration: const Duration(milliseconds: 250),
        alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
        alignment: 1.0,
      );
    });
  }

  Future<void> _toggle() async {
    setState(() => _open = !_open);
    if (_open) _ensureVisibleBottom();
    if (_open && _items.isEmpty && widget.sessionId != null) {
      await _loadDetail();
    }
  }

  Future<void> _loadDetail({bool silent = false}) async {
    final sessionId = widget.sessionId;
    final target = _target;
    if (sessionId == null || target == null || !mounted) return;
    final reqEpoch = ++_loadEpoch;
    final reqFp = _fingerprint;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final app = AppStateScope.of(context);
      final res = await app.fileChanges(sessionId, target: target);
      if (!mounted || reqEpoch != _loadEpoch || reqFp != _fingerprint) return;
      setState(() {
        _items =
            (res is Map ? listOf(res['items']) : null)
                ?.whereType<Map>()
                .map((e) => e.cast<String, dynamic>())
                .toList() ??
            const [];
        if (!silent) _loading = false;
      });
      // 明细到达→高度再增：补一次吸底（卡片仍展开时）。
      if (_open) _ensureVisibleBottom();
    } catch (e) {
      if (mounted &&
          reqEpoch == _loadEpoch &&
          reqFp == _fingerprint &&
          !silent) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.initiallyOpen && !_open) {
      _open = true;
    }
    // 验收#16（优化意见 N）：单文件纯新增轮（html 报告典型形态，
    // files==1 且 deletions==0）静默预载明细——命中可渲染 html 即默认
    // 展开（预览入口可发现性：维护者本人都没在折叠卡里找到过）。判定
    // 窗口刻意收窄+用户操作过的卡不碰，不为通用轮引入自动 RPC。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.sessionId == null || _loading) return;
      if (_open && _items.isEmpty) {
        unawaited(_loadDetail());
        return;
      }
      if (widget.openByCard.containsKey(_key)) return;
      final fc = widget.fileChanges ?? const {};
      final files = intOrZero(fc['files']);
      final del = intOrZero(fc['deletions']);
      if (files == 1 && del == 0 && _items.isEmpty) {
        _loadDetail(silent: true).then((_) {
          if (!mounted || _open) return;
          if (_items.any((it) => isRenderableHtmlPath('${it['path']}'))) {
            setState(() => _open = true);
          }
        });
      }
    });
  }

  @override
  void didUpdateWidget(covariant FileSummaryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldFp = _fingerprintFor(
      sessionId: oldWidget.sessionId,
      logEpoch: oldWidget.logEpoch,
      header: oldWidget.header,
      fileChanges: oldWidget.fileChanges,
    );
    if (oldFp != _fingerprint) {
      // 指纹变化时作废旧在飞请求并复位 loading/error，防旧错/永久 loading 黏在新版本上。
      _loadEpoch++;
      _loading = false;
      _error = null;
      final cacheCurrent = widget.fingerprintsByCard?[_key] == _fingerprint;
      if (!cacheCurrent) {
        widget.itemsByCard.remove(_key);
      }
      if (_open &&
          widget.sessionId != null &&
          _target != null &&
          !cacheCurrent) {
        unawaited(_loadDetail());
      }
      return;
    }
    if (_open &&
        !_loading &&
        _error == null &&
        widget.sessionId != null &&
        _target != null &&
        widget.fingerprintsByCard != null &&
        !widget.fingerprintsByCard!.containsKey(_key) &&
        _items.isEmpty) {
      unawaited(_loadDetail());
    }
  }

  Future<void> _rewind() async {
    final sessionId = widget.sessionId;
    final target = _target;
    if (sessionId == null || target == null || !mounted) return;
    final app = AppStateScope.of(context);
    Map<String, dynamic>? preview;
    try {
      final res = await app.fileRewindPreview(sessionId, target: target);
      preview = res is Map ? res.cast<String, dynamic>() : null;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('回滚预检失败：$e')));
      }
      return;
    }
    final canApply = preview?['canApply'] == true;
    final safeCount = listOf(preview?['safeFiles'])?.length ?? 0;
    final unsafeCount = listOf(preview?['unsafeFiles'])?.length ?? 0;
    final ignoredCount = listOf(preview?['ignoredFiles'])?.length ?? 0;
    if (!canApply) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('当前不支持回滚（文件已越过安全边界）')));
      }
      return;
    }
    // 预检在途时宿主可能已关闭（底部审查弹层可随时下拉收起）：对失活
    // context 弹确认框会抛错，此处静默退出。
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('撤销本轮文件修改？'),
        content: Text(
          '将把本轮对 $safeCount 个文件的修改恢复到本轮开始前'
          '${unsafeCount > 0 ? '；$unsafeCount 个不能安全撤销、$ignoredCount 个已忽略（自动跳过）' : ''}。'
          '聊天记录不受影响。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.warning,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('撤销'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await app.applyFileRewind(sessionId, target: target);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('已回滚本轮安全文件'),
            duration: Duration(seconds: 2),
          ),
        );
        await _loadDetail();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('回滚失败：$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 数字守卫：同一份 header['fileChanges'] 流入
    // 本卡后此前仍是裸 as num?——String 形态漂移即 build 期 TypeError。
    final fc = widget.fileChanges ?? const {};
    final files = intOrZero(fc['files']);
    final add = intOrZero(fc['additions']);
    final del = intOrZero(fc['deletions']);
    final reverted = '${fc['state'] ?? 'active'}' == 'reverted';
    final discontinuous = fc['discontinuous'] == true;
    // 对抗审查 3b-6（C 修复）：撤销按钮按协议能力位门控——官方
    // ConversationFileSummaryPanel.tsx:131-134 仅 header.actions.
    // canRewindFiles===true 且非已撤销才可撤；此前无门控点了才预检失败。
    final actions = widget.header?['actions'];
    final canRewind =
        !reverted && actions is Map && actions['canRewindFiles'] == true;
    // 对抗审查 ：files==0 但 subagents>0（只读不改文件的轮）仍渲染
    // ——「N 个子代理」胶囊不随文件数消失；两者皆 0 才收缩。
    if (files == 0 && widget.subagentCount == 0) {
      return const SizedBox.shrink();
    }
    // 2026-10-24 用户验收：对齐官方 deferAssistantActions——文件卡在前、
    // 轮尾操作行紧随卡后（消除"正文→按钮→卡"sandwich 与过大间距）。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          // 用户拍板（间距堆栈整改六轮定稿）：正文底边距清零后，卡的
          // 外距归零——正文→卡标题的总空隙=边框 1+卡头内距 4（原 15dp）。
          margin: EdgeInsets.zero,
          decoration: BoxDecoration(
            color: context.colors.card,
            borderRadius: BorderRadius.circular(AppRadius.card),
            border: Border.all(color: context.colors.border),
          ),
          child: Column(
            children: [
              InkWell(
                key: ValueKey('file-summary-card-${widget.header?['rowId']}'),
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(AppRadius.card),
                ),
                onTap: widget.collapsible ? _toggle : null,
                child: Padding(
                  // 用户拍板（六轮定稿）：顶部 4（贴正文侧收窄）；底部 6
                  // 保持（按钮侧间距用户此前已认可）。
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (widget.collapsible) ...[
                            Icon(
                              _open ? Icons.expand_less : Icons.expand_more,
                              size: 16,
                              color: context.colors.foregroundSubtlest,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              // files==0（纯子代理轮）：标题留空，胶囊即主信息。
                              files > 0 ? '$files 个文件已更改' : '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: AppType.uiCaption,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          // Paseo 参考（2026-10-23）：轮尾「N 个子代理」胶囊
                          // （描边同已撤销胶囊族；官方轮尾卡无此字段=裁量项，
                          // 子代理行本体仍逐行渲染在回合内）。
                          if (widget.subagentCount > 0) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  AppRadius.pill,
                                ),
                                border: Border.all(
                                  color: context.colors.border.withValues(
                                    alpha: AppAlpha.heavy,
                                  ),
                                ),
                              ),
                              child: Text(
                                '${widget.subagentCount} 个子代理',
                                style: TextStyle(
                                  fontSize: AppType.uiXs,
                                  color: context.colors.foregroundSubtle,
                                ),
                              ),
                            ),
                          ],
                          if (reverted) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: context.colors.warning.withValues(
                                  alpha: 0.15,
                                ),
                                borderRadius: BorderRadius.circular(
                                  AppRadius.pill,
                                ),
                              ),
                              child: Text(
                                fileRewindUndoneLabel(),
                                translate: false,
                                style: TextStyle(
                                  fontSize: AppType.uiXs,
                                  color: context.colors.warning,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 6),
                          Text(
                            '+$add ',
                            translate: false,
                            style: TextStyle(
                              fontSize: AppType.uiCaption,
                              color: context.colors.diffAdded,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '-$del',
                            translate: false,
                            style: TextStyle(
                              fontSize: AppType.uiCaption,
                              color: context.colors.diffRemoved,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (canRewind) ...[
                            const SizedBox(width: 4),
                            Tooltip(
                              // Tooltip message 需显式 tr。
                              message: tr('回滚到本轮前'),
                              child: InkWell(
                                key: ValueKey(
                                  'file-summary-rewind-${widget.header?['rowId']}',
                                ),
                                borderRadius: BorderRadius.circular(6),
                                onTap: _rewind,
                                child: const SizedBox(
                                  width: 44,
                                  height: 44,
                                  child: Center(
                                    child: Icon(Icons.undo, size: 18),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      // 收起态把 discontinuous 胶囊置次行，避免与标题/+/- 挤在同一行
                      // 在 320dp@1.3x 英文下把标题压碎断词；展开态由下方完整提示条承接。
                      if (discontinuous && !_open)
                        Padding(
                          padding: EdgeInsets.only(
                            left: widget.collapsible ? 20 : 0,
                            top: 4,
                          ),
                          child: Container(
                            key: ValueKey(
                              'file-summary-discontinuous-${widget.header?['rowId']}',
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: context.colors.warning.withValues(
                                alpha: 0.14,
                              ),
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                            ),
                            child: Text(
                              '独立修改片段',
                              style: TextStyle(
                                fontSize: AppType.uiXs,
                                color: context.colors.warning,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (_open)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: context.colors.border),
                    ),
                  ),
                  child: _loading
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: Center(
                            child: SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        )
                      : _error != null
                      ? Padding(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '明细加载失败：$_error',
                                style: TextStyle(
                                  fontSize: AppType.uiXs,
                                  color: context.colors.destructive,
                                ),
                              ),
                              TextButton(
                                onPressed: _loadDetail,
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (discontinuous)
                              Padding(
                                key: const ValueKey(
                                  'file-summary-discontinuous-banner',
                                ),
                                padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(top: 1),
                                      child: Icon(
                                        Icons.info_outline,
                                        size: 13,
                                        color: context.colors.warning,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Expanded(
                                      child: Text(
                                        '包含独立修改片段，此处仅反映本轮变动而非完整工作区状态',
                                        style: TextStyle(
                                          fontSize: AppType.uiXs,
                                          color: context.colors.foregroundSubtle,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            for (final item in _items)
                              InkWell(
                                key: ValueKey('file-row-${item['path']}'),
                                // 对抗审查 3a-6：点行落在该文件（此前打开整轮
                                // 列表不定位，导航语义断裂）。
                                onTap: () => _openViewer(item: item),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 7,
                                  ),
                                  child: Row(
                                    children: [
                                      // 验收#16（优化意见 O）：
                                      // 行首类型图标（html=网页/代码/
                                      // 图片/数据/文档）。
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          right: 8,
                                        ),
                                        child: Icon(
                                          fileTypeIcon('${item['path']}'),
                                          size: 16,
                                          color:
                                              context
                                                  .colors
                                                  .foregroundSubtle,
                                        ),
                                      ),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${item['path']}'.split('/').last,
                                              translate: false,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: AppType.uiCaption,
                                                fontFamily: 'monospace',
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                            Text(
                                              '${item['path']}',
                                              translate: false,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: AppType.uiXs,
                                                color: context
                                                    .colors
                                                    .foregroundSubtlest,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        '+${item['additions'] ?? 0}/'
                                        '-${item['deletions'] ?? 0}',
                                        style: TextStyle(
                                          fontSize: AppType.uiXs,
                                          color:
                                              context.colors.foregroundSubtlest,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Icon(
                                        Icons.chevron_right,
                                        size: 15,
                                        color:
                                            context.colors.foregroundSubtlest,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (_items.isEmpty)
                              Padding(
                                padding: const EdgeInsets.all(8),
                                child: Text(
                                  '（无明细）',
                                  style: TextStyle(
                                    fontSize: AppType.uiXs,
                                    color: context.colors.foregroundSubtlest,
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
            ],
          ),
        ),
        if (widget.tailRow != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: TurnTailActions(
              row: widget.tailRow!,
              copyText: widget.tailCopyText,
              sessionId: widget.sessionId,
              createdAtMs: turnHeaderCreatedAt(widget.header),
              openSession: widget.openSession,
            ),
          ),
      ],
    );
  }

  void _openViewer({String? initialPath, Map<String, dynamic>? item}) {
    final sessionId = widget.sessionId;
    final target = _target;
    if (sessionId == null || target == null || !mounted) return;
    // 生成文件预览·网页档（file-preview-1，用户拍板只做 html）+文本档
    // （早前批次）：新建文件的全文随 fileChanges 到达
    // ——html 走 WebView 渲染、白名单文本走等宽只读+分享（均为纯原生
    // 数据，零提示词零额度）；编辑过的文件只送变更行，宁进 diff 也不
    // 渲染半份内容。
    if (item != null && initialPath == null) {
      final path = '${item['path']}';
      final patches =
          listOf(item['patches'])
              ?.whereType<Map>()
              .map((e) => e.cast<String, dynamic>())
              .toList() ??
          const <Map<String, dynamic>>[];
      final full = assembleNewFileText(patches);
      if (full != null) {
        final name = path.split(RegExp(r'[\\/]')).last;
        if (isRenderableHtmlPath(path)) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => HtmlPreviewPage(title: name, htmlContent: full),
            ),
          );
          return;
        }
        if (isPreviewableTextPath(path)) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => TextFilePreviewPage(
                title: name,
                fileName: name,
                content: full,
              ),
            ),
          );
          return;
        }
      }
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DiffViewerPage(
          sessionId: sessionId,
          rowTarget: target,
          initialPath: initialPath ?? (item == null ? null : '${item['path']}'),
          discontinuous: widget.fileChanges?['discontinuous'] == true,
        ),
      ),
    );
  }
}

/// turn 工作条（官方 AssistantHistoryStatus 对位）：agent 历史折叠区的
/// 头部。文案三态：「工作中 X」（运行中实时）/「已工作 X」/「已处理」
/// （无时长兜底）；中断轮显示「已被新消息中断」/「已停止」。
/// 样式=通栏文本行+底部分割线（官方不是卡片盒）；运行中默认展开、完成
/// 默认收起且自动收起；异常终态/无正文轮默认展开（官方 forceOpen 三条件
/// 的手机化：默认展开但允许手动收起）；chevron 常驻并随展开翻转。
