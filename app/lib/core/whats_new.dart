/// 版本更新说明（What's New）数据与触发判定（v1.0.10 起）：
///
/// 原则：
/// 1. 仅随包内置**当前版本**的亮点内容与精选 WebP 截图（仅对视觉/交互变化显著的项
///    配图，纯规则/文字即可说清的项不强行塞图，保持安装包轻量化、离线秒开、零外网请求）。
/// 2. 触发纪律：
///    - 仅当安装包 SemVer 与 [kCurrentWhatsNew.version] 精确一致时启用（开发期构建
///      或旧说明不误弹）；
///    - 全新安装（本地无已配对电脑且无已读记录）静默记已读、不打断首次配对；
///    - 从旧版本升级的老用户（已有电脑/账号或已读版本不同）进入任务主页时弹一次，
///      关闭后持久化 `ui.lastSeenWhatsNewVersion`，后续不再重复弹出；
///    - 随时可在「设置 → 关于 → 本版更新说明」回看。
library;

/// 单条版本更新亮点（[lightImageAsset]/[darkImageAsset] 为空时仅展示文字）。
class WhatsNewHighlight {
  const WhatsNewHighlight({
    required this.iconName,
    required this.title,
    required this.description,
    this.lightImageAsset,
    this.darkImageAsset,
  });

  /// 图标语义键（'usage' | 'workflow' | 'vision' | 'order' | 'settings' | 'window'
  /// | 'ios' | 'diff' | 'agents' | 'rewind' | 'fix' 等，见更新说明弹层的映射表）。
  final String iconName;
  final String title;
  final String description;
  final String? lightImageAsset;
  final String? darkImageAsset;

  bool get hasScreenshot =>
      (lightImageAsset != null && lightImageAsset!.isNotEmpty) ||
      (darkImageAsset != null && darkImageAsset!.isNotEmpty);

  String? assetForBrightness({required bool isDark}) =>
      isDark ? (darkImageAsset ?? lightImageAsset) : (lightImageAsset ?? darkImageAsset);
}

/// 单个版本的更新说明定义。
class WhatsNewRelease {
  const WhatsNewRelease({
    required this.version,
    required this.headline,
    required this.highlights,
  });

  /// 规范 SemVer（如 '1.0.10'），与打包版本主版本号比对。
  final String version;
  final String headline;
  final List<WhatsNewHighlight> highlights;
}

