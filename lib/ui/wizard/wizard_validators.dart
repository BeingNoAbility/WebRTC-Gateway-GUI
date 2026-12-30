import '../../core/i18n.dart';
import '../../core/validators.dart';
import '../../models/agent_profile.dart';
import 'wizard_signal_step.dart';

String? suggestWizardSandboxOrigin(String portalRaw, WizardSandboxTier tier) {
  final portal = portalRaw.trim();
  if (portal.isEmpty) return null;
  final uri = Uri.tryParse(portal);
  if (uri == null || uri.host.isEmpty) return null;
  final scheme = uri.scheme == 'http' ? 'http' : 'https';
  final portSuffix = uri.hasPort ? ':${uri.port}' : '';
  final root = GatewayValidators.approximateRegistrableDomain(uri.host);
  if (tier == WizardSandboxTier.tier2SameSite && root.contains('.')) {
    return '$scheme://*.sbx.$root$portSuffix';
  }
  if (tier == WizardSandboxTier.tier1Wildcard) {
    return '$scheme://*.sandbox.example.net$portSuffix';
  }
  return '$scheme://app.example.net$portSuffix';
}

String? validateWizardAgentStep0({
  required String name,
  required String rawNodeId,
  required String target,
  required TunnelMode mode,
  required List<AgentProfile> existingProfiles,
  required AppI18n i18n,
}) {
  if (name.trim().isEmpty) {
    return i18n.pick('请填写节点友好名称。', 'Please enter a display name.');
  }
  final nodeErr = GatewayValidators.validateNodeId(rawNodeId, i18n: i18n);
  if (nodeErr != null) return nodeErr;

  final normalizedNodeId = GatewayValidators.normalizeNodeId(rawNodeId);
  if (existingProfiles.any((p) => p.nodeId.trim().toLowerCase() == normalizedNodeId)) {
    return i18n.pick(
      'Node ID "$normalizedNodeId" 已存在，请换一个唯一标识。',
      'Node ID "$normalizedNodeId" already exists. Choose a unique identifier.',
    );
  }
  final trimmedTarget = target.trim();
  if (trimmedTarget.isEmpty) {
    return i18n.pick(
      '请填写需要分享的本地目标地址或路径。',
      'Please specify a local target URL or file/directory path.',
    );
  }
  if (mode == TunnelMode.target) {
    return GatewayValidators.validateTargetUrl(trimmedTarget, i18n: i18n);
  }
  if (mode == TunnelMode.dir) {
    return GatewayValidators.validateLocalPathType(
      trimmedTarget,
      expectDirectory: true,
      fieldLabelZh: '本地目录路径',
      fieldLabelEn: 'Directory path',
      i18n: i18n,
    );
  }
  if (mode == TunnelMode.file) {
    return GatewayValidators.validateLocalPathType(
      trimmedTarget,
      expectDirectory: false,
      fieldLabelZh: '单文件路径',
      fieldLabelEn: 'File path',
      i18n: i18n,
    );
  }
  return null;
}

String? validateWizardAgentStep1({
  required String signalUrl,
  required String portalUrl,
  required String signalSecret,
  required AppI18n i18n,
}) {
  final sig = signalUrl.trim();
  if (sig.isEmpty) {
    return i18n.pick(
      '请输入有效的信令 WebSocket 地址（例如 wss://portal.example.com/ws）。',
      'Enter a valid signaling WebSocket URL (e.g. wss://portal.example.com/ws).',
    );
  }
  final sigErr = GatewayValidators.validateSignalUrl(sig, i18n: i18n);
  if (sigErr != null) return sigErr;
  final portalErr = GatewayValidators.validatePortalUrl(portalUrl, i18n: i18n);
  if (portalErr != null) return portalErr;

  return GatewayValidators.validateSecretHygiene(
    signalSecret,
    fieldLabelZh: '集群接入密钥',
    fieldLabelEn: 'Signal secret',
    minUtf8Bytes: signalSecret.isNotEmpty ? GatewayValidators.minSignalSecretBytes : 0,
    i18n: i18n,
  );
}

