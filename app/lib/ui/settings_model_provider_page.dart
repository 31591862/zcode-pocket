import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import '../core/localized_text.dart';
import '../core/theme.dart';
import '../state/app_state_scope.dart';
import '../transport/provider_settings_client.dart';
import 'settings_style.dart';
import 'top_notice.dart';

/// 模型设置（2026-12-10 用户拍板，P1+P2）：供应商与模型管理。
///
/// 数据与写入全部走官方 `provider-settings` 通道（远程 RPC v1 契约，
/// 与桌面端「模型设置」页同一条 RPC）：
/// - 只读：getView 列表、onDidChange 事件、连通性测试；
/// - 人格（standard-personal）供应商/模型：增删改、启停、排序。
/// 账号/套餐类供应商只读展示（连接切换到桌面端完成）。
class SettingsModelProviderPage extends StatefulWidget {
  const SettingsModelProviderPage({super.key});

  @override
  State<SettingsModelProviderPage> createState() =>
      _SettingsModelProviderPageState();
}

class _SettingsModelProviderPageState
    extends State<SettingsModelProviderPage> {
  ProviderSettingsClient? _client;
  ProviderSettingsView? _view;
  bool _loading = true;
  String? _error;
  final Set<String> _busy = <String>{};
  final Set<String> _expanded = <String>{};
  void Function()? _cancelEvents;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _attach();
    });
  }

  @override
  void dispose() {
    _cancelEvents?.call();
    super.dispose();
  }

  void _attach() {
    final bridge = AppStateScope.of(context).bridge;
    if (bridge == null) {
      setState(() {
        _loading = false;
        _error = '未连接电脑';
      });
      return;
    }
    final client = ProviderSettingsClient(bridge);
    _client = client;
    _cancelEvents = client.onDidChange((event) {
      if (!mounted || event is! Map) return;
      setState(() {
        _view = ProviderSettingsView((event).cast<String, dynamic>());
      });
    });
    unawaited(_load());
  }

  Future<void> _load({bool silent = false}) async {
    final client = _client;
    if (client == null) return;
    final gen = ++_loadGen;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final raw = await client.getView();
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _view = raw == null ? null : ProviderSettingsView(raw);
        _loading = false;
        _error = raw == null ? '桌面端未返回模型设置' : null;
      });
    } catch (e) {
      debugPrint('[model-settings] load failed: $e');
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _loading = false;
        _error = _humanize(e);
      });
    }
  }

  Future<void> _refresh() async {
    final client = _client;
    if (client == null) return;
    setState(() => _loading = true);
    try {
      final raw = await client.refresh();
      if (!mounted) return;
      setState(() {
        if (raw != null) _view = ProviderSettingsView(raw);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      TopNotice.show(message: '刷新失败：${_humanize(e)}');
    }
  }

  /// 写操作统一包装：串行、忙碌标记、错误提示、回包 view 落盘。
  Future<void> _write(
    String key,
    Future<Map<String, dynamic>?> Function(ProviderSettingsClient c) action,
  ) async {
    final client = _client;
    if (client == null || _busy.contains(key)) return;
    setState(() => _busy.add(key));
    try {
      final raw = await action(client);
      if (!mounted) return;
      if (raw != null && raw['providers'] is List) {
        setState(() => _view = ProviderSettingsView(raw));
      } else {
        await _load(silent: true);
      }
    } catch (e) {
      debugPrint('[model-settings] write failed ($key): $e');
      if (mounted) TopNotice.show(message: _humanize(e));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  String? get _workspacePath {
    final ws = AppStateScope.of(context).activeWorkspace;
    final p = ws?['workspacePath'];
    return p is String && p.trim().isNotEmpty ? p : null;
  }

  String? get _workspaceIdentity {
    final ws = AppStateScope.of(context).activeWorkspace;
    final id = ws?['workspaceIdentity'];
    return id is String && id.trim().isNotEmpty ? id : null;
  }

  Future<void> _testConnectivity(
    ProviderSettingsProvider provider,
    ProviderSettingsModel model,
  ) async {
    final client = _client;
    final path = _workspacePath;
    if (client == null) return;
    if (path == null) {
      TopNotice.show(message: '未打开工作区，无法测试连通性');
      return;
    }
    final key = 'conn:${provider.providerId}/${model.modelId}';
    if (_busy.contains(key)) return;
    setState(() => _busy.add(key));
    try {
      final res = await client.testModelConnectivity(
        providerId: provider.providerId,
        modelId: model.modelId,
        workspacePath: path,
        workspaceIdentity: _workspaceIdentity,
      );
      if (!mounted) return;
      final ok = res?['success'] == true;
      final error = res?['error'];
      final message = error is Map ? '${error['message'] ?? error['code']}' : '';
      TopNotice.show(message: ok ? '连通性测试通过' : '连通性测试失败：$message');
    } catch (e) {
      if (mounted) TopNotice.show(message: '连通性测试失败：${_humanize(e)}');
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: settingsPageBg(Theme.of(context).brightness),
      appBar: AppBar(
        title: const Text('模型设置', style: TextStyle(fontSize: AppType.uiLg)),
        backgroundColor: settingsPageBg(Theme.of(context).brightness),
        actions: [
          IconButton(
            key: const ValueKey('model-settings-refresh'),
            tooltip: tr('刷新'),
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: context.colors.border),
        ),
      ),
      body: _buildBody(context, isDark),
    );
  }

  Widget _buildBody(BuildContext context, bool isDark) {
    if (_loading && _view == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null && _view == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              style: TextStyle(
                fontSize: AppType.uiCaption,
                color: context.colors.destructive,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('model-settings-retry'),
              onPressed: () => _load(),
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('重试'),
            ),
          ],
        ),
      );
    }
    final view = _view;
    final allProviders = view?.providers ?? const <ProviderSettingsProvider>[];
    // 2026-12-10 用户拍板：只显示个人供应商——账号/内置供应商不在手机端
    // 展示（它们由桌面端与账号状态管理；providerOrder 即 standard-personal
    // 组的人个供应商集合）。
    final providers = view == null
        ? allProviders
        : [
            for (final p in allProviders)
              if (view.isPersonal(p.providerId)) p,
          ];
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        settingsGroupLabel(context, '供应商'),
        settingsGroupCard(context, isDark, [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '个人供应商与模型可增删改，与桌面端实时同步',
                    style: TextStyle(
                      fontSize: AppType.uiXs,
                      color: context.colors.foregroundSubtle,
                    ),
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('model-settings-add-provider'),
                  onPressed: _busy.contains('create') ? null : _addProvider,
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('添加供应商'),
                ),
              ],
            ),
          ),
        ]),
        const SizedBox(height: 8),
        if (providers.isEmpty)
          settingsGroupCard(context, isDark, [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  '还没有个人供应商，点右上角「添加供应商」',
                  style: TextStyle(
                    fontSize: AppType.uiCaption,
                    color: context.colors.foregroundSubtle,
                  ),
                ),
              ),
            ),
          ])
        else
          for (final p in providers) ...[
            _providerCard(context, isDark, view!, p),
            const SizedBox(height: 8),
          ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: TextStyle(
                fontSize: AppType.uiXs,
                color: context.colors.destructive,
              ),
            ),
          ),
      ],
    );
  }

  Widget _providerCard(
    BuildContext context,
    bool isDark,
    ProviderSettingsView view,
    ProviderSettingsProvider p,
  ) {
    final personal = view.isPersonal(p.providerId) || p.personalConfig != null;
    final expanded = _expanded.contains(p.providerId);
    final subtitle = p.apiType.isEmpty
        ? (p.executable ? '可用' : '不可用')
        : '${_apiFormatLabel(p.apiType)} · ${p.baseUrl}';
    return Container(
      key: ValueKey('model-provider-${p.providerId}'),
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: context.colors.border),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: () => setState(() {
              if (expanded) {
                _expanded.remove(p.providerId);
              } else {
                _expanded.add(p.providerId);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Row(
                children: [
                  Icon(
                    personal ? Icons.tune : Icons.devices_other_outlined,
                    size: 18,
                    color: p.executable
                        ? context.colors.foregroundSubtle
                        : context.colors.foregroundSubtlest,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.providerName,
                          translate: false,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppType.uiBase,
                            fontWeight: FontWeight.w500,
                            color: context.colors.foreground,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          translate: false,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppType.uiXs,
                            color: context.colors.foregroundSubtle,
                          ),
                        ),
                        if (p.issues.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              p.issues.join(' · '),
                              translate: false,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppType.uiXs,
                                color: context.colors.warning,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (personal)
                    SizedBox(
                      width: 40,
                      height: 32,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Switch(
                          key: ValueKey('model-provider-enabled-${p.providerId}'),
                          value: p.enabled,
                          onChanged: _busy.contains('provider:${p.providerId}')
                              ? null
                              : (v) => _setProviderEnabled(p, v),
                        ),
                      ),
                    ),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: context.colors.foregroundSubtle,
                  ),
                  if (personal)
                    IconButton(
                      key: ValueKey('model-provider-menu-${p.providerId}'),
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      tooltip: tr('更多'),
                      icon: Icon(
                        Icons.more_vert,
                        size: 18,
                        color: context.colors.foregroundSubtle,
                      ),
                      onPressed: () => _showProviderActions(view, p),
                    ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            Divider(height: 1, color: context.colors.border),
            for (final m in p.models)
              _modelRow(context, isDark, view, p, m, personal: personal),
            if (personal)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 8, 2),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: ValueKey('model-add-${p.providerId}'),
                    onPressed: _busy.contains('model-add:${p.providerId}')
                        ? null
                        : () => _addModel(view, p),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('添加模型'),
                  ),
                ),
              ),
            const SizedBox(height: 4),
          ],
        ],
      ),
    );
  }

  Widget _modelRow(
    BuildContext context,
    bool isDark,
    ProviderSettingsView view,
    ProviderSettingsProvider p,
    ProviderSettingsModel m, {
    required bool personal,
  }) {
    final open = m.selectable && m.enabled && p.executable;
    final connKey = 'conn:${p.providerId}/${m.modelId}';
    final toggleKey = 'model:${p.providerId}/${m.modelId}';
    return Padding(
      key: ValueKey('model-row-${p.providerId}/${m.modelId}'),
      padding: const EdgeInsets.fromLTRB(12, 2, 8, 2),
      child: Row(
        children: [
          const SizedBox(width: 28),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        m.modelId,
                        translate: false,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.uiCaption,
                          fontWeight: FontWeight.w500,
                          color: open
                              ? context.colors.foreground
                              : context.colors.foregroundSubtle,
                        ),
                      ),
                    ),
                    if (m.contextWindow > 0) ...[
                      const SizedBox(width: 6),
                      Text(
                        '${(m.contextWindow / 1000).round()}k',
                        translate: false,
                        style: TextStyle(
                          fontSize: AppType.uiXs,
                          color: context.colors.foregroundSubtlest,
                        ),
                      ),
                    ],
                    if (m.builtin) ...[
                      const SizedBox(width: 6),
                      Text(
                        '内置',
                        style: TextStyle(
                          fontSize: AppType.uiXs,
                          color: context.colors.foregroundSubtlest,
                        ),
                      ),
                    ],
                  ],
                ),
                if (m.issues.isNotEmpty)
                  Text(
                    m.issues.join(' · '),
                    translate: false,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.uiXs,
                      color: context.colors.warning,
                    ),
                  ),
              ],
            ),
          ),
          if (personal)
            SizedBox(
              width: 40,
              height: 32,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Switch(
                  key: ValueKey('model-enabled-${p.providerId}/${m.modelId}'),
                  value: m.enabled,
                  onChanged: _busy.contains(toggleKey)
                      ? null
                      : (v) => _setModelEnabled(p, m, v),
                ),
              ),
            ),
          SizedBox(
            width: 34,
            height: 34,
            child: IconButton(
              key: ValueKey('model-conn-${p.providerId}/${m.modelId}'),
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              tooltip: tr('连通性测试'),
              icon: _busy.contains(connKey)
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.8),
                    )
                  : Icon(
                      Icons.wifi_tethering,
                      size: 16,
                      color: context.colors.foregroundSubtle,
                    ),
              onPressed: _busy.contains(connKey)
                  ? null
                  : () => _testConnectivity(p, m),
            ),
          ),
          if (personal)
            SizedBox(
              width: 30,
              height: 34,
              child: IconButton(
                key: ValueKey('model-menu-${p.providerId}/${m.modelId}'),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
                tooltip: tr('更多'),
                icon: Icon(
                  Icons.more_vert,
                  size: 16,
                  color: context.colors.foregroundSubtlest,
                ),
                onPressed: () => _showModelActions(view, p, m),
              ),
            ),
        ],
      ),
    );
  }

  // ---- 写操作 ----

  Future<void> _setProviderEnabled(
    ProviderSettingsProvider p,
    bool enabled,
  ) async {
    await _write(
      'provider:${p.providerId}',
      (c) => c.savePersonalProviderOverlay(
        p.providerId,
        const {},
        options: {'enabled': enabled},
      ),
    );
  }

  Future<void> _setModelEnabled(
    ProviderSettingsProvider p,
    ProviderSettingsModel m,
    bool enabled,
  ) async {
    await _write(
      'model:${p.providerId}/${m.modelId}',
      (c) => c.setPersonalModelEnabled(p.providerId, m.modelId, enabled),
    );
  }

  Future<void> _addProvider() async {
    final result = await showDialog<_ProviderDraft>(
      context: context,
      builder: (_) => _ProviderEditorDialog(
        title: '添加供应商',
        apiTypes: _apiTypes,
      ),
    );
    if (result == null || !mounted) return;
    final client = _client;
    if (client == null) return;
    setState(() => _busy.add('create'));
    try {
      final created = await client.createPersonalProvider(
        providerName: result.name,
        initialConfig: buildProviderOverlay(
          apiType: result.apiType,
          baseUrl: result.baseUrl,
          apiKey: result.apiKey,
        ),
      );
      if (!mounted) return;
      if (created.view != null) {
        setState(() => _view = ProviderSettingsView(created.view!));
      } else {
        await _load(silent: true);
      }
      if (created.providerId.isNotEmpty) {
        setState(() => _expanded.add(created.providerId));
      }
    } catch (e) {
      debugPrint('[model-settings] create provider failed: $e');
      if (mounted) TopNotice.show(message: _humanize(e));
    } finally {
      if (mounted) setState(() => _busy.remove('create'));
    }
  }

  Future<void> _editProvider(ProviderSettingsProvider p) async {
    final result = await showDialog<_ProviderDraft>(
      context: context,
      builder: (_) => _ProviderEditorDialog(
        title: '编辑供应商',
        apiTypes: _apiTypes,
        initialName: p.providerName,
        initialApiType: p.apiType.isEmpty ? null : p.apiType,
        initialBaseUrl: p.baseUrl,
        hasApiKey: p.hasApiKey,
      ),
    );
    if (result == null || !mounted) return;
    await _write(
      'provider:${p.providerId}',
      (c) => c.savePersonalProviderOverlay(
        p.providerId,
        buildProviderOverlay(
          apiType: result.apiType,
          baseUrl: result.baseUrl,
          apiKey: result.apiKey,
        ),
        options: {'providerName': result.name},
      ),
    );
  }

  Future<void> _deleteProvider(ProviderSettingsProvider p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.colors.card,
        surfaceTintColor: Colors.transparent,
        title: const Text('删除供应商？'),
        content: Text(
          '将删除「${p.providerName}」及其全部人格模型；使用该供应商的会话需要重新选择模型。',
          translate: false,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('model-provider-delete-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: ctx.colors.destructive,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _write(
      'provider:${p.providerId}',
      (c) => c.deletePersonalProvider(p.providerId),
    );
  }

  Future<void> _reorderProvider(ProviderSettingsView view, String id, int delta) async {
    final order = [...view.personalOrder];
    final i = order.indexOf(id);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= order.length) return;
    final moved = order.removeAt(i);
    order.insert(j, moved);
    await _write(
      'reorder-providers',
      (c) => c.reorderPersonalProviders(order),
    );
  }

  Future<void> _addModel(
    ProviderSettingsView view,
    ProviderSettingsProvider p,
  ) async {
    final result = await showDialog<_ModelDraft>(
      context: context,
      builder: (_) => const _ModelEditorDialog(title: '添加模型'),
    );
    if (result == null || !mounted) return;
    await _write(
      'model-add:${p.providerId}',
      (c) => c.addPersonalModel(
        p.providerId,
        result.modelId,
        buildModelConfigDraft(
          contextWindow: result.contextWindow,
          maxOutputTokens: result.maxOutputTokens,
          supportsImage: result.supportsImage,
          supportsVideo: result.supportsVideo,
          supportsPdf: result.supportsPdf,
        ),
      ),
    );
  }

  bool _supports(ProviderSettingsModel m, String key) {
    final fmt = ((m.effectiveConfig['properties'] as Map?)?['inputFormat']);
    return fmt is Map && fmt[key] == true;
  }

  /// 编辑人格模型的配置（官方 savePersonalModelDraft）：上下文窗口、
  /// 最大输出、输入能力。modelId 在此对话框内只读（改名走专用菜单）。
  /// 保存后该模型为手动配置（useRecommendedConfig=false，不再自动跟随
  /// 桌面推荐配置）。
  Future<void> _editModelConfig(
    ProviderSettingsView view,
    ProviderSettingsProvider p,
    ProviderSettingsModel m,
  ) async {
    final optionSpecs = m.effectiveConfig['optionSpecs'];
    final maxOut = optionSpecs is Map
        ? (((optionSpecs['maxOutputTokens'] as Map?)?['max']) as num?)
              ?.toInt()
        : null;
    final result = await showDialog<_ModelDraft>(
      context: context,
      builder: (_) => _ModelEditorDialog(
        title: '编辑模型配置',
        initialModelId: m.modelId,
        lockModelId: true,
        initialContextWindow: m.contextWindow > 0 ? m.contextWindow : null,
        initialMaxOutput: maxOut,
        initialImage: _supports(m, 'supportsImage'),
        initialVideo: _supports(m, 'supportsVideo'),
        initialPdf: _supports(m, 'supportsPdf'),
        manualConfigHint: true,
      ),
    );
    if (result == null || !mounted) return;
    await _write(
      'model:${p.providerId}/${m.modelId}',
      (c) => c.savePersonalModelDraft({
        'providerId': p.providerId,
        'originalModelId': m.modelId,
        'nextModelId': m.modelId,
        'personalConfig': buildModelConfigDraft(
          enabled: m.enabled,
          contextWindow: result.contextWindow,
          maxOutputTokens: result.maxOutputTokens,
          supportsImage: result.supportsImage,
          supportsVideo: result.supportsVideo,
          supportsPdf: result.supportsPdf,
        ),
        'basedOnRevision': view.revision,
        'useRecommendedConfig': false,
      }),
    );
  }

  Future<void> _renameModel(
    ProviderSettingsProvider p,
    ProviderSettingsModel m,
  ) async {
    // controller 托管在独立 StatefulWidget（退出过渡结束才 dispose）——
    // 在调用侧 pop 后立即 dispose 会撞 exiting 路由重绘已销毁 controller。
    final next = await showDialog<String>(
      context: context,
      builder: (_) => _RenameModelDialog(initial: m.modelId),
    );
    if (next == null || next.isEmpty || next == m.modelId || !mounted) return;
    await _write(
      'model:${p.providerId}/${m.modelId}',
      (c) => c.renamePersonalModel(p.providerId, m.modelId, next),
    );
  }

  Future<void> _deleteModel(
    ProviderSettingsProvider p,
    ProviderSettingsModel m,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.colors.card,
        surfaceTintColor: Colors.transparent,
        title: const Text('删除模型？'),
        content: Text(
          '将从「${p.providerName}」移除模型「${m.modelId}」。',
          translate: false,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('model-delete-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: ctx.colors.destructive,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _write(
      'model:${p.providerId}/${m.modelId}',
      (c) => c.deletePersonalModel(p.providerId, m.modelId),
    );
  }

  Future<void> _reorderModel(
    ProviderSettingsProvider p,
    ProviderSettingsModel m,
    int delta,
  ) async {
    final ids = [for (final x in p.models) x.modelId];
    final i = ids.indexOf(m.modelId);
    final j = i + delta;
    if (i < 0 || j < 0 || j >= ids.length) return;
    final moved = ids.removeAt(i);
    ids.insert(j, moved);
    await _write(
      'model:${p.providerId}/${m.modelId}',
      (c) => c.reorderPersonalModels(p.providerId, ids),
    );
  }

  void _showProviderActions(ProviderSettingsView view, ProviderSettingsProvider p) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.colors.card,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('model-provider-edit'),
              leading: const Icon(Icons.edit_outlined, size: 20),
              title: const Text('编辑供应商'),
              onTap: () {
                Navigator.pop(ctx);
                _editProvider(p);
              },
            ),
            ListTile(
              key: const ValueKey('model-provider-move-up'),
              leading: const Icon(Icons.arrow_upward, size: 20),
              title: const Text('上移'),
              onTap: () {
                Navigator.pop(ctx);
                _reorderProvider(view, p.providerId, -1);
              },
            ),
            ListTile(
              key: const ValueKey('model-provider-move-down'),
              leading: const Icon(Icons.arrow_downward, size: 20),
              title: const Text('下移'),
              onTap: () {
                Navigator.pop(ctx);
                _reorderProvider(view, p.providerId, 1);
              },
            ),
            ListTile(
              key: const ValueKey('model-provider-delete'),
              leading: Icon(
                Icons.delete_outline,
                size: 20,
                color: context.colors.destructive,
              ),
              title: Text(
                '删除供应商',
                style: TextStyle(color: context.colors.destructive),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _deleteProvider(p);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showModelActions(
    ProviderSettingsView view,
    ProviderSettingsProvider p,
    ProviderSettingsModel m,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.colors.card,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('model-edit-config'),
              leading: const Icon(Icons.tune, size: 20),
              title: const Text('编辑模型配置'),
              onTap: () {
                Navigator.pop(ctx);
                _editModelConfig(view, p, m);
              },
            ),
            ListTile(
              key: const ValueKey('model-rename'),
              leading: const Icon(Icons.drive_file_rename_outline, size: 20),
              title: const Text('重命名模型 ID'),
              onTap: () {
                Navigator.pop(ctx);
                _renameModel(p, m);
              },
            ),
            ListTile(
              key: const ValueKey('model-move-up'),
              leading: const Icon(Icons.arrow_upward, size: 20),
              title: const Text('上移'),
              onTap: () {
                Navigator.pop(ctx);
                _reorderModel(p, m, -1);
              },
            ),
            ListTile(
              key: const ValueKey('model-move-down'),
              leading: const Icon(Icons.arrow_downward, size: 20),
              title: const Text('下移'),
              onTap: () {
                Navigator.pop(ctx);
                _reorderModel(p, m, 1);
              },
            ),
            ListTile(
              key: const ValueKey('model-delete'),
              leading: Icon(
                Icons.delete_outline,
                size: 20,
                color: context.colors.destructive,
              ),
              title: Text(
                '删除模型',
                style: TextStyle(color: context.colors.destructive),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _deleteModel(p, m);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// apiFormat 枚举（官方 `vke`）：值 → 展示名。
const _apiTypes = <(String, String)>[
  ('anthropic-messages', 'Anthropic Messages'),
  ('openai-chat-completions', 'OpenAI Chat Completions'),
  ('openai-responses', 'OpenAI Responses'),
  ('google-interactions', 'Google Interactions'),
  ('google-generative-ai', 'Google Generative AI'),
];

String _apiFormatLabel(String type) {
  for (final (value, label) in _apiTypes) {
    if (value == type) return label;
  }
  return type;
}

String _humanize(Object e) {
  final text = '$e';
  // RPC 错误通常带 message；去掉 StateError 前缀噪声。
  final i = text.indexOf('：');
  if (i > 0 && i < text.length - 1) return text.substring(i + 1);
  final j = text.indexOf(': ');
  if (j > 0 && j < text.length - 2) return text.substring(j + 2);
  return text;
}

class _RenameModelDialog extends StatefulWidget {
  const _RenameModelDialog({required this.initial});

  final String initial;

  @override
  State<_RenameModelDialog> createState() => _RenameModelDialogState();
}

class _RenameModelDialogState extends State<_RenameModelDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: context.colors.card,
      surfaceTintColor: Colors.transparent,
      title: const Text('重命名模型 ID'),
      content: TextField(
        key: const ValueKey('model-rename-input'),
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(hintText: 'model-id'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('model-rename-confirm'),
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _ProviderDraft {
  const _ProviderDraft({
    required this.name,
    required this.apiType,
    required this.baseUrl,
    required this.apiKey,
  });

  final String name;
  final String apiType;
  final String baseUrl;
  final String apiKey;
}

class _ProviderEditorDialog extends StatefulWidget {
  const _ProviderEditorDialog({
    required this.title,
    required this.apiTypes,
    this.initialName,
    this.initialApiType,
    this.initialBaseUrl,
    this.hasApiKey = false,
  });

  final String title;
  final List<(String, String)> apiTypes;
  final String? initialName;
  final String? initialApiType;
  final String? initialBaseUrl;
  final bool hasApiKey;

  @override
  State<_ProviderEditorDialog> createState() => _ProviderEditorDialogState();
}

class _ProviderEditorDialogState extends State<_ProviderEditorDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.initialName ?? '');
  late final TextEditingController _baseUrl =
      TextEditingController(text: widget.initialBaseUrl ?? '');
  final TextEditingController _apiKey = TextEditingController();
  late String _apiType = widget.initialApiType ?? widget.apiTypes.first.$1;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _baseUrl.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final baseUrl = _baseUrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写供应商名称');
      return;
    }
    if (!baseUrl.startsWith('http://') && !baseUrl.startsWith('https://')) {
      setState(() => _error = 'Base URL 需以 http:// 或 https:// 开头');
      return;
    }
    Navigator.pop(
      context,
      _ProviderDraft(
        name: name,
        apiType: _apiType,
        baseUrl: baseUrl,
        apiKey: _apiKey.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: context.colors.card,
      surfaceTintColor: Colors.transparent,
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('model-provider-name'),
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(hintText: '供应商名称'),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const ValueKey('model-provider-api-type'),
              initialValue: _apiType,
              decoration: const InputDecoration(labelText: 'API 格式'),
              items: [
                for (final (value, label) in widget.apiTypes)
                  DropdownMenuItem(
                    value: value,
                    child: Text(label, style: const TextStyle(fontSize: 13)),
                  ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _apiType = v);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('model-provider-base-url'),
              controller: _baseUrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                hintText: 'https://api.example.com/v1',
                labelText: 'Base URL',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('model-provider-api-key'),
              controller: _apiKey,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'API Key',
                hintText: widget.hasApiKey ? '已配置，留空保持不变' : '可稍后填写',
              ),
            ),
            if (widget.hasApiKey)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  'API Key 会经中继写入电脑端，与官方 Web 远端同契约。',
                  style: TextStyle(
                    fontSize: AppType.uiXs,
                    color: context.colors.foregroundSubtle,
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(
                    fontSize: AppType.uiXs,
                    color: context.colors.destructive,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('model-provider-save'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _ModelDraft {
  const _ModelDraft({
    required this.modelId,
    required this.contextWindow,
    this.maxOutputTokens,
    this.supportsImage = false,
    this.supportsVideo = false,
    this.supportsPdf = false,
  });

  final String modelId;
  final int contextWindow;
  final int? maxOutputTokens;
  final bool supportsImage;
  final bool supportsVideo;
  final bool supportsPdf;
}

class _ModelEditorDialog extends StatefulWidget {
  const _ModelEditorDialog({
    required this.title,
    this.initialModelId,
    this.lockModelId = false,
    this.initialContextWindow,
    this.initialMaxOutput,
    this.initialImage = false,
    this.initialVideo = false,
    this.initialPdf = false,
    this.manualConfigHint = false,
  });

  final String title;
  final String? initialModelId;
  final bool lockModelId;
  final int? initialContextWindow;
  final int? initialMaxOutput;
  final bool initialImage;
  final bool initialVideo;
  final bool initialPdf;
  final bool manualConfigHint;

  @override
  State<_ModelEditorDialog> createState() => _ModelEditorDialogState();
}

class _ModelEditorDialogState extends State<_ModelEditorDialog> {
  late final TextEditingController _modelId =
      TextEditingController(text: widget.initialModelId ?? '');
  late final TextEditingController _contextWindow = TextEditingController(
    text: '${widget.initialContextWindow ?? 200000}',
  );
  late final TextEditingController _maxOutput = TextEditingController(
    text: widget.initialMaxOutput == null ? '' : '${widget.initialMaxOutput}',
  );
  late bool _image = widget.initialImage;
  late bool _video = widget.initialVideo;
  late bool _pdf = widget.initialPdf;
  String? _error;

  @override
  void dispose() {
    _modelId.dispose();
    _contextWindow.dispose();
    _maxOutput.dispose();
    super.dispose();
  }

  void _submit() {
    final id = _modelId.text.trim();
    final cw = int.tryParse(_contextWindow.text.trim());
    final maxOut = int.tryParse(_maxOutput.text.trim());
    if (id.isEmpty) {
      setState(() => _error = '请填写模型 ID');
      return;
    }
    if (cw == null || cw <= 0) {
      setState(() => _error = '上下文窗口需为正整数（token）');
      return;
    }
    Navigator.pop(
      context,
      _ModelDraft(
        modelId: id,
        contextWindow: cw,
        maxOutputTokens: maxOut != null && maxOut > 0 ? maxOut : null,
        supportsImage: _image,
        supportsVideo: _video,
        supportsPdf: _pdf,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: context.colors.card,
      surfaceTintColor: Colors.transparent,
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('model-add-id'),
              controller: _modelId,
              autofocus: !widget.lockModelId,
              readOnly: widget.lockModelId,
              decoration: const InputDecoration(hintText: 'model-id'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('model-add-context-window'),
              controller: _contextWindow,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '上下文窗口（token）',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('model-add-max-output'),
              controller: _maxOutput,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '最大输出（token，可空）',
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '输入能力',
              style: TextStyle(
                fontSize: AppType.uiXs,
                color: context.colors.foregroundSubtle,
              ),
            ),
            SwitchListTile(
              value: _image,
              onChanged: (v) => setState(() => _image = v),
              dense: true,
              title: const Text('图片', style: TextStyle(fontSize: AppType.uiCaption)),
            ),
            SwitchListTile(
              value: _video,
              onChanged: (v) => setState(() => _video = v),
              dense: true,
              title: const Text('视频', style: TextStyle(fontSize: AppType.uiCaption)),
            ),
            SwitchListTile(
              value: _pdf,
              onChanged: (v) => setState(() => _pdf = v),
              dense: true,
              title: const Text('PDF', style: TextStyle(fontSize: AppType.uiCaption)),
            ),
            if (widget.manualConfigHint)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '保存后该模型使用手动配置（不再自动跟随桌面推荐配置）',
                  style: TextStyle(
                    fontSize: AppType.uiXs,
                    color: context.colors.foregroundSubtle,
                  ),
                ),
              ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(
                  fontSize: AppType.uiXs,
                  color: context.colors.destructive,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('model-add-save'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}
