import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zcode_pocket/core/theme.dart';
import 'package:zcode_pocket/state/app_state.dart';
import 'package:zcode_pocket/state/app_state_scope.dart';
import 'package:zcode_pocket/transport/channel_client.dart';
import 'package:zcode_pocket/transport/companion_client.dart';
import 'package:zcode_pocket/transport/rpc_frame_transport.dart';
import 'package:zcode_pocket/ui/settings_model_provider_page.dart';

/// 模型设置页（ProviderSettings 一期与二期）：只读渲染、启停、连通性测试、
/// 供应商/模型的增删改与排序都走 `provider-settings` 通道——夹具记录
/// 每次 RPC 的入参，并按桌面「写后回 view」的契约返回更新后的 view。
class _FixChannel extends ChannelClient {
  _FixChannel() : super(sendBody: (_) {});

  final calls = <(String, List<Object?>)>[];
  Map<String, dynamic> view = _seedView();

  (String, List<Object?>) get last => calls.last;

  static Map<String, dynamic> _seedView() => {
    'revision': 'r1',
    'providerOrder': ['prov-a'],
    'providerTemplates': [],
    'providers': [
      {
        'providerId': 'prov-a',
        'providerName': '我的供应商',
        'enabled': true,
        'executable': true,
        'issues': [],
        'effectiveConfig': {
          'api': {
            'type': 'openai-chat-completions',
            'baseUrl': 'https://api.example.com/v1',
          },
        },
        'personalConfig': {
          'api': {
            'type': 'openai-chat-completions',
            'baseUrl': 'https://api.example.com/v1',
          },
        },
        'models': [
          {
            'modelId': 'model-x',
            'enabled': true,
            'executable': true,
            'selectable': true,
            'builtin': false,
            'issues': [],
            'effectiveConfig': {
              'properties': {'contextWindow': 200000},
            },
          },
        ],
      },
      {
        'providerId': 'account:main',
        'providerName': '智谱账号',
        'enabled': true,
        'executable': true,
        'issues': [],
        'effectiveConfig': {
          'api': {'type': 'anthropic-messages', 'baseUrl': 'https://zcode.z.ai'},
        },
        'models': [],
      },
    ],
  };

  @override
  Future<dynamic> call(
    String channel,
    String method,
    List<Object?> args, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method, args));
    switch (method) {
      case 'getView':
        return view;
      case 'refresh':
        return view;
      case 'createPersonalProvider':
        return {
          'providerId': 'prov-new',
          'view': view,
        };
      case 'testModelConnectivity':
        return {'success': true};
      default:
        return view;
    }
  }
}

class _FixBridge implements BridgeSession {
  _FixBridge(this.channel);

