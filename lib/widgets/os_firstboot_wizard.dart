import 'package:flutter/material.dart';
import 'package:flutter_localization/flutter_localization.dart';
import 'package:neostation/l10n/app_locale.dart';
import 'package:neostation/services/logger_service.dart';
import 'package:neostation/services/neoos_host_service.dart';
import 'package:neostation/services/startup_language.dart';
import 'package:neostation/utils/gamepad_nav.dart';
import 'package:neostation/widgets/wizard_frame.dart';
import 'package:neostation/widgets/wizard_language_picker.dart';
import 'package:provider/provider.dart';
import 'package:neostation/providers/sqlite_config_provider.dart';

/// SteamOS-shaped **OS** firstboot for NeoOS. Runs before [SetupWizard].
class OsFirstbootWizard extends StatefulWidget {
  const OsFirstbootWizard({super.key, required this.onComplete});

  final Future<void> Function() onComplete;

  @override
  State<OsFirstbootWizard> createState() => _OsFirstbootWizardState();
}

class _OsFirstbootWizardState extends State<OsFirstbootWizard> {
  static const _steps = [
    'welcome',
    'language',
    'timezone',
    'wifi',
    'password',
    'updates',
    'tailscale',
    'storage',
  ];

  final _host = NeoOsHostService.instance;
  int _index = 0;
  bool _busy = false;
  String? _error;
  String _language = 'en';

  final _wifiPassword = TextEditingController();
  final _userPassword = TextEditingController();
  final _userPasswordConfirm = TextEditingController();
  List<Map<String, dynamic>> _networks = [];
  String? _selectedSsid;
  String _timezone = 'UTC';

  double get _u => WizardFrame.unitOf(context);

  @override
  void initState() {
    super.initState();
    _language = supportedLanguageFor(
      WidgetsBinding.instance.platformDispatcher.locale,
    );
    _restore();
  }

