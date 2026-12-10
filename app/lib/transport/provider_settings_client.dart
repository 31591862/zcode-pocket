import 'channel_client.dart';
import 'companion_client.dart' show BridgeSession;

/// 官方 ProviderSettings（远程 RPC v1 契约）客户端。
///
/// 契约来源：桌面端 `provider-settings` 通道（`ProviderSettingsFacade`），
/// 官方 web 端「模型设置」页与本客户端走同一套方法——桌面端对
/// `web-remote-replayable` 客户端开放该通道（`resolveWindowHostServiceExposurePolicy`
/// 的 allowedChannels 含 ProviderSettings）。
///
/// 方法面（与官方 facade 一致）：
/// - 读：`getView`、`refresh`、`resolveModelConfig`、`onDidChange` 事件；
/// - 人格供应商：`createPersonalProvider` / `savePersonalProviderOverlay` /
///   `deletePersonalProvider` / `reorderPersonalProviders`；
/// - 人格模型：`addPersonalModel` / `renamePersonalModel`（改 modelId）/
///   `deletePersonalModel` / `savePersonalModelDraft` /
///   `setPersonalModelEnabled` / `reorderPersonalModels`；
/// - `testModelConnectivity`（需要 workspacePath）。
///
/// 写方法的回包是**更新后的整份 view**（官方 facade 写后即 getView），
/// 调用方可直接落盘、省一次往返。
class ProviderSettingsClient {
  ProviderSettingsClient(this.bridge);

  final BridgeSession bridge;
  ChannelClient get _channels => bridge.channels;

  static const _timeout = Duration(seconds: 30);

  Future<Map<String, dynamic>?> getView() async {
    final res = await _channels.call(
      Channels.providerSettings,
      'getView',
      const [],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  Future<Map<String, dynamic>?> refresh({String reason = 'pocket-model-settings'}) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'refresh',
      [reason],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  /// 创建人格供应商；返回 `(providerId, view?)`。
  Future<({String providerId, Map<String, dynamic>? view})>
  createPersonalProvider({
    required String providerName,
    Map<String, dynamic>? initialConfig,
    String? templateId,
    String locale = 'zh-CN',
  }) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'createPersonalProvider',
      [
        {
          'providerName': providerName,
          'locale': locale,
          if (templateId != null) 'templateId': templateId,
          if (initialConfig != null) 'initialConfig': initialConfig,
        },
      ],
      timeout: _timeout,
    );
    final map = _asMap(res) ?? const {};
    final view = map['view'];
    return (
      providerId: '${map['providerId'] ?? ''}',
      view: view is Map ? view.cast<String, dynamic>() : null,
    );
  }