String? validateWizardAgentStep2({
  required bool allowPublic,
  required String accessSecret,
  required AppI18n i18n,
}) {
  if (allowPublic) return null;
  return GatewayValidators.validateSecretHygiene(
    accessSecret,
    fieldLabelZh: '访客访问密码',
    fieldLabelEn: 'Visitor password',
    required: true,
    i18n: i18n,
  );
}

String? validateWizardSignalStep0({
  required String rawAddr,
  required String rawPortalOrigin,
  required String rawSandboxOrigin,
  required WizardSandboxTier sandboxTier,
  required AppI18n i18n,
}) {
  final addr = rawAddr.trim();
  final parsedAddr = GatewayValidators.parseListenAddr(addr);
  if (parsedAddr == null || parsedAddr.port == 0) {
    return i18n.pick(
      '请填写有效的固定监听地址与端口（如 127.0.0.1:8888 或 0.0.0.0:8888）。',
      'Enter a valid host:port listen address (e.g. 127.0.0.1:8888).',
    );
  }
  final portalRaw = rawPortalOrigin.trim();
  final sandboxRaw = rawSandboxOrigin.trim();
  final hasPortal = portalRaw.isNotEmpty;
  final hasSandbox = sandboxRaw.isNotEmpty;
  if (hasPortal != hasSandbox) {
    return i18n.pick(
      '上游强制要求 Portal 来源与 Sandbox 来源必须成对配置（或同时留空仅作本机回环）。',
      'Both Portal origin and Sandbox origin must be configured together (or both empty for loopback only).',
    );
  }
  if (!hasPortal && !GatewayValidators.isLoopbackListenAddr(addr)) {
    return i18n.pick(
      '监听非回环地址时必须同时填写 Portal 来源与 Sandbox 来源。',
      'Non-loopback listen addresses require both Portal origin and Sandbox origin.',
    );
  }
  if (!hasPortal) return null;

  final pErr = GatewayValidators.validateSignalOrigin(portalRaw, allowWildcard: false, i18n: i18n);
  if (pErr != null) {
    return '${i18n.pick("Portal 来源", "Portal origin")}: $pErr';
  }
  final sErr = GatewayValidators.validateSignalOrigin(
    sandboxRaw,
    allowWildcard: sandboxTier != WizardSandboxTier.tier2Fixed,
    i18n: i18n,
  );
  if (sErr != null) {
    return '${i18n.pick("Sandbox 来源", "Sandbox origin")}: $sErr';
  }
  final pScheme = portalRaw.toLowerCase().startsWith('https://') ? 'https' : 'http';
  final sScheme = sandboxRaw.toLowerCase().startsWith('https://') ? 'https' : 'http';
  if (pScheme != sScheme) {
    return i18n.pick(
      'Portal 来源与 Sandbox 来源必须使用相同协议（同为 https:// 或同为 http://）。',
      'Portal and Sandbox origins must use the same scheme (both https:// or both http://).',
    );
  }
  if (sandboxTier != WizardSandboxTier.tier2Fixed && !sandboxRaw.contains('*.')) {
    return i18n.pick(
      '通配符沙箱档位要求 Sandbox 来源以 https://*. 开头（如 https://*.sandbox.example.net）。',
      'Wildcard sandbox tier requires Sandbox origin starting with https://*.',
    );
  }
  return null;
}

String? validateWizardSignalStep1({required String signalSecret, required AppI18n i18n}) {
  return GatewayValidators.validateSecretHygiene(
    signalSecret,
    fieldLabelZh: '信令接入密钥',
    fieldLabelEn: 'Signal secret',
    required: true,
    minUtf8Bytes: GatewayValidators.minSignalSecretBytes,
    i18n: i18n,
  );
}
