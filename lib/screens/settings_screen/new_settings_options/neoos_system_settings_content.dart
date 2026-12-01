import 'package:flutter_localization/flutter_localization.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:neostation/l10n/app_locale.dart';
import 'package:neostation/services/neoos_host_service.dart';
import 'package:neostation/utils/adaptive_scroll.dart';
import 'package:neostation/widgets/custom_toggle_switch.dart';

import 'settings_title.dart';
import 'widgets/setting_row.dart';
import 'widgets/settings_action_button.dart';

/// NeoOS-only shell settings: network + remote.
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
  final _keys = List.generate(8, (_) => GlobalKey());

  Map<String, dynamic>? _status;
  List<Map<String, dynamic>> _wifi = [];
  String _statusLine = '';

  static const _iWifiRefresh = 0;
  static const _iRemoteSsh = 1;
  static const _iRemoteDesktop = 2;
  static const _iTailscale = 3;
  static const _count = 4;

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

  int getItemCount() => _count;

  void scrollToIndex(int index) {
    _scroller.ensureVisibleIndex(index, keys: _keys, controller: _scroll);
  }

  Future<void> selectItem(int index) async {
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
    }
  }

  Future<void> _reload() async {
    final status = await _host.getStatus();
    if (!mounted) return;
    setState(() => _status = status);
    await _reloadWifi();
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
            ],
          ),
        ),
      ],
    );
  }
}