  /// 保存人格供应商覆盖（局部字段：api/access/visibility/logo…）。
  /// [options] 可带 providerName / enabled / templateId。
  Future<Map<String, dynamic>?> savePersonalProviderOverlay(
    String providerId,
    Map<String, dynamic> overlay, {
    Map<String, dynamic>? options,
  }) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'savePersonalProviderOverlay',
      [providerId, overlay, ?options],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  Future<Map<String, dynamic>?> deletePersonalProvider(String providerId) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'deletePersonalProvider',
      [providerId],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  Future<Map<String, dynamic>?> reorderPersonalProviders(
    List<String> providerIds,
  ) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'reorderPersonalProviders',
      [providerIds],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  Future<Map<String, dynamic>?> reorderPersonalModels(
    String providerId,
    List<String> modelIds,
  ) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'reorderPersonalModels',
      [providerId, modelIds],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  Future<Map<String, dynamic>?> addPersonalModel(
    String providerId,
    String modelId,
    Map<String, dynamic> draft, {
    Map<String, dynamic>? options,
  }) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'addPersonalModel',
      [providerId, modelId, draft, ?options],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  /// 重命名人格模型的 modelId（官方 rename 语义即改 id，不是改显示名）。
  Future<Map<String, dynamic>?> renamePersonalModel(
    String providerId,
    String fromModelId,
    String toModelId,
  ) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'renamePersonalModel',
      [providerId, fromModelId, toModelId],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  Future<Map<String, dynamic>?> deletePersonalModel(
    String providerId,
    String modelId,
  ) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'deletePersonalModel',
      [providerId, modelId],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  /// 官方模型草稿保存（编辑模型：改名 + 配置 + 是否沿用推荐配置）。
  /// 参数形状见桌面 facade `savePersonalModelDraft`：
  /// {providerId, originalModelId, nextModelId, personalConfig,
  ///  basedOnRevision, useRecommendedConfig}。
  Future<Map<String, dynamic>?> savePersonalModelDraft(
    Map<String, dynamic> draft,
  ) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'savePersonalModelDraft',
      [draft],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  Future<Map<String, dynamic>?> setPersonalModelEnabled(
    String providerId,
    String modelId,
    bool enabled,
  ) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'setPersonalModelEnabled',
      [providerId, modelId, enabled],
      timeout: _timeout,
    );
    return _asMap(res);
  }

  /// 连通性测试（桌面端执行；需 workspacePath 定位工作区上下文）。
  Future<Map<String, dynamic>?> testModelConnectivity({
    required String providerId,
    required String modelId,
    required String workspacePath,
    String? workspaceIdentity,
  }) async {
    final res = await _channels.call(
      Channels.providerSettings,
      'testModelConnectivity',
      [
        {
          'providerId': providerId,
          'modelId': modelId,
          'workspacePath': workspacePath,
          if (workspaceIdentity != null && workspaceIdentity.isNotEmpty)
            'workspaceIdentity': workspaceIdentity,
        },
      ],
      timeout: const Duration(seconds: 45),
    );
    return _asMap(res);
  }

  /// 变更事件（官方 `onDidChange(view)`）：返回取消订阅函数。
  void Function() onDidChange(void Function(dynamic event) onEvent) {
    return _channels.addEventListener(
      Channels.providerSettings,
      'onDidChange',
      onEvent,
    );
  }

  static Map<String, dynamic>? _asMap(dynamic res) =>
      res is Map ? res.cast<String, dynamic>() : null;
}

/// 官方 getView 的宽松投影（桌面版本演进时字段缺失不炸页面）。
class ProviderSettingsView {
  ProviderSettingsView(this.raw)
    : revision = '${raw['revision'] ?? ''}',
      providers = [
        for (final p in (raw['providers'] as List?) ?? const [])
          if (p is Map) ProviderSettingsProvider(p.cast<String, dynamic>()),
      ],
      personalOrder = [
        for (final id in (raw['providerOrder'] as List?) ?? const [])
          '$id',
      ],
      templates = [
        for (final t in (raw['providerTemplates'] as List?) ?? const [])
          if (t is Map)
            (
              id: '${t['templateId'] ?? ''}',
              name: '${(t['templateNameMap'] as Map?)?['zh-CN'] ?? t['templateId'] ?? ''}',
            ),
      ];

  final Map<String, dynamic> raw;
  final String revision;
  final List<ProviderSettingsProvider> providers;

  /// 人格供应商排序（view.providerOrder，仅 standard-personal 组）。
  final List<String> personalOrder;

  /// 供应商模板（从目录添加人格供应商时用）。
  final List<({String id, String name})> templates;

  bool isPersonal(String providerId) => personalOrder.contains(providerId);
}

class ProviderSettingsProvider {
  ProviderSettingsProvider(this.raw)
    : providerId = '${raw['providerId'] ?? ''}',
      providerName = '${raw['providerName'] ?? raw['providerId'] ?? ''}',
      templateId = '${raw['templateId'] ?? ''}',
      enabled = raw['enabled'] != false,
      executable = raw['executable'] == true,
      issues = _issuesOf(raw['issues']),
      effectiveConfig = (raw['effectiveConfig'] is Map)
          ? (raw['effectiveConfig'] as Map).cast<String, dynamic>()
          : const {},
      personalConfig = (raw['personalConfig'] is Map)
          ? (raw['personalConfig'] as Map).cast<String, dynamic>()
          : null,
      models = [
        for (final m in (raw['models'] as List?) ?? const [])
          if (m is Map) ProviderSettingsModel(m.cast<String, dynamic>()),
      ];

