import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/i18n.dart';
import 'core/ui_scale.dart';
import 'models/app_settings.dart';
import 'services/binary_manager.dart';
import 'services/config_repository.dart';
import 'services/desktop_service.dart';
import 'services/diagnostic_service.dart';
import 'services/metrics_service.dart';
import 'services/process_supervisor.dart';
import 'services/single_instance_service.dart';
import 'state/app_state.dart';
import 'ui/main_window.dart';

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isMacOS) {
    await FilePicker.skipEntitlementsChecks();
  }

  final startMinimized = args.contains('--minimized');

  // Enforce single-instance BEFORE touching config storage so a second launch
  // cannot race ConfigRepository.init() or create duplicate state on Linux/macOS
  // (Windows enforces natively via Win32 Mutex).
  final resolvedDataDir = await ConfigRepository.resolveDataDir();
  final singleInstance = SingleInstanceService();
  if (!await singleInstance.acquire(resolvedDataDir.directory)) {
    exit(0);
  }

  // Do not pass baseDirOverride here so ConfigRepository preserves standard vs.
  // portable detection (required for Windows DPAPI credential protection).
  final configRepo = ConfigRepository();
  await configRepo.init();

  final binaryManager = await BinaryManager.init();
  final supervisor = ProcessSupervisor(
    binaryManager,
    dataDirectory: configRepo.dataDirectory?.path,
    resolveLatestProfile: configRepo.getById,
  );
  final metricsService = MetricsService();
  final diagnosticService = DiagnosticService();

  final appState = AppState(
    configRepo: configRepo,
    binaryManager: binaryManager,
    supervisor: supervisor,
    metricsService: metricsService,
    diagnosticService: diagnosticService,
  );

  final desktopService = DesktopService(appState)..onBeforeExit = singleInstance.release;
  await desktopService.init(startMinimized: startMinimized);
  singleInstance.onWakeRequested = () => unawaited(desktopService.showFromTray());

  unawaited(appState.runAutoStarts());

  runApp(
    MultiProvider(
      providers: [ChangeNotifierProvider<AppState>.value(value: appState)],
      child: const WebRTCGatewayApp(),
    ),
  );
}

class WebRTCGatewayApp extends StatelessWidget {
  const WebRTCGatewayApp({super.key});

  static const List<String> _fontFallbacks = [
    'MiSans',
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'PingFang SC',
    'HarmonyOS Sans SC',
    'Segoe UI',
    'sans-serif',
  ];

  ThemeMode _resolveThemeMode(AppThemePreference pref) {
    switch (pref) {
      case AppThemePreference.light:
        return ThemeMode.light;
      case AppThemePreference.dark:
        return ThemeMode.dark;
      case AppThemePreference.system:
        return ThemeMode.system;
    }
  }

  ThemeData _buildTheme(Brightness brightness, double uiScale) {
    final isDark = brightness == Brightness.dark;
    final colorScheme = ColorScheme.fromSeed(
      seedColor: isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
      brightness: brightness,
    );
    final base = ThemeData(
      useMaterial3: true,
      fontFamily: 'MiSans',
      fontFamilyFallback: _fontFallbacks,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF6F8FB),
      cardTheme: CardThemeData(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: isDark ? 0.45 : 0.65),
          ),
        ),
      ),
    );
    return applyAdaptiveUiScale(base, uiScale);
  }

  @override
  Widget build(BuildContext context) {
    final appearance = context
        .select<
          AppState,
          ({AppThemePreference themePref, bool autoDpi, double customDpiScale, String locale})
        >(
          (s) => (
            themePref: s.themePreference,
            autoDpi: s.autoDpi,
            customDpiScale: s.customDpiScale,
            locale: AppI18n().currentLocale,
          ),
        );
    final uiScale = appearance.autoDpi ? 1.0 : appearance.customDpiScale;

    return MaterialApp(
      title: 'WebRTC Gateway',
      debugShowCheckedModeBanner: false,
      locale: appearance.locale == 'en' ? const Locale('en', 'US') : const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _buildTheme(Brightness.light, uiScale),
      darkTheme: _buildTheme(Brightness.dark, uiScale),
      themeMode: _resolveThemeMode(appearance.themePref),
      builder: (context, child) {
        final display = context
            .select<AppState, ({double fontScale, bool autoDpi, double customDpiScale})>(
              (s) => (fontScale: s.fontScale, autoDpi: s.autoDpi, customDpiScale: s.customDpiScale),
            );
        final mediaQuery = MediaQuery.of(context);
        final effectiveTextScale = computeEffectiveTextScale(
          fontScale: display.fontScale,
          autoDpi: display.autoDpi,
          customDpiScale: display.customDpiScale,
        );

        // Preserve native viewport size & devicePixelRatio so Flutter renders
        // crisply at 100% window bounds with accurate hit-testing and overlays,
        // while typography, control density, icons, and responsive layouts
        // adapt via ThemeData + UiScaleTheme + TextScaler.
        return MediaQuery(
          data: mediaQuery.copyWith(textScaler: TextScaler.linear(effectiveTextScale)),
          child: child ?? const SizedBox(),
        );
      },
      home: const MainWindow(),
    );
  }
}
