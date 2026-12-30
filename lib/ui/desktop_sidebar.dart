import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/ui_scale.dart';

class ConfigLoadErrorBanner extends StatelessWidget {
  final String message;
  final bool writeDisabled;
  final bool showSettingsButton;
  final VoidCallback onGoToSettings;

  const ConfigLoadErrorBanner({
    super.key,
    required this.message,
    required this.writeDisabled,
    required this.showSettingsButton,
    required this.onGoToSettings,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final uiScale = UiScaleTheme.of(context);

    final textBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          writeDisabled
              ? i18n.pick('配置文件加载失败（已进入只读保护）', 'Configuration Load Failed (Read-Only Protection)')
              : i18n.pick('配置文件加载异常', 'Configuration Load Warning'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            color: colorScheme.onErrorContainer,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          message,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: colorScheme.onErrorContainer),
        ),
      ],
    );

    final actionButton = FilledButton.tonalIcon(
      onPressed: onGoToSettings,
      icon: const Icon(Icons.build_rounded, size: 16),
      label: Text(
        i18n.pick('前往设置修复', 'Open Settings to Fix'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    return Material(
      color: colorScheme.errorContainer,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colorScheme.error.withValues(alpha: 0.35))),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final stackAction =
                showSettingsButton && constraints.maxWidth < (520 * uiScale.clamp(1.0, 1.6));
            final infoRow = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(
                    Icons.error_outline_rounded,
                    color: colorScheme.onErrorContainer,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(child: textBlock),
                if (showSettingsButton && !stackAction) ...[
                  const SizedBox(width: 12),
                  actionButton,
                ],
              ],
            );
            if (!stackAction) return infoRow;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                infoRow,
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: actionButton),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SidebarEntry {
  final int index;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final Color activeColor;
  final int? badgeCount;
  final bool showDotBadge;
  final Color? badgeColor;

  const _SidebarEntry({
    required this.index,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.activeColor,
    this.badgeCount,
    this.showDotBadge = false,
    this.badgeColor,
  });
}

class DesktopSidebar extends StatelessWidget {
  final int selectedIndex;
  final int runningCount;
  final bool signalRunning;
  final String locale;
  final bool compact;
  final double uiScale;
  final ValueChanged<int> onSelect;
  final VoidCallback onOpenWizard;
  final VoidCallback onToggleLocale;

  const DesktopSidebar({
    super.key,
    required this.selectedIndex,
    required this.runningCount,
    required this.signalRunning,
    required this.locale,
    required this.compact,
    required this.uiScale,
    required this.onSelect,
    required this.onOpenWizard,
    required this.onToggleLocale,
  });