  @override
  void dispose() {
    _wifiPassword.dispose();
    _userPassword.dispose();
    _userPasswordConfirm.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final fb = await _host.getFirstboot();
    if (fb == null || !mounted) return;
    final step = fb['step'] as String? ?? 'welcome';
    final i = _steps.indexOf(step);
    if (i >= 0) setState(() => _index = i);
    if (_steps[_index] == 'wifi') {
      final net = await _host.networkReady();
      if (net?['ready'] == true && mounted) {
        setState(() => _index = _steps.indexOf('password'));
        await _host.setFirstbootStep('password');
      } else {
        _networks = await _host.listWifi();
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _goNext() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await _applyCurrent()) return;
      if (_index >= _steps.length - 1) {
        final done = await _host.completeFirstboot();
        if (done == null || done['ok'] != true) {
          setState(() {
            _error = done?['error']?.toString() ??
                AppLocale.osFirstbootCompleteFailed.getString(context);
          });
          return;
        }
        await widget.onComplete();
        return;
      }
      setState(() => _index++);
      await _host.setFirstbootStep(_steps[_index]);
      if (_steps[_index] == 'wifi') {
        final ready = await _host.networkReady();
        if (ready?['ready'] == true) {
          setState(() => _index = _steps.indexOf('password'));
          await _host.setFirstbootStep('password');
        } else {
          _networks = await _host.listWifi();
          setState(() {});
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _applyCurrent() async {
    switch (_steps[_index]) {
      case 'language':
        await _host.applyLocale(_posixLocale(_language));
        return true;
      case 'timezone':
        await _host.applyTimezone(_timezone);
        return true;
      case 'wifi':
        if (_selectedSsid == null) {
          setState(
            () => _error = AppLocale.osFirstbootPickNetwork.getString(context),
          );
          return false;
        }
        final r = await _host.connectWifi(_selectedSsid!, _wifiPassword.text);
        if (r?['ok'] != true) {
          setState(() {
            _error = (r?['stderr'] as String?)?.isNotEmpty == true
                ? r!['stderr'] as String
                : AppLocale.osFirstbootWifiFailed.getString(context);
          });
          return false;
        }
        return true;
      case 'password':
        if (_userPassword.text.isEmpty ||
            _userPassword.text != _userPasswordConfirm.text) {
          setState(
            () => _error =
                AppLocale.osFirstbootPasswordMismatch.getString(context),
          );
          return false;
        }
        final r = await _host.setUserPassword(_userPassword.text);
        if (r?['ok'] != true) {
          LoggerService.instance.w('SetUserPassword: ${r?['stderr']}');
          setState(() {
            _error = (r?['stderr'] as String?)?.isNotEmpty == true
                ? r!['stderr'] as String
                : AppLocale.osFirstbootPasswordFailed.getString(context);
          });
          return false;
        }
        return true;
      case 'updates':
        await _host.checkUpdates();
        return true;
      default:
        return true;
    }
  }

  void _selectLanguage(String code) {
    if (code == _language) return;
    setState(() => _language = code);
    context.read<SqliteConfigProvider>().updateAppLanguage(code);
  }

  /// Best-effort POSIX locale for localectl from NeoStation language codes.
  static String _posixLocale(String code) {
    const map = {
      'en': 'en_US.UTF-8',
      'de': 'de_DE.UTF-8',
      'es': 'es_ES.UTF-8',
      'fr': 'fr_FR.UTF-8',
      'it': 'it_IT.UTF-8',
      'pt': 'pt_BR.UTF-8',
      'ru': 'ru_RU.UTF-8',
      'ja': 'ja_JP.UTF-8',
      'ko': 'ko_KR.UTF-8',
      'zh': 'zh_CN.UTF-8',
      'zh_Hant': 'zh_TW.UTF-8',
      'id': 'id_ID.UTF-8',
    };
    return map[code] ?? 'en_US.UTF-8';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final step = _index + 1;
    return Scaffold(
      body: SafeArea(
        child: WizardFrame(
          step: step,
          total: _steps.length,
          stepLabel: AppLocale.wizardStepOf
              .getString(context)
              .replaceAll('{step}', '$step')
              .replaceAll('{total}', '${_steps.length}'),
          color: theme.colorScheme.onSurface,
          content: _buildContent(theme),
          buttons: _buildButtons(theme),
        ),
      ),
    );
  }

  Widget _buildContent(ThemeData theme) {
    final titleStyle = TextStyle(
      fontSize: WizardFrame.fontOf(context, 22),
      fontWeight: FontWeight.w600,
    );
    final bodyStyle = TextStyle(fontSize: WizardFrame.fontOf(context, 14));

    switch (_steps[_index]) {
      case 'welcome':
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              AppLocale.osFirstbootWelcomeTitle.getString(context),
              style: titleStyle,
              textAlign: TextAlign.center,
            ),
            SizedBox(height: _u * 12),
            Text(
              AppLocale.osFirstbootWelcomeBody.getString(context),
              style: bodyStyle,
              textAlign: TextAlign.center,
            ),
          ],
        );
      case 'language':
        return WizardLanguagePicker(
          selected: _language,
          onSelected: _selectLanguage,
          unit: _u,
        );
      case 'timezone':
        return _listPick(
          title: AppLocale.osFirstbootTimezoneTitle.getString(context),
          items: const [
            'UTC',
            'America/New_York',
            'America/Los_Angeles',
            'Europe/London',
            'Europe/Amsterdam',
            'Europe/Berlin',
            'Asia/Tokyo',
            'Australia/Sydney',
          ],
          selected: _timezone,
          onSelect: (z) => setState(() => _timezone = z),
          titleStyle: titleStyle,
        );
      case 'wifi':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppLocale.osFirstbootWifiTitle.getString(context),
              style: titleStyle,
            ),
            SizedBox(height: _u * 8),
            Expanded(
              child: ListView(
                children: [
                  for (final n in _networks)
                    ListTile(
                      title: Text('${n['ssid']}'),
                      subtitle: Text('${n['signal']}%  ${n['security']}'),
                      selected: _selectedSsid == n['ssid'],
                      onTap: () => setState(
                        () => _selectedSsid = n['ssid'] as String?,
                      ),
                    ),
                ],
              ),
            ),
            TextField(
              controller: _wifiPassword,
              obscureText: true,
              decoration: InputDecoration(
                labelText: AppLocale.password.getString(context),
              ),
            ),
          ],
        );
      case 'password':
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              AppLocale.osFirstbootPasswordTitle.getString(context),
              style: titleStyle,
              textAlign: TextAlign.center,
            ),
            SizedBox(height: _u * 16),
            TextField(
              controller: _userPassword,
              obscureText: true,
              decoration: InputDecoration(
                labelText: AppLocale.password.getString(context),
              ),
            ),
            SizedBox(height: _u * 8),
            TextField(
              controller: _userPasswordConfirm,
              obscureText: true,
              decoration: InputDecoration(
                labelText:
                    AppLocale.osFirstbootPasswordConfirm.getString(context),
              ),
            ),
          ],
        );
      case 'updates':
        return Text(
          AppLocale.osFirstbootUpdatesBody.getString(context),
          style: bodyStyle,
          textAlign: TextAlign.center,
        );
      case 'tailscale':
        return Text(
          AppLocale.osFirstbootTailscaleBody.getString(context),
          style: bodyStyle,
          textAlign: TextAlign.center,
        );
      case 'storage':
        return Text(
          AppLocale.osFirstbootStorageBody.getString(context),
          style: bodyStyle,
          textAlign: TextAlign.center,
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _listPick({
    required String title,
    required List<String> items,
    required String selected,
    required ValueChanged<String> onSelect,
    required TextStyle titleStyle,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: titleStyle),
        SizedBox(height: _u * 8),
        Expanded(
          child: ListView(
            children: [
              for (final item in items)
                ListTile(
                  title: Text(item),
                  selected: selected == item,
                  onTap: () => onSelect(item),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildButtons(ThemeData theme) {
    final primaryLabel = _index == 0
        ? AppLocale.wizardStartSetup.getString(context)
        : (_index >= _steps.length - 1
            ? AppLocale.confirm.getString(context)
            : AppLocale.next.getString(context));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null)
          Padding(
            padding: EdgeInsets.only(bottom: _u * 8),
            child: Text(
              _error!,
              style: TextStyle(
                color: theme.colorScheme.error,
                fontSize: WizardFrame.fontOf(context, 12),
              ),
            ),
          ),
        Row(
          children: [
            if (_index > 0)
              Expanded(
                child: GamepadControl(
                  iconPath: 'assets/images/gamepad/Xbox_B_button.png',
                  label: AppLocale.back.getString(context),
                  onTap: _busy
                      ? null
                      : () async {
                          setState(() {
                            _index--;
                            _error = null;
                          });
                          await _host.setFirstbootStep(_steps[_index]);
                        },
                  backgroundColor: theme.colorScheme.tertiaryFixed,
                  textColor: theme.colorScheme.onTertiaryFixed,
                ),
              ),
            if (_index > 0) SizedBox(width: _u * 8),
            Expanded(
              child: GamepadControl(
                iconPath: 'assets/images/gamepad/Xbox_A_button.png',
                label: primaryLabel,
                onTap: _busy ? null : _goNext,
                busy: _busy,
                backgroundColor: theme.colorScheme.tertiary,
                textColor: theme.colorScheme.onTertiary,
              ),
            ),
          ],
        ),
        if (_steps[_index] == 'updates' || _steps[_index] == 'tailscale')
          Padding(
            padding: EdgeInsets.only(top: _u * 8),
            child: TextButton(
              onPressed: _busy ? null : _goNext,
              child: Text(AppLocale.skipForNow.getString(context)),
            ),
          ),
      ],
    );
  }
}