  final Map<String, dynamic> raw;
  final String providerId;
  final String providerName;
  final String templateId;
  final bool enabled;
  final bool executable;
  final List<String> issues;
  final Map<String, dynamic> effectiveConfig;
  final Map<String, dynamic>? personalConfig;
  final List<ProviderSettingsModel> models;

  String get apiType => '${(effectiveConfig['api'] as Map?)?['type'] ?? ''}';
  String get baseUrl => '${(effectiveConfig['api'] as Map?)?['baseUrl'] ?? ''}';

  /// 是否已配置个人 API key（只看有无，不读取明文——view 里可能带
  /// 明文 key，手机端不展示、不回传）。
  bool get hasApiKey {
    final access = personalConfig?['access'];
    if (access is! Map) return false;
    final key = access['apiKey'];
    return key is String && key.trim().isNotEmpty;
  }
}

class ProviderSettingsModel {
  ProviderSettingsModel(this.raw)
    : modelId = '${raw['modelId'] ?? ''}',
      builtin = raw['builtin'] == true,
      enabled = raw['enabled'] != false,
      executable = raw['executable'] == true,
      selectable = raw['selectable'] != false,
      issues = _issuesOf(raw['issues']),
      effectiveConfig = (raw['effectiveConfig'] is Map)
          ? (raw['effectiveConfig'] as Map).cast<String, dynamic>()
          : const {};

  final Map<String, dynamic> raw;
  final String modelId;
  final bool builtin;
  final bool enabled;
  final bool executable;
  final bool selectable;
  final List<String> issues;
  final Map<String, dynamic> effectiveConfig;

  int get contextWindow =>
      ((effectiveConfig['properties'] as Map?)?['contextWindow'] as num?)?.toInt() ??
      0;
}

List<String> _issuesOf(dynamic raw) {
  final list = raw is List ? raw : const [];
  return [
    for (final i in list)
      if (i is Map) '${i['code'] ?? i['message'] ?? i}' else '$i',
  ];
}

/// 模型配置草稿（官方 `savePersonalModelDraft.personalConfig` /
/// `addPersonalModel` 的 manual-provider-model 子集）：
/// properties.contextWindow / inputFormat(supportsImage|Video|Pdf)、
/// optionSpecs.maxOutputTokens.max。其余字段走桌面端推荐默认。
Map<String, dynamic> buildModelConfigDraft({
  required int contextWindow,
  int? maxOutputTokens,
  bool enabled = true,
  bool supportsImage = false,
  bool supportsVideo = false,
  bool supportsPdf = false,
}) {
  return {
    'enabled': enabled,
    'properties': {
      'contextWindow': contextWindow,
      if (supportsImage || supportsVideo || supportsPdf)
        'inputFormat': {
          if (supportsImage) 'supportsImage': true,
          if (supportsVideo) 'supportsVideo': true,
          if (supportsPdf) 'supportsPdf': true,
        },
    },
    if (maxOutputTokens != null && maxOutputTokens > 0)
      'optionSpecs': {
        'maxOutputTokens': {'max': maxOutputTokens},
      },
  };
}

/// Provider 覆盖（官方 Ha 子集）：api={type,baseUrl}、access(api-key)。
Map<String, dynamic> buildProviderOverlay({
  required String apiType,
  required String baseUrl,
  String? apiKey,
}) {
  return {
    'api': {'type': apiType, 'baseUrl': baseUrl},
    if (apiKey != null && apiKey.isNotEmpty)
      'access': {'type': 'api-key', 'apiKey': apiKey},
  };
}