  @override
  Widget build(BuildContext context) {
    final i18n = AppI18n();
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sidebarWidth = compact
        ? (72.0 * uiScale).clamp(64.0, 96.0)
        : (212.0 * uiScale).clamp(184.0, 280.0);
    final logoSize = (36.0 * uiScale).clamp(28.0, 48.0);

    final entries = [
      _SidebarEntry(
        index: 0,
        icon: Icons.dashboard_outlined,
        selectedIcon: Icons.dashboard_rounded,
        label: i18n.t('nav_dashboard'),
        activeColor: Colors.blueAccent,
      ),
      _SidebarEntry(
        index: 1,
        icon: Icons.hub_outlined,
        selectedIcon: Icons.hub_rounded,
        label: i18n.t('nav_agents'),
        activeColor: Colors.blueAccent,
        badgeCount: runningCount,
        badgeColor: Colors.green,
      ),
      _SidebarEntry(
        index: 2,
        icon: Icons.dns_outlined,
        selectedIcon: Icons.dns_rounded,
        label: i18n.t('nav_signal'),
        activeColor: const Color(0xFF6366F1),
        showDotBadge: signalRunning,
        badgeColor: const Color(0xFF6366F1),
      ),
      _SidebarEntry(
        index: 3,
        icon: Icons.troubleshoot_outlined,
        selectedIcon: Icons.troubleshoot_rounded,
        label: i18n.t('nav_diagnostics'),
        activeColor: Colors.blueAccent,
      ),
      _SidebarEntry(
        index: 4,
        icon: Icons.receipt_long_outlined,
        selectedIcon: Icons.receipt_long_rounded,
        label: i18n.t('nav_logs'),
        activeColor: Colors.blueAccent,
      ),
      _SidebarEntry(
        index: 5,
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings_rounded,
        label: i18n.t('nav_settings'),
        activeColor: Colors.blueAccent,
      ),
    ];

    return RepaintBoundary(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        width: sidebarWidth,
        decoration: BoxDecoration(
          color: isDark ? colorScheme.surfaceContainerLow : colorScheme.surfaceContainerLowest,
          border: Border(
            right: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.55)),
          ),
        ),
        child: Column(
          children: [
            Padding(
              padding: compact
                  ? const EdgeInsets.symmetric(vertical: 18)
                  : const EdgeInsets.fromLTRB(18, 22, 16, 20),
              child: compact
                  ? Center(
                      child: Image.asset(
                        'assets/icons/logo.png',
                        width: logoSize,
                        height: logoSize,
                      ),
                    )
                  : Row(
                      children: [
                        Image.asset('assets/icons/logo.png', width: logoSize, height: logoSize),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'WebRTC',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                  height: 1.1,
                                ),
                              ),
                              Text(
                                'Gateway',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12.5,
                                  color: Colors.blueAccent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
                itemCount: entries.length,
                itemBuilder: (context, idx) {
                  final item = entries[idx];
                  return _SidebarNavItem(
                    entry: item,
                    selected: selectedIndex == item.index,
                    compact: compact,
                    uiScale: uiScale,
                    onTap: () => onSelect(item.index),
                  );
                },
              ),
            ),
            _buildFooter(i18n, colorScheme),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(AppI18n i18n, ColorScheme colorScheme) {
    final localeTooltip = locale == 'zh' ? '简体中文 · English' : 'English · 简体中文';
    return Padding(
      padding: compact
          ? const EdgeInsets.fromLTRB(8, 8, 8, 16)
          : const EdgeInsets.fromLTRB(14, 8, 14, 18),
      child: compact
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Tooltip(
                  message: i18n.pick('配置向导', 'Setup Wizard'),
                  child: IconButton(
                    onPressed: onOpenWizard,
                    icon: Icon(
                      Icons.auto_fix_high_rounded,
                      size: (18 * uiScale).clamp(16.0, 24.0),
                      color: colorScheme.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Tooltip(
                  message: localeTooltip,
                  child: IconButton(
                    onPressed: onToggleLocale,
                    icon: Icon(Icons.translate_rounded, size: (18 * uiScale).clamp(16.0, 24.0)),
                  ),
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: onOpenWizard,
                    icon: Icon(Icons.auto_fix_high_rounded, size: (16 * uiScale).clamp(14.0, 22.0)),
                    label: Text(
                      i18n.pick('配置向导', 'Setup Wizard'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: Tooltip(
                    message: localeTooltip,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        side: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.7)),
                      ),
                      onPressed: onToggleLocale,
                      icon: Icon(Icons.translate_rounded, size: (16 * uiScale).clamp(14.0, 22.0)),
                      label: const Text(
                        '中文 / EN',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _SidebarNavItem extends StatelessWidget {
  final _SidebarEntry entry;
  final bool selected;
  final bool compact;
  final double uiScale;
  final VoidCallback onTap;

  const _SidebarNavItem({
    required this.entry,
    required this.selected,
    required this.compact,
    required this.uiScale,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final unselectedColor = colorScheme.onSurfaceVariant;
    final activeBg = entry.activeColor.withValues(alpha: 0.14);
    final mediaQuery = MediaQuery.of(context);
    final clampedBadgeScaler = TextScaler.linear(mediaQuery.textScaler.scale(1.0).clamp(1.0, 1.3));
    final badgeColor = entry.badgeColor ?? Colors.green;
    final hasCountBadge = entry.badgeCount != null && entry.badgeCount! > 0;

    Widget iconWidget = Icon(
      selected ? entry.selectedIcon : entry.icon,
      size: (20.0 * uiScale).clamp(16.0, 28.0),
      color: selected ? entry.activeColor : unselectedColor,
    );

    if (compact) {
      if (entry.badgeCount != null) {
        iconWidget = MediaQuery(
          data: mediaQuery.copyWith(textScaler: clampedBadgeScaler),
          child: Badge(
            isLabelVisible: hasCountBadge,
            label: Text('${entry.badgeCount}'),
            backgroundColor: badgeColor,
            child: iconWidget,
          ),
        );
      } else if (entry.index == 2) {
        iconWidget = Badge(
          isLabelVisible: entry.showDotBadge,
          backgroundColor: entry.badgeColor ?? const Color(0xFF6366F1),
          child: iconWidget,
        );
      }
    }

    final itemWidget = Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          hoverColor: colorScheme.onSurface.withValues(alpha: 0.05),
          splashColor: entry.activeColor.withValues(alpha: 0.12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            padding: compact
                ? const EdgeInsets.symmetric(horizontal: 8, vertical: 11)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              color: selected ? activeBg : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: compact
                ? Center(child: iconWidget)
                : Row(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        width: 3,
                        height: selected ? 18 : 0,
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          color: selected ? entry.activeColor : Colors.transparent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      iconWidget,
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          entry.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                            color: selected ? colorScheme.onSurface : unselectedColor,
                          ),
                        ),
                      ),
                      if (hasCountBadge) ...[
                        const SizedBox(width: 6),
                        MediaQuery(
                          data: mediaQuery.copyWith(textScaler: clampedBadgeScaler),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: badgeColor.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${entry.badgeCount}',
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: badgeColor,
                              ),
                            ),
                          ),
                        ),
                      ] else if (entry.showDotBadge) ...[
                        const SizedBox(width: 6),
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: entry.badgeColor ?? const Color(0xFF6366F1),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );

    return compact ? Tooltip(message: entry.label, child: itemWidget) : itemWidget;
  }
}