  final _FixChannel channel;
  @override
  Map<String, dynamic>? get projectIntent => null;
  @override
  Map<String, dynamic>? get taskIntent => null;
  @override
  final ValueNotifier<String?> degraded = ValueNotifier(null);
  @override
  final ValueNotifier<int> recovered = ValueNotifier(0);
  @override
  Future<void> waitHealthy({
    Duration timeout = const Duration(seconds: 45),
  }) async {}
  @override
  Map<String, dynamic> get bridge => const {};
  @override
  RpcFrameTransport get transport => throw UnimplementedError();
  @override
  ChannelClient get channels => channel;
  @override
  String? get workspaceKey => 'ws-model-settings';
  @override
  String? get initialTaskId => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FixApp extends AppState {
  _FixApp(this.bridge);

  @override
  final BridgeSession bridge;
  @override
  Map<String, dynamic>? get activeWorkspace => const {
    'workspacePath': '/example-workspace',
    'workspaceIdentity': 'ws-model-settings',
  };
}

Future<_FixChannel> _pumpPage(WidgetTester tester) async {
  final channel = _FixChannel();
  final app = _FixApp(_FixBridge(channel));
  await tester.pumpWidget(
    AppStateScope(
      app: app,
      child: MaterialApp(
        theme: buildAppTheme(),
        home: const SettingsModelProviderPage(),
      ),
    ),
  );
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return channel;
}

Future<void> _expandProvider(WidgetTester tester, String id) async {
  await tester.tap(find.byKey(ValueKey('model-provider-$id')));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('渲染：只显示个人供应商（账号/内置不展示）；展开出模型', (tester) async {
    await _pumpPage(tester);
    expect(find.text('我的供应商'), findsOneWidget);
    expect(
      find.text('智谱账号'),
      findsNothing,
      reason: '2026-12-10 拍板：账号与内置供应商不在手机端展示',
    );
    expect(
      find.byKey(const ValueKey('model-provider-enabled-prov-a')),
      findsOneWidget,
      reason: '个人供应商有启停开关',
    );
    expect(
      find.byKey(const ValueKey('model-provider-enabled-account:main')),
      findsNothing,
    );
    await _expandProvider(tester, 'prov-a');
    expect(find.text('model-x'), findsOneWidget);
    expect(find.text('200k'), findsOneWidget, reason: '上下文窗口摘要');
    expect(find.textContaining('OpenAI Chat Completions'), findsOneWidget);
  });

  testWidgets('模型启停走 setPersonalModelEnabled', (tester) async {
    final channel = await _pumpPage(tester);
    await _expandProvider(tester, 'prov-a');
    await tester.tap(
      find.byKey(const ValueKey('model-enabled-prov-a/model-x')),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(channel.last.$1, 'setPersonalModelEnabled');
    expect(channel.last.$2, ['prov-a', 'model-x', false]);
  });

  testWidgets('连通性测试带上工作区并提示通过', (tester) async {
    final channel = await _pumpPage(tester);
    await _expandProvider(tester, 'prov-a');
    await tester.tap(find.byKey(const ValueKey('model-conn-prov-a/model-x')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(channel.last.$1, 'testModelConnectivity');
    final arg = (channel.last.$2.first as Map).cast<String, dynamic>();
    expect(arg['providerId'], 'prov-a');
    expect(arg['modelId'], 'model-x');
    expect(arg['workspacePath'], '/example-workspace');
    expect(find.text('连通性测试通过'), findsOneWidget);
  });

  testWidgets('添加供应商：名称/api 格式/baseUrl 进入 createPersonalProvider', (
    tester,
  ) async {
    final channel = await _pumpPage(tester);
    await tester.tap(
      find.byKey(const ValueKey('model-settings-add-provider')),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.enterText(
      find.byKey(const ValueKey('model-provider-name')),
      '新供应商',
    );
    await tester.enterText(
      find.byKey(const ValueKey('model-provider-base-url')),
      'https://api.new.example/v1',
    );
    await tester.tap(find.byKey(const ValueKey('model-provider-save')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(channel.last.$1, 'createPersonalProvider');
    final arg = (channel.last.$2.first as Map).cast<String, dynamic>();
    expect(arg['providerName'], '新供应商');
    final initial = (arg['initialConfig'] as Map).cast<String, dynamic>();
    expect((initial['api'] as Map)['type'], 'anthropic-messages');
    expect((initial['api'] as Map)['baseUrl'], 'https://api.new.example/v1');
  });

  testWidgets('添加模型：contextWindow 与输入能力进入 addPersonalModel', (
    tester,
  ) async {
    final channel = await _pumpPage(tester);
    await _expandProvider(tester, 'prov-a');
    await tester.tap(find.byKey(const ValueKey('model-add-prov-a')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.enterText(
      find.byKey(const ValueKey('model-add-id')),
      'model-y',
    );
    await tester.enterText(
      find.byKey(const ValueKey('model-add-context-window')),
      '120000',
    );
    await tester.tap(find.byKey(const ValueKey('model-add-save')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(channel.last.$1, 'addPersonalModel');
    final args = channel.last.$2;
    expect(args[0], 'prov-a');
    expect(args[1], 'model-y');
    final draft = (args[2] as Map).cast<String, dynamic>();
    expect(
      ((draft['properties'] as Map)['contextWindow'] as num).toInt(),
      120000,
    );
  });

  testWidgets('删除供应商：菜单 → 确认 → deletePersonalProvider', (tester) async {
    final channel = await _pumpPage(tester);
    await tester.tap(
      find.byKey(const ValueKey('model-provider-menu-prov-a')),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const ValueKey('model-provider-delete')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(
      find.byKey(const ValueKey('model-provider-delete-confirm')),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(channel.last.$1, 'deletePersonalProvider');
    expect(channel.last.$2, ['prov-a']);
  });

  testWidgets('编辑模型配置：savePersonalModelDraft 载荷（revision/手动配置）', (
    tester,
  ) async {
    final channel = await _pumpPage(tester);
    await _expandProvider(tester, 'prov-a');
    await tester.tap(
      find.byKey(const ValueKey('model-menu-prov-a/model-x')),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const ValueKey('model-edit-config')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.enterText(
      find.byKey(const ValueKey('model-add-context-window')),
      '150000',
    );
    await tester.tap(find.byKey(const ValueKey('model-add-save')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(channel.last.$1, 'savePersonalModelDraft');
    final draft = (channel.last.$2.first as Map).cast<String, dynamic>();
    expect(draft['providerId'], 'prov-a');
    expect(draft['originalModelId'], 'model-x');
    expect(draft['nextModelId'], 'model-x');
    expect(draft['basedOnRevision'], 'r1');
    expect(draft['useRecommendedConfig'], false);
    final cfg = (draft['personalConfig'] as Map).cast<String, dynamic>();
    expect(
      ((cfg['properties'] as Map)['contextWindow'] as num).toInt(),
      150000,
    );
    expect(cfg['enabled'], true);
  });

  testWidgets('重命名模型 ID：renamePersonalModel(provider, old, new)', (
    tester,
  ) async {
    final channel = await _pumpPage(tester);
    await _expandProvider(tester, 'prov-a');
    await tester.tap(
      find.byKey(const ValueKey('model-menu-prov-a/model-x')),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const ValueKey('model-rename')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.enterText(
      find.byKey(const ValueKey('model-rename-input')),
      'model-z',
    );
    await tester.tap(find.byKey(const ValueKey('model-rename-confirm')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(channel.last.$1, 'renamePersonalModel');
    expect(channel.last.$2, ['prov-a', 'model-x', 'model-z']);
  });
}