/// 当前随包发布的版本更新说明（发下一版时替换为新版本内容与精选截图）。
const WhatsNewRelease kCurrentWhatsNew = WhatsNewRelease(
  version: '1.1.0',
  headline: 'iOS 版（实验性）、文件改动审查入口与子智能体模型三态',
  highlights: [
    WhatsNewHighlight(
      iconName: 'ios',
      title: 'iOS 版（实验性）',
      description:
          'iOS 版首次以实验性形式提供：在 GitHub Releases 下载未签名 IPA，用自己的 Apple ID 签名后安装（免费签名每 7 天需重新签名）。前台使用与 Android 版一致，但 iOS 版后台不保持连接、没有应用内更新；安装步骤与限制见项目 README 的「iOS 版」一节。',
    ),
    WhatsNewHighlight(
      iconName: 'diff',
      title: '会话页常驻「最新一轮文件改动」入口',
      description:
          '有文件变更的会话，输入框上方常驻一条紧凑的文件改动入口：点开即可查看本轮改了哪些文件与具体差异，多轮对话期间随时可查，长会话也不再因此跳回底部。需桌面端 4.1.2 及以上；更早的桌面端不显示该入口。',
      lightImageAsset: 'assets/whats_new/file_changes_entry_light.webp',
      darkImageAsset: 'assets/whats_new/file_changes_entry_dark.webp',
    ),
    WhatsNewHighlight(
      iconName: 'agents',
      title: '内置子智能体模型三态',
      description:
          '设置 →「子智能体」里，内置的 general-purpose 与 Explore 可选「默认（自动匹配）／跟随主模型／指定模型」，与桌面端保持同步，不再误清桌面端设定的跟随状态。「跟随主模型」需桌面端 4.1.2 及以上。',
      lightImageAsset: 'assets/whats_new/subagent_tri_state_light.webp',
      darkImageAsset: 'assets/whats_new/subagent_tri_state_dark.webp',
    ),
    WhatsNewHighlight(
      iconName: 'rewind',
      title: '编辑重发可选同步回退文件改动',
      description:
          '编辑历史提问并重发时，可按需勾选同步回退该轮之后 AI 修改的文件：默认保留文件，勾选后需二次确认。若服务端检测到外部修改而拦截回退，会说明原因，可直接改选「保留文件并重发」，或带着已输入的内容回到编辑框。桌面端 4.0.0 起支持。',
    ),
    WhatsNewHighlight(
      iconName: 'workflow',
      title: '并行工作流阶段进度与「停驻」状态',
      description:
          '工作流运行详情页顶部新增并行阶段概览：当前阶段、已完成与失败数量、分阶段明细，随运行实时更新。子智能体列表与后台工作页可显示「停驻」状态，与持续运行清晰区分。停驻状态需桌面端 4.1.2 及以上。',
      lightImageAsset: 'assets/whats_new/workflow_phases_light.webp',
      darkImageAsset: 'assets/whats_new/workflow_phases_dark.webp',
    ),
    WhatsNewHighlight(
      iconName: 'gift',
      title: '官方福利功能总开关（默认关闭）',
      description:
          '设置 →「福利中心」新增「官方福利功能」总开关，默认关闭：未开启时首页不展示福利卡，也不会发起任何官方福利查询或领取请求；可随时按需开启。订阅用量查询不受影响。',
    ),
    WhatsNewHighlight(
      iconName: 'fix',
      title: '修复与细节',
      description:
          '只带附件不输文字也能直接发送（输入栏右侧自动切换为发送按钮）；子智能体列表翻页与刷新不再丢条目，管理页修复误显示开关、菜单缺失与整页转圈；修复特定时序下会话状态回退、带附件新建任务失败后没有去留提示，以及英文界面的若干细节。',
    ),
  ],
);

/// 从 `versionName` 提取规范 `MAJOR.MINOR.PATCH`（如 `1.0.10-abc123` → `1.0.10`）；
/// 0.x 开发占位版或非法字符串返回 null。
String? normalizeReleaseSemver(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final match = RegExp(r'^v?(\d+\.\d+\.\d+)(?:[-+].*)?$').firstMatch(trimmed);
  if (match == null) return null;
  final semver = match.group(1)!;
  if (semver.startsWith('0.')) return null;
  return semver;
}

/// 首页检查更新说明后的动作决策。
enum WhatsNewAction {
  /// 不弹窗、不写存储（版本不匹配或已看过）。
  none,

  /// 全新安装：静默记录当前版本号，不打断首次配对流程。
  recordOnly,

  /// 老用户升级：弹出本版更新说明，关闭后记录已读。
  showPopup,
}

/// 判定进入首页后是否弹出版本更新说明（纯函数，供单测直接覆盖所有边界）。
WhatsNewAction decideWhatsNewAction({
  required String? appVersion,
  required String? lastSeenVersion,
  required bool hasExistingSetup,
  WhatsNewRelease release = kCurrentWhatsNew,
}) {
  final current = normalizeReleaseSemver(appVersion);
  if (current == null || current != release.version) {
    return WhatsNewAction.none;
  }
  final seen = normalizeReleaseSemver(lastSeenVersion);
  if (seen == current) {
    return WhatsNewAction.none;
  }
  if (seen == null && !hasExistingSetup) {
    return WhatsNewAction.recordOnly;
  }
  return WhatsNewAction.showPopup;
}
