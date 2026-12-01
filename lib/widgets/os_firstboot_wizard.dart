import 'package:material_ui/material_ui.dart';
import 'package:flutter_localization/flutter_localization.dart';
import 'package:neostation/l10n/app_locale.dart';
import 'package:neostation/services/logger_service.dart';
import 'package:neostation/services/neoos_host_service.dart';
import 'package:neostation/services/startup_language.dart';
import 'package:neostation/services/game_service.dart'
    show GamepadNavigationManager;
import 'package:neostation/utils/gamepad_nav.dart';
import 'package:neostation/widgets/core_footer.dart';
import 'package:neostation/widgets/osk/neo_osk_controller.dart';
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
  // Wi-Fi before timezone so we can geo-detect TZ once online.
  static const _steps = [
    'welcome',
    'language',
    'wifi',
    'timezone',
    'password',
    'updates',
    'tailscale',
    'storage',
    // Skipped by default (A = Skip). Only offered when booted from SD.
    'internal_install',
  ];

  final _host = NeoOsHostService.instance;
  int _index = 0;
  bool _busy = false;
  String? _error;
  String _language = 'en';

  /// null = still probing; false = hide/auto-skip; true = show offer.
  bool? _internalAvailable;

  /// offer | preset | carry | format_sd | running | done
  String _internalPhase = 'offer';
  String _internalPreset = 'balanced';
  String _internalCarry = 'minimal';
  bool _internalFormatSd = false;
  String? _internalDoneMessage;

  final _wifiPassword = TextEditingController();
  final _userPassword = TextEditingController();
  final _userPasswordConfirm = TextEditingController();
  final _timezoneFilter = TextEditingController();
  final _timezoneScroll = ScrollController();
  List<Map<String, dynamic>> _networks = [];
  String? _selectedSsid;
  String? _activeWifiSsid;
  bool _wifiScanning = false;

  /// When already associated, A may continue without reconnecting.
  bool _keepCurrentWifi = false;
  String _timezone = 'UTC';
  List<String> _timezones = const ['UTC'];
  GamepadNavigation? _gamepadNav;

  double get _u => WizardFrame.unitOf(context);

  @override
  void initState() {
    super.initState();
    _language = supportedLanguageFor(
      WidgetsBinding.instance.platformDispatcher.locale,
    );
    _timezoneFilter.addListener(() {
      if (mounted) setState(() {});
    });
    _initGamepad();
    _restore();
  }

  List<String> get _filteredTimezones {
    final q = _timezoneFilter.text.trim().toLowerCase();
    if (q.isEmpty) return _timezones;
    return _timezones.where((z) => z.toLowerCase().contains(q)).toList();
  }

  Future<void> _ensureTimezones({bool detect = true}) async {
    final zones = await _host.listTimezones();
    if (!mounted || zones.isEmpty) return;
    var selected = _timezone;
    if (detect) {
      final guessed = await _host.detectTimezone();
      if (guessed != null && zones.contains(guessed)) {
        selected = guessed;
      }
    }
    if (!zones.contains(selected)) {
      selected = zones.contains('UTC') ? 'UTC' : zones.first;
    }
    if (!mounted) return;
    setState(() {
      _timezones = zones;
      _timezone = selected;
    });
    final i = _filteredTimezones.indexOf(selected);
    if (i >= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollTimezoneIntoView(i);
      });
    }
  }

  static const _gamepadLayerId = 'os_firstboot';

  void _initGamepad() {
    // Spec: fully gamepad-navigable (docs/fork/NEOSTATION_FIRSTBOOT.md).
    // Register with GamepadNavigationManager so NeoOsk's modal layer can
    // displace this one (direct activate() alone never yields).
    _gamepadNav = GamepadNavigation(
      canHandleInput: () => !NeoOskController.isCapturingInput,
      onSelectItem: () {
        if (!_busy) _goNext();
      },
      onBack: () {
        if (_busy || _index <= 0) return;
        if (_steps[_index] == 'internal_install' && _internalBackWithinStep()) {
          return;
        }
        setState(() {
          _index--;
          _error = null;
        });
        _host.setFirstbootStep(_steps[_index]);
      },
      onWestButton: () {
        if (_busy) return;
        if (_steps[_index] == 'wifi') {
          _enterWifiStep();
          return;
        }
        if (_steps[_index] == 'updates' ||
            _steps[_index] == 'tailscale' ||
            (_steps[_index] == 'internal_install' &&
                (_internalPhase == 'offer' || _internalPhase == 'format_sd'))) {
          _goNext();
        }
      },
      onNavigateUp: () => _moveSelection(
        _steps[_index] == 'language' ? -WizardLanguagePicker.columns : -1,
      ),
      onNavigateDown: () => _moveSelection(
        _steps[_index] == 'language' ? WizardLanguagePicker.columns : 1,
      ),
      onNavigateLeft: () => _moveSelection(-1),
      onNavigateRight: () => _moveSelection(1),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _gamepadNav!.initialize();
      GamepadNavigationManager.pushLayer(
        _gamepadLayerId,
        onActivate: () => _gamepadNav?.activate(),
        onDeactivate: () => _gamepadNav?.deactivate(),
      );
    });
  }

  void _moveSelection(int delta) {
    final step = _steps[_index];
    if (step == 'language') {
      _selectLanguage(WizardLanguagePicker.move(_language, delta));
      return;
    }
    if (step == 'timezone') {
      final list = _filteredTimezones;
      if (list.isEmpty) return;
      final i = list.indexOf(_timezone);
      final next = (i < 0 ? 0 : i) + (delta > 0 ? 1 : -1);
      if (next < 0 || next >= list.length) return;
      setState(() => _timezone = list[next]);
      _scrollTimezoneIntoView(next);
      return;
    }
    if (step == 'wifi' && _networks.isNotEmpty) {
      final ssids = _networks.map((n) => '${n['ssid']}').toList();
      final i = _selectedSsid == null ? -1 : ssids.indexOf(_selectedSsid!);
      final next = (i < 0 ? 0 : i) + (delta > 0 ? 1 : -1);
      if (next < 0 || next >= ssids.length) return;
      _selectWifi(ssids[next]);
    }
  }

  void _scrollTimezoneIntoView(int index) {
    if (!_timezoneScroll.hasClients) return;
    const itemExtent = 48.0;
    final target = index * itemExtent;
    final view = _timezoneScroll.position;
    if (target < view.pixels ||
        target > view.pixels + view.viewportDimension - itemExtent) {
      _timezoneScroll.animateTo(
        target.clamp(0.0, view.maxScrollExtent),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void dispose() {
    GamepadNavigationManager.popLayer(_gamepadLayerId);
    _gamepadNav?.deactivate();
    _gamepadNav?.dispose();
    _wifiPassword.dispose();
    _userPassword.dispose();
    _userPasswordConfirm.dispose();
    _timezoneFilter.dispose();
    _timezoneScroll.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final fb = await _host.getFirstboot();
    if (fb == null || !mounted) return;
    final step = fb['step'] as String? ?? 'welcome';
    final i = _steps.indexOf(step);
    if (i >= 0) setState(() => _index = i);
    if (_steps[_index] == 'timezone') {
      await _ensureTimezones();
    }
    if (_steps[_index] == 'wifi') {
      await _enterWifiStep();
    }
  }

  /// Wired → skip Wi-Fi. Already-on-wifi → still show step (change or continue).
  Future<void> _enterWifiStep() async {
    final net = await _host.networkReady();
    if (!mounted) return;
    // Spec: auto-continue only when Ethernet (etc.) is up - not Wi-Fi.
    if (net?['ready'] == true) {
      setState(() => _index = _steps.indexOf('timezone'));
      await _host.setFirstbootStep('timezone');
      await _ensureTimezones();
      return;
    }
    final active = net?['ssid']?.toString();
    setState(() {
      _activeWifiSsid = (active != null && active.isNotEmpty) ? active : null;
      _keepCurrentWifi = _activeWifiSsid != null;
      if (_keepCurrentWifi) _selectedSsid = _activeWifiSsid;
      _wifiScanning = true;
    });
    final networks = await _host.listWifi();
    if (!mounted) return;
    setState(() {
      _networks = networks;
      _wifiScanning = false;
    });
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
            _error =
                done?['error']?.toString() ??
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
        await _enterWifiStep();
      } else if (_steps[_index] == 'timezone') {
        await _ensureTimezones();
      } else if (_steps[_index] == 'internal_install') {
        await _enterInternalInstallStep();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// B within the install sub-flow: format_sd→carry→preset→offer.
  bool _internalBackWithinStep() {
    switch (_internalPhase) {
      case 'format_sd':
        setState(() {
          _internalPhase = 'carry';
          _internalFormatSd = false;
          _error = null;
        });
        return true;
      case 'carry':
        setState(() {
          _internalPhase = 'preset';
          _error = null;
        });
        return true;
      case 'preset':
        setState(() {
          _internalPhase = 'offer';
          _error = null;
        });
        return true;
      case 'done':
      case 'running':
        return true; // stay put
      default:
        return false;
    }
  }

  Future<void> _enterInternalInstallStep() async {
    setState(() {
      _internalPhase = 'offer';
      _internalAvailable = null;
      _internalDoneMessage = null;
      _internalCarry = 'minimal';
      _internalPreset = 'balanced';
      _internalFormatSd = false;
    });
    final det = await _host.internalInstallDetect();
    if (!mounted) return;
    final available = det?['available'] == true;
    setState(() => _internalAvailable = available);
    if (!available) {
      // Not on SD / too small / already internal → finish OOBE (last step).
      final done = await _host.completeFirstboot();
      if (!mounted) return;
      if (done == null || done['ok'] != true) {
        setState(() {
          _error =
              done?['error']?.toString() ??
              AppLocale.osFirstbootCompleteFailed.getString(context);
        });
        return;
      }
      await widget.onComplete();
    }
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

  Future<void> _runInternalInstall() async {
    setState(() {
      _busy = true;
      _error = null;
      _internalPhase = 'running';
    });
    try {
      final res = await _host.internalInstallApply(
        preset: _internalPreset,
        carry: _internalCarry,
        formatSd: _internalFormatSd && _internalCarry != 'none',
      );
      if (!mounted) return;
      if (res == null || res['ok'] != true) {
        setState(() {
          _error =
              res?['error']?.toString() ??
              AppLocale.osFirstbootInternalFailed.getString(context);
          _internalPhase = _internalCarry != 'none' ? 'format_sd' : 'carry';
        });
        return;
      }
      setState(() {
        _internalPhase = 'done';
        _internalDoneMessage =
            res['message']?.toString() ??
            AppLocale.osFirstbootInternalDone.getString(context);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _applyCurrent() async {
    switch (_steps[_index]) {
      case 'internal_install':
        // A / Next = skip unless we finished install (then finish OOBE).
        if (_internalPhase == 'done' || _internalAvailable == false) {
          return true;
        }
        if (_internalPhase == 'offer') {
          return true; // skip
        }
        if (_internalPhase == 'preset') {
          setState(() => _internalPhase = 'carry');
          return false; // stay on step
        }
        if (_internalPhase == 'carry') {
          if (_internalCarry != 'none') {
            setState(() {
              _internalPhase = 'format_sd';
              _internalFormatSd = false; // skip default
            });
            return false;
          }
          await _runInternalInstall();
          return false;
        }
        if (_internalPhase == 'format_sd') {
          // A = skip format (default); Install body button sets yes.
          _internalFormatSd = false;
          await _runInternalInstall();
          return false;
        }
        return false;
      case 'language':
        await _host.applyLocale(_posixLocale(_language));
        return true;
      case 'timezone':
        await _host.applyTimezone(_timezone);
        return true;
      case 'wifi':
        if (_keepCurrentWifi &&
            _activeWifiSsid != null &&
            (_selectedSsid == null || _selectedSsid == _activeWifiSsid)) {
          return true;
        }
        if (_selectedSsid == null) {
          setState(
            () => _error = AppLocale.osFirstbootPickNetwork.getString(context),
          );
          return false;
        }
        final needsPass = _networkNeedsPassword(_selectedSsid!);
        if (needsPass && _wifiPassword.text.isEmpty) {
          setState(() => _error = AppLocale.password.getString(context));
          return false;
        }
        final r = await _host.connectWifi(
          _selectedSsid!,
          needsPass ? _wifiPassword.text : '',
        );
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
            () => _error = AppLocale.osFirstbootPasswordMismatch.getString(
              context,
            ),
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

  bool _networkNeedsPassword(String ssid) {
    for (final n in _networks) {
      if (n['ssid'] == ssid) {
        final sec = '${n['security'] ?? ''}'.trim();
        return sec.isNotEmpty && sec != '--';
      }
    }
    return true;
  }

  void _selectWifi(String ssid) {
    setState(() {
      _selectedSsid = ssid;
      _keepCurrentWifi = ssid == _activeWifiSsid;
      _error = null;
      if (!_keepCurrentWifi) _wifiPassword.clear();
    });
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
        return _timezonePicker(theme, titleStyle);
      case 'wifi':
        return _wifiPicker(theme, titleStyle, bodyStyle);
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
                labelText: AppLocale.osFirstbootPasswordConfirm.getString(
                  context,
                ),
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
      case 'internal_install':
        return _internalInstallBody(titleStyle, bodyStyle, theme);
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _internalInstallBody(
    TextStyle titleStyle,
    TextStyle bodyStyle,
    ThemeData theme,
  ) {
    if (_internalAvailable == null) {
      return const Center(child: CircularProgressIndicator());
    }
    switch (_internalPhase) {
      case 'preset':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppLocale.osFirstbootInternalPreset.getString(context),
              style: titleStyle,
            ),
            SizedBox(height: _u * 6),
            Text(
              AppLocale.osFirstbootInternalWarn.getString(context),
              style: bodyStyle,
            ),
            SizedBox(height: _u * 8),
            for (final p in const [
              'keep_android_large',
              'balanced',
              'neoos_large',
            ])
              ListTile(
                selected: _internalPreset == p,
                title: Text(_presetLabel(p)),
                onTap: () => setState(() => _internalPreset = p),
              ),
          ],
        );
      case 'carry':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppLocale.osFirstbootCarryTitle.getString(context),
              style: titleStyle,
            ),
            SizedBox(height: _u * 8),
            for (final e in [
              ('none', AppLocale.osFirstbootCarryNone),
              ('minimal', AppLocale.osFirstbootCarryMinimal),
              ('full', AppLocale.osFirstbootCarryFull),
            ])
              ListTile(
                selected: _internalCarry == e.$1,
                title: Text(e.$2.getString(context)),
                onTap: () => setState(() => _internalCarry = e.$1),
              ),
          ],
        );
      case 'format_sd':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppLocale.osFirstbootFormatSdTitle.getString(context),
              style: titleStyle,
              textAlign: TextAlign.center,
            ),
            SizedBox(height: _u * 8),
            Text(
              AppLocale.osFirstbootFormatSdBody.getString(context),
              style: bodyStyle,
              textAlign: TextAlign.center,
            ),
            SizedBox(height: _u * 12),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _internalFormatSd = true);
                      await _runInternalInstall();
                    },
              child: Text(AppLocale.osFirstbootFormatSdYes.getString(context)),
            ),
          ],
        );
      case 'running':
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(),
            SizedBox(height: _u * 12),
            Text(
              AppLocale.osFirstbootInternalRunning.getString(context),
              style: bodyStyle,
              textAlign: TextAlign.center,
            ),
          ],
        );
      case 'done':
        return Text(
          _internalDoneMessage ??
              AppLocale.osFirstbootInternalDone.getString(context),
          style: bodyStyle,
          textAlign: TextAlign.center,
        );
      case 'offer':
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppLocale.osFirstbootInternalTitle.getString(context),
              style: titleStyle,
              textAlign: TextAlign.center,
            ),
            SizedBox(height: _u * 8),
            Text(
              AppLocale.osFirstbootInternalBody.getString(context),
              style: bodyStyle,
              textAlign: TextAlign.center,
            ),
            SizedBox(height: _u * 12),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _internalPhase = 'preset'),
              child: Text(
                AppLocale.osFirstbootInternalInstall.getString(context),
              ),
            ),
          ],
        );
    }
  }

  Widget _wifiPicker(
    ThemeData theme,
    TextStyle titleStyle,
    TextStyle bodyStyle,
  ) {
    final showPass =
        _selectedSsid != null &&
        !_keepCurrentWifi &&
        _networkNeedsPassword(_selectedSsid!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          AppLocale.osFirstbootWifiTitle.getString(context),
          style: titleStyle,
        ),
        if (_activeWifiSsid != null) ...[
          SizedBox(height: _u * 6),
          Text(
            'Connected: $_activeWifiSsid - pick another or continue',
            style: bodyStyle,
          ),
        ],
        SizedBox(height: _u * 6),
        Expanded(
          child: Material(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.35,
            ),
            borderRadius: BorderRadius.circular(_u * 8),
            child: _wifiScanning
                ? const Center(child: CircularProgressIndicator())
                : _networks.isEmpty
                ? Center(
                    child: TextButton(
                      onPressed: _busy ? null : _enterWifiStep,
                      child: const Text('Scan again'),
                    ),
                  )
                : ListView.builder(
                    itemExtent: 80,
                    itemCount: _networks.length,
                    itemBuilder: (context, i) {
                      final n = _networks[i];
                      final ssid = '${n['ssid']}';
                      final selected = ssid == _selectedSsid;
                      // Absolute sizes - list rows were unreadable at dense defaults.
                      return ListTile(
                        selected: selected,
                        selectedTileColor: theme.colorScheme.primary.withValues(
                          alpha: 0.2,
                        ),
                        title: Text(
                          ssid,
                          style: TextStyle(
                            fontSize: 22,
                            height: 1.2,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                        subtitle: Text(
                          '${n['signal']}%  ${n['security']}'.trim(),
                          style: const TextStyle(fontSize: 15, height: 1.2),
                        ),
                        trailing: selected
                            ? Icon(
                                Icons.check,
                                size: 28,
                                color: theme.colorScheme.primary,
                              )
                            : null,
                        onTap: () => _selectWifi(ssid),
                      );
                    },
                  ),
          ),
        ),
        if (showPass) ...[
          SizedBox(height: _u * 6),
          TextField(
            controller: _wifiPassword,
            obscureText: true,
            decoration: InputDecoration(
              labelText: AppLocale.password.getString(context),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ],
      ],
    );
  }

  Widget _timezonePicker(ThemeData theme, TextStyle titleStyle) {
    final zones = _filteredTimezones;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          AppLocale.osFirstbootTimezoneTitle.getString(context),
          style: titleStyle,
        ),
        SizedBox(height: _u * 8),
        TextField(
          controller: _timezoneFilter,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Europe/Amsterdam',
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
        SizedBox(height: _u * 6),
        Expanded(
          child: Material(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.35,
            ),
            borderRadius: BorderRadius.circular(_u * 8),
            child: zones.isEmpty
                ? const Center(child: Text('No matches'))
                : ListView.builder(
                    controller: _timezoneScroll,
                    itemExtent: 48,
                    itemCount: zones.length,
                    itemBuilder: (context, i) {
                      final z = zones[i];
                      final selected = z == _timezone;
                      return ListTile(
                        dense: true,
                        selected: selected,
                        selectedTileColor: theme.colorScheme.primary.withValues(
                          alpha: 0.2,
                        ),
                        title: Text(z),
                        trailing: selected
                            ? Icon(
                                Icons.check,
                                color: theme.colorScheme.primary,
                              )
                            : null,
                        onTap: () => setState(() => _timezone = z),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildButtons(ThemeData theme) {
    final onWifi = _steps[_index] == 'wifi';
    final onInternal = _steps[_index] == 'internal_install';
    String primaryLabel;
    if (_index == 0) {
      primaryLabel = AppLocale.wizardStartSetup.getString(context);
    } else if (onInternal && _internalPhase == 'offer') {
      primaryLabel = AppLocale.osFirstbootInternalSkip.getString(context);
    } else if (onInternal && _internalPhase == 'preset') {
      primaryLabel = AppLocale.next.getString(context);
    } else if (onInternal && _internalPhase == 'carry') {
      primaryLabel = AppLocale.next.getString(context);
    } else if (onInternal && _internalPhase == 'format_sd') {
      primaryLabel = AppLocale.osFirstbootFormatSdSkip.getString(context);
    } else if (onInternal && _internalPhase == 'done') {
      primaryLabel = AppLocale.confirm.getString(context);
    } else if (onWifi && _keepCurrentWifi && _activeWifiSsid != null) {
      primaryLabel = AppLocale.next.getString(context);
    } else if (_index >= _steps.length - 1) {
      primaryLabel = AppLocale.confirm.getString(context);
    } else {
      primaryLabel = AppLocale.next.getString(context);
    }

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
                          if (_steps[_index] == 'internal_install' &&
                              _internalBackWithinStep()) {
                            return;
                          }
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
        // Internal offer: A is already Skip (Install is the outlined body button).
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
