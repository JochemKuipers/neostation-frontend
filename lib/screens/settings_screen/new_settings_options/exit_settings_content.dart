import 'package:flutter_localization/flutter_localization.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neostation/l10n/app_locale.dart';
import 'package:neostation/services/neoos_host_service.dart';
import 'package:neostation/utils/adaptive_scroll.dart';

import 'settings_title.dart';
import 'widgets/setting_row.dart';
import 'widgets/settings_action_button.dart';

/// Exit / power panel.
///
/// On NeoOS (shell): Switch to Desktop, boot default, Restart, Shut down —
/// no "exit application". Elsewhere: confirm-quit for a normal desktop window.
class ExitSettingsContent extends StatefulWidget {
  final bool isContentFocused;
  final int selectedContentIndex;
  final VoidCallback onExitPressed;
  final VoidCallback onCancel;

  /// When true, show OS session/power actions instead of quitting NeoStation.
  final bool shellMode;

  const ExitSettingsContent({
    super.key,
    required this.isContentFocused,
    required this.selectedContentIndex,
    required this.onExitPressed,
    required this.onCancel,
    this.shellMode = false,
  });

  @override
  State<ExitSettingsContent> createState() => ExitSettingsContentState();
}

class ExitSettingsContentState extends State<ExitSettingsContent> {
  final _host = NeoOsHostService.instance;
  final _scroll = ScrollController();
  final _scroller = AdaptiveScroller();
  final _keys = List.generate(4, (_) => GlobalKey());

  static const _iSwitchDesktop = 0;
  static const _iBootSession = 1;
  static const _iReboot = 2;
  static const _iPowerOff = 3;

  String _bootSession = 'gamemode';
  String _statusLine = '';

  @override
  void initState() {
    super.initState();
    if (widget.shellMode) {
      _reloadBoot();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reloadBoot() async {
    final status = await _host.getStatus();
    if (!mounted) return;
    setState(() {
      final boot = status?['default_session'];
      if (boot is String && boot.isNotEmpty) _bootSession = boot;
    });
  }

  int getItemCount() => widget.shellMode ? 4 : 1;

  void scrollToIndex(int index) {
    if (!widget.shellMode) return;
    _scroller.ensureVisibleIndex(index, keys: _keys, controller: _scroll);
  }

  Future<void> selectItem(int index) async {
    if (widget.shellMode) {
      if (index == _iSwitchDesktop) {
        await _host.switchSession('desktop');
        if (!mounted) return;
        setState(
          () => _statusLine = AppLocale.neoosSwitchDesktopQueued.getString(
            context,
          ),
        );
        return;
      }
      if (index == _iBootSession) {
        final next = _bootSession == 'gamemode' ? 'desktop' : 'gamemode';
        await _host.setDefaultSession(next);
        if (!mounted) return;
        setState(() => _bootSession = next);
        return;
      }
      if (index == _iReboot) {
        await _host.reboot();
        return;
      }
      if (index == _iPowerOff) {
        await _host.powerOff();
      }
      return;
    }
    if (index == 0) {
      widget.onExitPressed();
    } else {
      widget.onCancel();
    }
  }

  bool _focused(int i) =>
      widget.isContentFocused && widget.selectedContentIndex == i;

  @override
  Widget build(BuildContext context) {
    if (widget.shellMode) {
      return _buildShellPower(context);
    }
    return _buildQuitApp(context);
  }

  Widget _buildShellPower(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsTitle(
          title: AppLocale.neoosPowerMenu.getString(context),
          subtitle: AppLocale.neoosSwitchDesktopHint.getString(context),
        ),
        if (_statusLine.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: 8.r),
            child: Text(
              _statusLine,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        Expanded(
          child: ListView(
            controller: _scroll,
            children: [
              SettingRow(
                key: _keys[_iSwitchDesktop],
                title: AppLocale.neoosSwitchDesktop.getString(context),
                subtitle: AppLocale.neoosSwitchDesktopHint.getString(context),
                focused: _focused(_iSwitchDesktop),
                onTap: () => selectItem(_iSwitchDesktop),
                trailing: SettingsActionButton(
                  icon: Symbols.desktop_windows_rounded,
                  selected: _focused(_iSwitchDesktop),
                ),
              ),
              SizedBox(height: 8.r),
              SettingRow(
                key: _keys[_iBootSession],
                title: AppLocale.neoosBootSession.getString(context),
                subtitle: _bootSession == 'desktop'
                    ? AppLocale.neoosBootDesktop.getString(context)
                    : AppLocale.neoosBootGamemode.getString(context),
                focused: _focused(_iBootSession),
                onTap: () => selectItem(_iBootSession),
                trailing: SettingsActionButton(
                  icon: Symbols.restart_alt_rounded,
                  selected: _focused(_iBootSession),
                ),
              ),
              SizedBox(height: 8.r),
              SettingRow(
                key: _keys[_iReboot],
                title: AppLocale.neoosReboot.getString(context),
                subtitle: AppLocale.neoosRebootHint.getString(context),
                focused: _focused(_iReboot),
                onTap: () => selectItem(_iReboot),
                trailing: SettingsActionButton(
                  icon: Symbols.restart_alt_rounded,
                  selected: _focused(_iReboot),
                ),
              ),
              SizedBox(height: 8.r),
              SettingRow(
                key: _keys[_iPowerOff],
                title: AppLocale.neoosPowerOff.getString(context),
                subtitle: AppLocale.neoosPowerOffHint.getString(context),
                focused: _focused(_iPowerOff),
                onTap: () => selectItem(_iPowerOff),
                trailing: SettingsActionButton(
                  icon: Symbols.power_settings_new_rounded,
                  selected: _focused(_iPowerOff),
                  isDestructive: true,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildQuitApp(BuildContext context) {
    final theme = Theme.of(context);
    final isExitFocused =
        widget.isContentFocused && widget.selectedContentIndex == 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsTitle(
          title: AppLocale.exitApplication.getString(context),
          subtitle: AppLocale.exitConfirmation.getString(context),
        ),
        SizedBox(height: 12.r),
        Center(
          child: SizedBox(
            width: 120.r,
            child: ElevatedButton.icon(
              onPressed: widget.onExitPressed,
              icon: Icon(Symbols.power_settings_new_rounded, size: 16.r),
              label: Text(
                AppLocale.confirmExit.getString(context),
                style: TextStyle(fontSize: 8.r, fontWeight: FontWeight.bold),
              ),
              style: ButtonStyle(
                backgroundColor: WidgetStateProperty.all(
                  isExitFocused
                      ? theme.colorScheme.error
                      : theme.colorScheme.error.withValues(alpha: 0.1),
                ),
                foregroundColor: WidgetStateProperty.all(
                  isExitFocused
                      ? theme.colorScheme.onError
                      : theme.colorScheme.error,
                ),
                padding: WidgetStateProperty.all(
                  EdgeInsets.symmetric(vertical: 8.r, horizontal: 12.r),
                ),
                side: WidgetStateProperty.all(
                  BorderSide(
                    color: theme.colorScheme.error,
                    width: isExitFocused ? 2.r : 1.r,
                  ),
                ),
                shape: WidgetStateProperty.all(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6.r),
                  ),
                ),
                elevation: WidgetStateProperty.all(isExitFocused ? 2 : 0),
                overlayColor: WidgetStateProperty.resolveWith<Color?>(
                  (Set<WidgetState> states) => Colors.transparent,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
