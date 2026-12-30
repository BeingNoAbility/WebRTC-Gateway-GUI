enum CloseAction { minimizeToTray, exitApp, prompt }

enum AppThemePreference { system, light, dark }

class AppSettings {
  CloseAction closeAction;
  bool startOnBoot;
  String locale;
  double fontScale;
  bool autoDpi;
  double customDpiScale;
  String githubMirror;
  AppThemePreference themeMode;
  bool onboardingCompleted;
  bool quickStartDismissed;
  double? windowWidth;
  double? windowHeight;
  double? windowX;
  double? windowY;

  AppSettings({
    this.closeAction = CloseAction.prompt,
    this.startOnBoot = false,
    this.locale = 'zh',
    this.fontScale = 1.0,
    this.autoDpi = true,
    this.customDpiScale = 1.0,
    this.githubMirror = '',
    this.themeMode = AppThemePreference.system,
    this.onboardingCompleted = false,
    this.quickStartDismissed = false,
    this.windowWidth,
    this.windowHeight,
    this.windowX,
    this.windowY,
  });

  Map<String, dynamic> toJson() => {
    'close_action': closeAction.name,
    'start_on_boot': startOnBoot,
    'locale': locale,
    'font_scale': fontScale,
    'auto_dpi': autoDpi,
    'custom_dpi_scale': customDpiScale,
    'github_mirror': githubMirror,
    'theme_mode': themeMode.name,
    'onboarding_completed': onboardingCompleted,
    'quick_start_dismissed': quickStartDismissed,
    if (windowWidth != null) 'window_width': windowWidth,
    if (windowHeight != null) 'window_height': windowHeight,
    if (windowX != null) 'window_x': windowX,
    if (windowY != null) 'window_y': windowY,
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    String? optStr(String key) {
      final raw = json[key];
      if (raw == null) return null;
      if (raw is! String) throw FormatException('$key must be a string.');
      return raw;
    }

    bool optBool(String key, {required bool fallback}) {
      final raw = json[key];
      if (raw == null) return fallback;
      if (raw is! bool) throw FormatException('$key must be a boolean.');
      return raw;
    }

    double? optDouble(String key) {
      final raw = json[key];
      if (raw == null) return null;
      if (raw is! num) throw FormatException('$key must be a number.');
      return raw.toDouble();
    }

    final closeActionRaw = optStr('close_action');
    final themeModeRaw = optStr('theme_mode');
    final rawFontScale = optDouble('font_scale') ?? 1.0;
    final rawDpiScale = optDouble('custom_dpi_scale') ?? 1.0;
    final width = optDouble('window_width');
    final height = optDouble('window_height');
    final x = optDouble('window_x');
    final y = optDouble('window_y');
    return AppSettings(
      closeAction: CloseAction.values.firstWhere(
        (e) => e.name == closeActionRaw,
        orElse: () => CloseAction.prompt,
      ),
      startOnBoot: optBool('start_on_boot', fallback: false),
      locale: optStr('locale') ?? 'zh',
      fontScale: (rawFontScale.isFinite ? rawFontScale : 1.0).clamp(0.80, 1.40),
      autoDpi: optBool('auto_dpi', fallback: true),
      customDpiScale: (rawDpiScale.isFinite ? rawDpiScale : 1.0).clamp(0.75, 2.0),
      githubMirror: optStr('github_mirror') ?? '',
      themeMode: AppThemePreference.values.firstWhere(
        (e) => e.name == themeModeRaw,
        orElse: () => AppThemePreference.system,
      ),
      onboardingCompleted: optBool('onboarding_completed', fallback: false),
      quickStartDismissed: optBool('quick_start_dismissed', fallback: false),
      windowWidth: width != null && width.isFinite && width >= 840 && width <= 7680 ? width : null,
      windowHeight: height != null && height.isFinite && height >= 560 && height <= 4320
          ? height
          : null,
      windowX: x != null && x.isFinite ? x : null,
      windowY: y != null && y.isFinite ? y : null,
    );
  }
}
