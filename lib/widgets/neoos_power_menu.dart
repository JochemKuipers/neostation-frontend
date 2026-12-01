import 'dart:async';
import 'dart:io';

import 'package:flutter_localization/flutter_localization.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neostation/l10n/app_locale.dart';
import 'package:neostation/services/gamepad/gamepad_navigation_manager.dart';
import 'package:neostation/services/logger_service.dart';
import 'package:neostation/services/neoos_host_service.dart';
import 'package:neostation/utils/game_mode.dart';
import 'package:neostation/utils/gamepad_nav.dart';

/// Game Mode power menu (Sleep / Desktop / Restart / Shut down).
///
/// Opened when `neoos-powerbuttond` touches `$XDG_RUNTIME_DIR/neoos-power-menu`
/// after a long press. Short press suspends in the daemon itself.
class NeoOsPowerMenu {
  NeoOsPowerMenu._();

  static StreamSubscription<FileSystemEvent>? _watch;
  static bool _open = false;

  /// Start watching for long-press requests. No-op off Game Mode / non-Linux.
  static void start(GlobalKey<NavigatorState> navigatorKey) {
    if (!GameMode.enabled || !Platform.isLinux) return;
    stop();
    final runtime = Platform.environment['XDG_RUNTIME_DIR'];
    if (runtime == null || runtime.isEmpty) return;
    final dir = Directory(runtime);
    final request = File('$runtime/neoos-power-menu');
    try {
      if (!dir.existsSync()) return;
      _watch = dir.watch(events: FileSystemEvent.all).listen((event) {
        if (!event.path.endsWith('neoos-power-menu')) return;
        if (event is FileSystemDeleteEvent) return;
        unawaited(_onRequest(navigatorKey, request));
      });
      // Catch a request that arrived before the watcher attached.
      if (request.existsSync()) {
        unawaited(_onRequest(navigatorKey, request));
      }
    } catch (e) {
      LoggerService.instance.w('NeoOsPowerMenu watch failed: $e');
    }
  }

  static void stop() {
    unawaited(_watch?.cancel() ?? Future<void>.value());
    _watch = null;
  }

  static Future<void> _onRequest(
    GlobalKey<NavigatorState> navigatorKey,
    File request,
  ) async {
    try {
      if (request.existsSync()) request.deleteSync();
    } catch (_) {}
    if (_open) return;
    final ctx = navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    _open = true;
    try {
      await showDialog<void>(
        context: ctx,
        barrierDismissible: true,
        builder: (_) => const _NeoOsPowerMenuDialog(),
      );
    } finally {
      _open = false;
    }
  }
}

class _NeoOsPowerMenuDialog extends StatefulWidget {
  const _NeoOsPowerMenuDialog();

  @override
  State<_NeoOsPowerMenuDialog> createState() => _NeoOsPowerMenuDialogState();
}

class _NeoOsPowerMenuDialogState extends State<_NeoOsPowerMenuDialog> {
  static const _count = 4;
  static const _iSleep = 0;
  static const _iDesktop = 1;
  static const _iReboot = 2;
  static const _iPowerOff = 3;

  late final GamepadNavigation _gamepadNav;
  int _focus = _iSleep;

  @override
  void initState() {
    super.initState();
    _gamepadNav = GamepadNavigation(
      allowRepeat: false,
      onNavigateUp: () =>
          setState(() => _focus = (_focus - 1 + _count) % _count),
      onNavigateDown: () => setState(() => _focus = (_focus + 1) % _count),
      onSelectItem: () => unawaited(_activate(_focus)),
      onBack: () {
        if (mounted) Navigator.of(context).pop();
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _gamepadNav.initialize();
      GamepadNavigationManager.pushLayer(
        'neoos_power_menu',
        modal: true,
        onActivate: () => _gamepadNav.activate(),
        onDeactivate: () => _gamepadNav.deactivate(),
      );
    });
  }

  @override
  void dispose() {
    GamepadNavigationManager.popLayer('neoos_power_menu');
    _gamepadNav.dispose();
    super.dispose();
  }

