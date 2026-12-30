import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/models/app_settings.dart';
import 'package:webrtc_gateway_gui/services/binary_manager.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/diagnostic_service.dart';
import 'package:webrtc_gateway_gui/services/metrics_service.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:webrtc_gateway_gui/services/secret_protector.dart';
import 'package:webrtc_gateway_gui/state/app_state.dart';

final class WidgetTestDpapiProtector implements SecretProtector {
  bool failProtect;

  WidgetTestDpapiProtector({this.failProtect = false});

  @override
  String get scheme => WindowsDpapiProtector.dpapiScheme;

  @override
  bool get isActive => true;

  @override
  Uint8List protect(Uint8List plaintext) {
    if (failProtect) {
      throw const SecretProtectionException('Simulated widget protect failure');
    }
    return Uint8List.fromList(plaintext.map((b) => b ^ 0x5A).toList());
  }

  @override
  Uint8List unprotect(Uint8List ciphertext) =>
      Uint8List.fromList(ciphertext.map((b) => b ^ 0x5A).toList());
}

class ActiveAgentSupervisor extends ProcessSupervisor {
  final AgentProfile? profile;
  final bool forceActiveProcesses;

  ActiveAgentSupervisor(super.binaryManager, this.profile, {this.forceActiveProcesses = false});

  @override
  bool get hasActiveProcesses => forceActiveProcesses || super.hasActiveProcesses;

  @override
  AgentProfile? activeAgentProfile(String profileId) =>
      profile != null && profile!.id == profileId ? profile : null;
}

Future<AppState> createTestAppState({
  AppThemePreference themeMode = AppThemePreference.light,
  AgentProfile? activeAgent,
  bool enableAutoWizard = false,
  MetricsService? metricsService,
  ConfigRepository? configRepoOverride,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();

  final ConfigRepository configRepo;
  if (configRepoOverride != null) {
    configRepo = configRepoOverride;
  } else {
    configRepo = ConfigRepository(inMemory: true);
    await configRepo.init();
    configRepo.settings.themeMode = themeMode;
  }

  final binaryManager = BinaryManager(prefs, disableProcessProbe: true);
  final supervisor = activeAgent == null
      ? ProcessSupervisor(binaryManager)
      : ActiveAgentSupervisor(binaryManager, activeAgent);
  final effectiveMetricsService = metricsService ?? MetricsService();
  final diagnosticService = DiagnosticService();

  return AppState(
    configRepo: configRepo,
    binaryManager: binaryManager,
    supervisor: supervisor,
    metricsService: effectiveMetricsService,
    diagnosticService: diagnosticService,
    enableAutoWizard: enableAutoWizard,
  );
}
