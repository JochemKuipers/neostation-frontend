import 'package:flutter_localization/flutter_localization.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neostation/l10n/app_locale.dart';
import 'package:neostation/services/game_service.dart';
import 'package:neostation/services/neoos_host_service.dart';
import 'package:neostation/utils/adaptive_scroll.dart';
import 'package:neostation/utils/gamepad_nav.dart';
import 'package:neostation/widgets/confirm_action_dialog.dart';
import 'package:neostation/widgets/custom_toggle_switch.dart';

import 'settings_title.dart';
import 'widgets/setting_row.dart';
import 'widgets/settings_action_button.dart';

/// NeoOS-only shell settings: network + remote + optional SD→internal install.
/// Session/power (Desktop, boot default, Restart, Shut down) live under Exit.
class NeoOsSystemSettingsContent extends StatefulWidget {
  const NeoOsSystemSettingsContent({
    super.key,
    required this.isContentFocused,
    required this.selectedContentIndex,
  });

  final bool isContentFocused;
  final int selectedContentIndex;

  @override
  State<NeoOsSystemSettingsContent> createState() =>
      NeoOsSystemSettingsContentState();
}

class NeoOsSystemSettingsContentState
    extends State<NeoOsSystemSettingsContent> {
  final _host = NeoOsHostService.instance;
  final _scroll = ScrollController();
  final _scroller = AdaptiveScroller();
  final _keys = List.generate(10, (_) => GlobalKey());

  Map<String, dynamic>? _status;
  List<Map<String, dynamic>> _wifi = [];
  String _statusLine = '';
  bool _installAvailable = false;
  bool _formatSdAvailable = false;
  bool _formatSdPending = false;
  bool _installBusy = false;

  static const _iWifiRefresh = 0;
  static const _iRemoteSsh = 1;
  static const _iRemoteDesktop = 2;
  static const _iTailscale = 3;
  // Dynamic trailing actions: install and/or format-sd.
  static const _iInstallBase = 4;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int get _iInstall => _installAvailable ? _iInstallBase : -1;
  int get _iFormatSd {
    if (!_formatSdAvailable) return -1;
    return _installAvailable ? _iInstallBase + 1 : _iInstallBase;
  }

  int getItemCount() {
    var n = _iInstallBase;
    if (_installAvailable) n++;
    if (_formatSdAvailable) n++;
    return n;
  }

  void scrollToIndex(int index) {
    _scroller.ensureVisibleIndex(index, keys: _keys, controller: _scroll);
  }

  Future<void> selectItem(int index) async {
    if (_installBusy) return;
    if (index == _iWifiRefresh) {
      await _reloadWifi();
      return;
    }
    if (index == _iRemoteSsh) {
      await _toggleRemote('remote_ssh');
      return;
    }
    if (index == _iRemoteDesktop) {
      await _toggleRemote('remote_desktop');
      return;
    }
    if (index == _iTailscale) {
      await _toggleRemote('tailscale');
      return;
    }
    if (index == _iInstall && _installAvailable) {
      await _runInternalInstallFlow();
      return;
    }
    if (index == _iFormatSd && _formatSdAvailable) {
      await _runFormatSdFlow();
    }
  }

  Future<void> _reload() async {
    final status = await _host.getStatus();
    final detect = await _host.internalInstallDetect();
    final sd = await _host.formatSdDetect();
    if (!mounted) return;
    setState(() {
      _status = status;
      _installAvailable = detect?['available'] == true;
      _formatSdAvailable = sd?['can_format_now'] == true;
      _formatSdPending = sd?['pending'] == true;
    });
    await _reloadWifi();
    if (!mounted) return;
    if (_formatSdPending && _formatSdAvailable) {
      setState(() {
        _statusLine = AppLocale.neoosFormatSdHint.getString(context);
      });
    }
  }

  Future<void> _reloadWifi() async {
    final list = await _host.listWifi();
    if (!mounted) return;
    setState(() {
      _wifi = list;
      _statusLine = list.isEmpty
          ? AppLocale.neoosWifiNone.getString(context)
          : AppLocale.neoosWifiFound
                .getString(context)
                .replaceFirst('{count}', '${list.length}');
    });
  }

  Future<void> _toggleRemote(String key) async {
    final cur = Map<String, dynamic>.from(_status ?? {});
    final next = !(cur[key] == true);
    final updated = await _host.setRemote({
      'remote_ssh': key == 'remote_ssh' ? next : cur['remote_ssh'] == true,
      'remote_desktop': key == 'remote_desktop'
          ? next
          : cur['remote_desktop'] == true,
      'tailscale': key == 'tailscale' ? next : cur['tailscale'] == true,
    });
    if (!mounted) return;
    setState(() {
      _status = {...?_status, ...?updated};
      _statusLine = AppLocale.neoosRemoteUpdated.getString(context);
    });
  }

  Future<void> _runInternalInstallFlow() async {
    final choice =
        await showDialog<({String preset, String carry, bool formatSd})>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const _InternalInstallPickerDialog(),
        );
    if (choice == null || !mounted) return;

    final confirmed = await ConfirmActionDialog.show(
      context,
      title: AppLocale.neoosInternalInstall.getString(context),
      body: AppLocale.neoosInternalInstallConfirm.getString(context),
      confirmLabel: AppLocale.osFirstbootInternalInstall.getString(context),
      icon: Symbols.hard_drive_rounded,
      maxWidth: 420,
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _installBusy = true;
      _statusLine = AppLocale.osFirstbootInternalRunning.getString(context);
    });
    try {
      final res = await _host.internalInstallApply(
        preset: choice.preset,
        carry: choice.carry,
        formatSd: choice.formatSd && choice.carry != 'none',
      );
      if (!mounted) return;
      if (res == null || res['ok'] != true) {
        setState(() {
          _statusLine =
              res?['error']?.toString() ??
              AppLocale.osFirstbootInternalFailed.getString(context);
        });
        return;
      }
      setState(() {
        _statusLine =
            res['message']?.toString() ??
            AppLocale.osFirstbootInternalDone.getString(context);
        _installAvailable = false;
      });
    } finally {
      if (mounted) setState(() => _installBusy = false);
    }
  }

  Future<void> _runFormatSdFlow() async {
    final confirmed = await ConfirmActionDialog.show(
      context,
      title: AppLocale.neoosFormatSd.getString(context),
      body: AppLocale.neoosFormatSdConfirm.getString(context),
      confirmLabel: AppLocale.neoosFormatSd.getString(context),
      icon: Symbols.delete_forever_rounded,
      maxWidth: 420,
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _installBusy = true;
      _statusLine = AppLocale.neoosFormatSdHint.getString(context);
    });
    try {
      final res = await _host.formatSdApply();
      if (!mounted) return;
      if (res == null || res['ok'] != true) {
        setState(() {
          _statusLine =
              res?['error']?.toString() ??
              AppLocale.neoosFormatSdFailed.getString(context);
        });
        return;
      }
      setState(() {
        _statusLine = AppLocale.neoosFormatSdDone.getString(context);
        _formatSdAvailable = false;
        _formatSdPending = false;
      });
    } finally {
      if (mounted) setState(() => _installBusy = false);
    }
  }

  bool _focused(int i) =>
      widget.isContentFocused && widget.selectedContentIndex == i;

  bool _remote(String key) => _status?[key] == true;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsTitle(
          title: AppLocale.neoosSystem.getString(context),
          subtitle: AppLocale.neoosSystemSubtitle.getString(context),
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
                key: _keys[_iWifiRefresh],
                title: AppLocale.neoosWifi.getString(context),
                subtitle: _wifi.isEmpty
                    ? AppLocale.neoosWifiRefreshHint.getString(context)
                    : _wifi.take(3).map((e) => e['ssid']).join(', '),
                focused: _focused(_iWifiRefresh),
                onTap: () => selectItem(_iWifiRefresh),
                trailing: SettingsActionButton(
                  icon: Symbols.refresh_rounded,
                  selected: _focused(_iWifiRefresh),
                ),
              ),
              SizedBox(height: 8.r),
              SettingRow(
                key: _keys[_iRemoteSsh],
                title: AppLocale.neoosRemoteSsh.getString(context),
                subtitle: AppLocale.neoosRemoteOffDefault.getString(context),
                focused: _focused(_iRemoteSsh),
                onTap: () => selectItem(_iRemoteSsh),
                trailing: CustomToggleSwitch(
                  value: _remote('remote_ssh'),
                  onChanged: (_) => selectItem(_iRemoteSsh),
                ),
              ),
              SizedBox(height: 8.r),
              SettingRow(
                key: _keys[_iRemoteDesktop],
                title: AppLocale.neoosRemoteDesktop.getString(context),
                subtitle: AppLocale.neoosRemoteOffDefault.getString(context),
                focused: _focused(_iRemoteDesktop),
                onTap: () => selectItem(_iRemoteDesktop),
                trailing: CustomToggleSwitch(
                  value: _remote('remote_desktop'),
                  onChanged: (_) => selectItem(_iRemoteDesktop),
                ),
              ),
              SizedBox(height: 8.r),
              SettingRow(
                key: _keys[_iTailscale],
                title: AppLocale.neoosTailscale.getString(context),
                subtitle: AppLocale.neoosRemoteOffDefault.getString(context),
                focused: _focused(_iTailscale),
                onTap: () => selectItem(_iTailscale),
                trailing: CustomToggleSwitch(
                  value: _remote('tailscale'),
                  onChanged: (_) => selectItem(_iTailscale),
                ),
              ),
              if (_installAvailable) ...[
                SizedBox(height: 8.r),
                SettingRow(
                  key: _keys[_iInstall],
                  title: AppLocale.neoosInternalInstall.getString(context),
                  subtitle: _installBusy
                      ? AppLocale.osFirstbootInternalRunning.getString(context)
                      : AppLocale.neoosInternalInstallHint.getString(context),
                  focused: _focused(_iInstall),
                  onTap: () => selectItem(_iInstall),
                  trailing: SettingsActionButton(
                    icon: Symbols.hard_drive_rounded,
                    selected: _focused(_iInstall),
                  ),
                ),
              ],
              if (_formatSdAvailable) ...[
                SizedBox(height: 8.r),
                SettingRow(
                  key: _keys[_iFormatSd],
                  title: AppLocale.neoosFormatSd.getString(context),
                  subtitle: _formatSdPending
                      ? AppLocale.osFirstbootFormatSdBody.getString(context)
                      : AppLocale.neoosFormatSdHint.getString(context),
                  focused: _focused(_iFormatSd),
                  onTap: () => selectItem(_iFormatSd),
                  trailing: SettingsActionButton(
                    icon: Symbols.delete_forever_rounded,
                    selected: _focused(_iFormatSd),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Pick Android size preset + carry-over (+ optional SD format) before confirm.
class _InternalInstallPickerDialog extends StatefulWidget {
  const _InternalInstallPickerDialog();

  @override
  State<_InternalInstallPickerDialog> createState() =>
      _InternalInstallPickerDialogState();
}

class _InternalInstallPickerDialogState
    extends State<_InternalInstallPickerDialog> {
  static const _presets = ['keep_android_large', 'balanced', 'neoos_large'];
  static const _carries = ['none', 'minimal', 'full'];

  String _preset = 'balanced';
  String _carry = 'minimal';
  bool _formatSd = false;

  /// Flat focus: presets then carries then optional format row. A confirms.
  int _focus = 1;
  late final GamepadNavigation _gamepadNav;

  int get _optionCount =>
      _presets.length + _carries.length + (_carry != 'none' ? 1 : 0);

  @override
  void initState() {
    super.initState();
    _gamepadNav = GamepadNavigation(
      onSelectItem: _confirm,
      onBack: () {
        if (mounted) Navigator.of(context).pop();
      },
      onNavigateUp: () => _move(-1),
      onNavigateDown: () => _move(1),
      onNavigateLeft: () => _move(-1),
      onNavigateRight: () => _move(1),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _gamepadNav.initialize();
      GamepadNavigationManager.pushLayer(
        'neoos_internal_install_picker',
        onActivate: () => _gamepadNav.activate(),
        onDeactivate: () => _gamepadNav.deactivate(),
      );
    });
  }

  @override
  void dispose() {
    GamepadNavigationManager.popLayer('neoos_internal_install_picker');
    _gamepadNav.dispose();
    super.dispose();
  }

  void _move(int delta) {
    setState(() {
      final n = _optionCount;
      _focus = (_focus + delta) % n;
      if (_focus < 0) _focus += n;
      if (_focus < _presets.length) {
        _preset = _presets[_focus];
      } else if (_focus < _presets.length + _carries.length) {
        _carry = _carries[_focus - _presets.length];
        if (_carry == 'none') _formatSd = false;
      } else {
        _formatSd = !_formatSd;
      }
    });
  }

  void _confirm() {
    Navigator.of(context).pop((
      preset: _preset,
      carry: _carry,
      formatSd: _formatSd && _carry != 'none',
    ));
  }

  String _presetLabel(String preset) {
    switch (preset) {
      case 'keep_android_large':
        return AppLocale.osFirstbootPresetKeepAndroid.getString(context);
      case 'neoos_large':
        return AppLocale.osFirstbootPresetNeoosLarge.getString(context);
      case 'balanced':
      default:
        return AppLocale.osFirstbootPresetBalanced.getString(context);
    }
  }

  String _carryLabel(String carry) {
    switch (carry) {
      case 'minimal':
        return AppLocale.osFirstbootCarryMinimal.getString(context);
      case 'full':
        return AppLocale.osFirstbootCarryFull.getString(context);
      case 'none':
      default:
        return AppLocale.osFirstbootCarryNone.getString(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      backgroundColor: theme.cardColor,
      title: Text(
        AppLocale.neoosInternalInstall.getString(context),
        style: theme.textTheme.titleMedium,
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                AppLocale.osFirstbootInternalWarn.getString(context),
                style: theme.textTheme.bodySmall,
              ),
              SizedBox(height: 12.r),
              Text(
                AppLocale.osFirstbootInternalPreset.getString(context),
                style: theme.textTheme.labelLarge,
              ),
              for (var i = 0; i < _presets.length; i++)
                ListTile(
                  dense: true,
                  selected: _preset == _presets[i],
                  selectedTileColor: theme.colorScheme.primary.withValues(
                    alpha: 0.15,
                  ),
                  title: Text(_presetLabel(_presets[i])),
                  trailing: _preset == _presets[i]
                      ? Icon(
                          Icons.check,
                          color: theme.colorScheme.primary,
                          size: 20.r,
                        )
                      : null,
                  onTap: () => setState(() {
                    _preset = _presets[i];
                    _focus = i;
                  }),
                ),
              SizedBox(height: 8.r),
              Text(
                AppLocale.osFirstbootCarryTitle.getString(context),
                style: theme.textTheme.labelLarge,
              ),
              for (var i = 0; i < _carries.length; i++)
                ListTile(
                  dense: true,
                  selected: _carry == _carries[i],
                  selectedTileColor: theme.colorScheme.primary.withValues(
                    alpha: 0.15,
                  ),
                  title: Text(_carryLabel(_carries[i])),
                  trailing: _carry == _carries[i]
                      ? Icon(
                          Icons.check,
                          color: theme.colorScheme.primary,
                          size: 20.r,
                        )
                      : null,
                  onTap: () => setState(() {
                    _carry = _carries[i];
                    _focus = _presets.length + i;
                    if (_carry == 'none') _formatSd = false;
                  }),
                ),
              if (_carry != 'none') ...[
                SizedBox(height: 8.r),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    AppLocale.osFirstbootFormatSdTitle.getString(context),
                  ),
                  subtitle: Text(
                    AppLocale.osFirstbootFormatSdBody.getString(context),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  value: _formatSd,
                  onChanged: (v) => setState(() {
                    _formatSd = v;
                    _focus = _presets.length + _carries.length;
                  }),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppLocale.cancel.getString(context)),
        ),
        ElevatedButton(
          onPressed: _confirm,
          child: Text(AppLocale.next.getString(context)),
        ),
      ],
    );
  }
}
