enum CloseAction {
  minimizeToTray,
  exitApp,
  prompt,
}

enum AppThemePreference {
  system,
  light,
  dark,
}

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
        if (windowWidth != null) 'window_width': windowWidth,
        if (windowHeight != null) 'window_height': windowHeight,
        if (windowX != null) 'window_x': windowX,
        if (windowY != null) 'window_y': windowY,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final width = (json['window_width'] as num?)?.toDouble();
    final height = (json['window_height'] as num?)?.toDouble();
    final x = (json['window_x'] as num?)?.toDouble();
    final y = (json['window_y'] as num?)?.toDouble();
    return AppSettings(
      closeAction: CloseAction.values.firstWhere(
        (e) => e.name == json['close_action'],
        orElse: () => CloseAction.prompt,
      ),
      startOnBoot: json['start_on_boot'] as bool? ?? false,
      locale: json['locale'] as String? ?? 'zh',
      fontScale: ((json['font_scale'] as num?)?.toDouble() ?? 1.0).clamp(0.80, 1.40),
      autoDpi: json['auto_dpi'] as bool? ?? true,
      customDpiScale: ((json['custom_dpi_scale'] as num?)?.toDouble() ?? 1.0).clamp(0.75, 2.0),
      githubMirror: json['github_mirror'] as String? ?? '',
      themeMode: AppThemePreference.values.firstWhere(
        (e) => e.name == json['theme_mode'],
        orElse: () => AppThemePreference.system,
      ),
      onboardingCompleted: json['onboarding_completed'] as bool? ?? false,
      windowWidth: width != null && width >= 840 && width <= 7680 ? width : null,
      windowHeight: height != null && height >= 560 && height <= 4320 ? height : null,
      windowX: x != null && x.isFinite ? x : null,
      windowY: y != null && y.isFinite ? y : null,
    );
  }
}