  Future<void> _activate(int index) async {
    final host = NeoOsHostService.instance;
    // Pop first so suspend/session switch is not blocked by the dialog route.
    if (mounted) Navigator.of(context).pop();
    switch (index) {
      case _iSleep:
        await host.suspend();
      case _iDesktop:
        await host.switchSession('desktop');
      case _iReboot:
        await host.reboot();
      case _iPowerOff:
        await host.powerOff();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Match system-options dialog: panel lifts off the dim barrier; focused
    // row inverts onSurface/surface so icons+label stay readable on any theme.
    final panel = Color.alphaBlend(
      scheme.onSurface.withValues(alpha: 0.08),
      scheme.surface,
    );

    return AlertDialog(
      backgroundColor: panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12.r),
        side: BorderSide(color: scheme.onSurface.withValues(alpha: 0.22)),
      ),
      title: Text(
        AppLocale.neoosPowerMenu.getString(context),
        style: theme.textTheme.titleMedium?.copyWith(
          fontSize: 15.r,
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
      ),
      content: SizedBox(
        width: 300.r,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _tile(
              scheme,
              _iSleep,
              Icons.bedtime_outlined,
              AppLocale.neoosSleep.getString(context),
            ),
            _tile(
              scheme,
              _iDesktop,
              Icons.desktop_windows_outlined,
              AppLocale.neoosSwitchDesktop.getString(context),
            ),
            _tile(
              scheme,
              _iReboot,
              Icons.restart_alt,
              AppLocale.neoosReboot.getString(context),
            ),
            _tile(
              scheme,
              _iPowerOff,
              Icons.power_settings_new,
              AppLocale.neoosPowerOff.getString(context),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18.r,
                height: 18.r,
                child: Image.asset(
                  'assets/images/gamepad/Xbox_B_button.png',
                  color: scheme.onSurface.withValues(alpha: 0.7),
                  colorBlendMode: BlendMode.srcIn,
                ),
              ),
              SizedBox(width: 4.r),
              Text(
                AppLocale.cancel.getString(context),
                style: TextStyle(
                  color: scheme.onSurface.withValues(alpha: 0.7),
                  fontSize: 12.r,
                ),
              ),
            ],
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: scheme.onSurface,
            foregroundColor: scheme.surface,
            padding: EdgeInsets.symmetric(horizontal: 16.r, vertical: 10.r),
            minimumSize: Size(0, 40.r),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6.r),
            ),
          ),
          onPressed: () => unawaited(_activate(_focus)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18.r,
                height: 18.r,
                child: Image.asset(
                  'assets/images/gamepad/Xbox_A_button.png',
                  color: scheme.surface,
                  colorBlendMode: BlendMode.srcIn,
                ),
              ),
              SizedBox(width: 4.r),
              Text(
                AppLocale.ok.getString(context),
                style: TextStyle(
                  color: scheme.surface,
                  fontSize: 12.r,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tile(
    ColorScheme scheme,
    int index,
    IconData icon,
    String label,
  ) {
    final selected = _focus == index;
    final bg = selected
        ? scheme.onSurface
        : scheme.surfaceContainerHighest.withValues(alpha: 0.45);
    final fg = selected ? scheme.surface : scheme.onSurface;
    final iconColor = selected
        ? scheme.surface
        : scheme.onSurface.withValues(alpha: 0.85);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4.r),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(8.r),
        child: InkWell(
          borderRadius: BorderRadius.circular(8.r),
          // Touch: focus + activate in one tap (handheld-sized target).
          onTap: () {
            setState(() => _focus = index);
            unawaited(_activate(index));
          },
          onHover: (hovering) {
            if (hovering && _focus != index) {
              setState(() => _focus = index);
            }
          },
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: 48.r),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 14.r, vertical: 12.r),
              child: Row(
                children: [
                  Icon(icon, size: 22.r, color: iconColor),
                  SizedBox(width: 12.r),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 14.r,
                        fontWeight: FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
