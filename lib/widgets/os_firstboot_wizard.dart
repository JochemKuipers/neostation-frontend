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

/// SteamOS-shaped firstboot OOBE for NeoOS (the only wizard on NeoOS images).
///
/// App library onboarding ([SetupWizard]) is skipped on NeoOS — ROM folders /
/// art packs stay in Settings. Non-NeoOS builds still use [SetupWizard] alone.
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
    // Skipped by default (A = Skip). Only offered when booted from SD.
    'internal_install',
  ];

  final _host = NeoOsHostService.instance;
  int _index = 0;
  bool _busy = false;
  String? _error;
  String _language = 'en';

  /// null = still probing; false = hide/auto-skip; true = show configure.
  bool? _internalAvailable;

  /// configure | running | format_sd | done
  String _internalPhase = 'configure';

  /// fresh resize uses custom GiB; occupied replaces Linux only (no slider).
  String _internalMode = 'fresh';
  int _androidMinGib = 8;
  int _androidMaxGib = 64;
  int _androidGib = 32;
  bool _destroyAck = false;
  bool _formatSdAck = false;
  String? _internalDoneMessage;

  final _wifiPassword = TextEditingController();
  final _wifiPasswordFocus = FocusNode();
  final _userPassword = TextEditingController();
  final _userPasswordFocus = FocusNode();
  final _userPasswordConfirm = TextEditingController();
  final _userPasswordConfirmFocus = FocusNode();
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
        if (_busy) return;
        // Password step: A on first field advances to confirm (not submit).
        if (_steps[_index] == 'password' && _userPasswordFocus.hasFocus) {
          _focusUserPasswordConfirm();
          return;
        }
        _goNext();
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
        if (_steps[_index] == 'password') _enterPasswordStep();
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
                (_internalPhase == 'configure' ||
                    _internalPhase == 'format_sd'))) {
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
      // D-pad only moves the highlight — A / tap confirms (opens password).
      _highlightWifi(ssids[next]);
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
    _wifiPasswordFocus.dispose();
    _userPassword.dispose();
    _userPasswordFocus.dispose();
    _userPasswordConfirm.dispose();
    _userPasswordConfirmFocus.dispose();
    _timezoneFilter.dispose();
    _timezoneScroll.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final fb = await _host.getFirstboot();
    if (fb == null || !mounted) return;
    var step = fb['step'] as String? ?? 'welcome';
    // Removed tip step — resume past it onto internal install.
    if (step == 'storage') step = 'internal_install';
    // Host may still report the last applied step after install; never park
    // on a finished marker that isn't in [_steps].
    if (step == 'done') step = 'internal_install';
    final i = _steps.indexOf(step);
    if (i >= 0) setState(() => _index = i);
    if (_steps[_index] == 'timezone') {
      await _ensureTimezones();
    }
    if (_steps[_index] == 'wifi') {
      await _enterWifiStep();
    }
    if (_steps[_index] == 'password') {
      _enterPasswordStep();
    }
    // Resume into install: detect / auto-complete. Without this call,
    // [_internalAvailable] stays null → infinite spinner on step N of N.
    if (_steps[_index] == 'internal_install') {
      await _enterInternalInstallStep();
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
      // Successful submit — hide OSK; next step re-opens if it needs a field.
      NeoOskController.instance?.dismiss();
      FocusManager.instance.primaryFocus?.unfocus();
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
      } else if (_steps[_index] == 'password') {
        _enterPasswordStep();
      } else if (_steps[_index] == 'internal_install') {
        await _enterInternalInstallStep();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// B within the install sub-flow.
  bool _internalBackWithinStep() {
    switch (_internalPhase) {
      case 'format_sd':
        setState(() {
          _internalPhase = 'done';
          _internalDoneMessage = null;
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
      _internalPhase = 'configure';
      _internalAvailable = null;
      _internalDoneMessage = null;
      _destroyAck = false;
      _formatSdAck = false;
      _error = null;
    });
    // Already on internal (or detect failed) → finish OOBE; never spin forever.
    final det = await _host.internalInstallDetect();
    if (!mounted) return;
    final available = det?['available'] == true;
    if (!available) {
      await _finishOsFirstbootFromInternalStep(
        det?['reason']?.toString() ?? 'unavailable',
      );
      return;
    }
    final mode = '${det?['mode'] ?? 'fresh'}';
    final minG = _asInt(det?['android_min_gib'], 8);
    final maxG = _asInt(det?['android_max_gib'], minG);
    final balanced = mode == 'fresh' && maxG > minG
        ? ((minG + maxG) / 2).round().clamp(minG, maxG)
        : minG;
    setState(() {
      _internalAvailable = true;
      _internalMode = mode;
      _androidMinGib = minG;
      _androidMaxGib = maxG < minG ? minG : maxG;
      _androidGib = balanced;
      _internalPhase = 'configure';
    });
  }

  /// Last OOBE step when install cannot run (already internal / not on SD).
  Future<void> _finishOsFirstbootFromInternalStep(String _) async {
    setState(() {
      _internalAvailable = false;
      _internalPhase = 'done';
      _internalDoneMessage = null;
      _busy = true;
    });
    final done = await _host.completeFirstboot();
    if (!mounted) return;
    if (done == null || done['ok'] != true) {
      setState(() {
        _busy = false;
        _error =
            done?['error']?.toString() ??
            AppLocale.osFirstbootCompleteFailed.getString(context);
      });
      return;
    }
    await widget.onComplete();
  }

  static int _asInt(Object? v, int fallback) {
    if (v is int) return v;
    if (v is num) return v.round();
    return int.tryParse('$v') ?? fallback;
  }

  int get _neoosGib {
    if (_internalMode != 'fresh') return 0;
    // Host enforces NeoOS floor; label is the shrink remainder vs max Android.
    return (_androidMaxGib - _androidGib).clamp(0, _androidMaxGib);
  }

  void _snapAndroidPreset(String preset) {
    final minG = _androidMinGib;
    final maxG = _androidMaxGib;
    setState(() {
      switch (preset) {
        case 'keep_android_large':
          _androidGib = maxG;
        case 'neoos_large':
          _androidGib = minG;
        case 'balanced':
        default:
          _androidGib = ((minG + maxG) / 2).round().clamp(minG, maxG);
      }
    });
  }

  Future<void> _runInternalInstall() async {
    if (!_destroyAck) return;
    setState(() {
      _busy = true;
      _error = null;
      _internalPhase = 'running';
    });
    try {
      final res = await _host.internalInstallApply(
        // ponytail: always custom+gib on fresh; occupied ignores size.
        preset: _internalMode == 'fresh' ? 'custom' : 'balanced',
        carry: 'minimal',
        formatSd: false,
        customAndroidGib: _internalMode == 'fresh' ? _androidGib : null,
      );
      if (!mounted) return;
      if (res == null || res['ok'] != true) {
        setState(() {
          _error =
              res?['error']?.toString() ??
              AppLocale.osFirstbootInternalFailed.getString(context);
          _internalPhase = 'configure';
          _destroyAck = false;
        });
        return;
      }
      setState(() {
        _internalPhase = 'format_sd';
        _formatSdAck = false;
        _error = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _queueFormatSd() async {
    if (!_formatSdAck) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await _host.formatSdQueue();
      if (!mounted) return;
      if (res == null || res['ok'] != true) {
        setState(() {
          _error =
              res?['error']?.toString() ??
              AppLocale.neoosFormatSdFailed.getString(context);
        });
        return;
      }
      setState(() {
        _internalPhase = 'done';
        _internalDoneMessage = null;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Finish firstboot flag, then reboot (OpenABL menu or normal).
  Future<void> _finishAndReboot({required bool bootloader}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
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
      final r = bootloader
          ? await _host.rebootBootloader()
          : await _host.reboot();
      if (!mounted) return;
      if (r == null || r['ok'] != true) {
        setState(() {
          _error =
              r?['stderr']?.toString() ??
              r?['hint']?.toString() ??
              AppLocale.osFirstbootCompleteFailed.getString(context);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _applyCurrent() async {
    switch (_steps[_index]) {
      case 'internal_install':
        // A / Next = skip configure / skip format; Confirm finishes OOBE.
        if (_internalPhase == 'done' || _internalAvailable == false) {
          return true;
        }
        if (_internalPhase == 'configure') {
          return true; // skip install
        }
        if (_internalPhase == 'format_sd') {
          setState(() {
            _internalPhase = 'done';
            _internalDoneMessage = null;
          });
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
        return _connectSelectedWifi();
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

  /// Move highlight only (D-pad). Does not open the password field.
  void _highlightWifi(String ssid) {
    if (ssid == _selectedSsid) return;
    setState(() {
      _selectedSsid = ssid;
      _keepCurrentWifi = ssid == _activeWifiSsid;
      _error = null;
      if (!_keepCurrentWifi) _wifiPassword.clear();
    });
  }

  /// Confirm SSID (A / list tap): open password when needed.
  void _confirmWifi(String ssid) {
    final same = ssid == _selectedSsid;
    setState(() {
      _selectedSsid = ssid;
      _keepCurrentWifi = ssid == _activeWifiSsid;
      _error = null;
      if (!same && !_keepCurrentWifi) _wifiPassword.clear();
    });
    if (!_keepCurrentWifi && _networkNeedsPassword(ssid)) {
      _focusWifiPassword();
    }
  }

  /// Focus password + open OSK. Enter / OSK done retries via [_goNext].
  void _focusWifiPassword() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      NeoOskController.instance?.attach(
        _wifiPassword,
        onDone: () {
          if (!_busy) _goNext();
        },
        brightness: Theme.of(context).brightness,
      );
      _wifiPasswordFocus.requestFocus();
    });
  }

  /// Auto-focus the password field when landing on the password step.
  void _enterPasswordStep() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusUserPassword();
    });
  }

  void _focusUserPassword() {
    NeoOskController.instance?.attach(
      _userPassword,
      onDone: () {
        if (!_busy) _focusUserPasswordConfirm();
      },
      brightness: Theme.of(context).brightness,
    );
    _userPasswordFocus.requestFocus();
  }

  void _focusUserPasswordConfirm() {
    NeoOskController.instance?.attach(
      _userPasswordConfirm,
      onDone: () {
        if (!_busy) _goNext();
      },
      brightness: Theme.of(context).brightness,
    );
    _userPasswordConfirmFocus.requestFocus();
  }

  /// Connect (or prompt for password). Failed password stays on the step so
  /// the user can edit and retry. Success advances via [_goNext].
  Future<bool> _connectSelectedWifi() async {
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
      setState(() => _error = null);
      _focusWifiPassword();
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
      if (needsPass) _focusWifiPassword();
      return false;
    }
    NeoOskController.instance?.dismiss();
    return true;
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
              focusNode: _userPasswordFocus,
              obscureText: true,
              autofocus: true,
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => _focusUserPasswordConfirm(),
              onTap: _focusUserPassword,
              decoration: InputDecoration(
                labelText: AppLocale.password.getString(context),
              ),
            ),
            SizedBox(height: _u * 8),
            TextField(
              controller: _userPasswordConfirm,
              focusNode: _userPasswordConfirmFocus,
              obscureText: true,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) {
                if (!_busy) _goNext();
              },
              onTap: _focusUserPasswordConfirm,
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
      case 'configure':
        return _internalConfigureBody(titleStyle, bodyStyle, theme);
      case 'format_sd':
        return _internalFormatSdBody(titleStyle, bodyStyle, theme);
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
        return _internalDoneBody(titleStyle, bodyStyle, theme);
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _internalDoneBody(
    TextStyle titleStyle,
    TextStyle bodyStyle,
    ThemeData theme,
  ) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AppLocale.osFirstbootOpenAblTitle.getString(context),
            style: titleStyle,
            textAlign: TextAlign.center,
          ),
          SizedBox(height: _u * 10),
          Text(
            AppLocale.osFirstbootOpenAblBody.getString(context),
            style: bodyStyle,
            textAlign: TextAlign.center,
          ),
          if (_internalDoneMessage != null) ...[
            SizedBox(height: _u * 8),
            Text(
              _internalDoneMessage!,
              style: bodyStyle,
              textAlign: TextAlign.center,
            ),
          ],
          SizedBox(height: _u * 20),
          SizedBox(
            height: _u * 52,
            child: FilledButton(
              onPressed: _busy
                  ? null
                  : () => _finishAndReboot(bootloader: true),
              style: FilledButton.styleFrom(
                textStyle: TextStyle(
                  fontSize: WizardFrame.fontOf(context, 18),
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
              child: Text(
                AppLocale.osFirstbootRebootOpenAbl.getString(context),
              ),
            ),
          ),
          SizedBox(height: _u * 10),
          SizedBox(
            height: _u * 48,
            child: OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _finishAndReboot(bootloader: false),
              style: OutlinedButton.styleFrom(
                textStyle: TextStyle(
                  fontSize: WizardFrame.fontOf(context, 16),
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: Text(AppLocale.osFirstbootRebootNormal.getString(context)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _internalConfigureBody(
    TextStyle titleStyle,
    TextStyle bodyStyle,
    ThemeData theme,
  ) {
    final showSlider =
        _internalMode == 'fresh' && _androidMaxGib > _androidMinGib;
    final androidLabel = AppLocale.osFirstbootAndroidGib
        .getString(context)
        .replaceAll('{gib}', '$_androidGib');
    final neoosLabel = AppLocale.osFirstbootNeoosGib
        .getString(context)
        .replaceAll('{gib}', '$_neoosGib');
    return SingleChildScrollView(
      child: Column(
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
          SizedBox(height: _u * 6),
          Text(
            AppLocale.osFirstbootInternalWarn.getString(context),
            style: bodyStyle.copyWith(color: theme.colorScheme.error),
            textAlign: TextAlign.center,
          ),
          if (showSlider) ...[
            SizedBox(height: _u * 16),
            Text(
              AppLocale.osFirstbootInternalPreset.getString(context),
              style: titleStyle.copyWith(
                fontSize: WizardFrame.fontOf(context, 16),
              ),
            ),
            SizedBox(height: _u * 8),
            Text(
              '$androidLabel  ·  $neoosLabel',
              style: bodyStyle.copyWith(fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
            Slider(
              value: _androidGib.toDouble(),
              min: _androidMinGib.toDouble(),
              max: _androidMaxGib.toDouble(),
              divisions: (_androidMaxGib - _androidMinGib).clamp(1, 256),
              label: '$_androidGib GiB',
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _androidGib = v.round()),
            ),
            Wrap(
              spacing: _u * 8,
              runSpacing: _u * 6,
              alignment: WrapAlignment.center,
              children: [
                for (final e in [
                  ('neoos_large', AppLocale.osFirstbootPresetNeoosLarge),
                  ('balanced', AppLocale.osFirstbootPresetBalanced),
                  (
                    'keep_android_large',
                    AppLocale.osFirstbootPresetKeepAndroid,
                  ),
                ])
                  ChoiceChip(
                    label: Text(e.$2.getString(context)),
                    selected: _androidGib == _presetGib(e.$1),
                    onSelected: _busy ? null : (_) => _snapAndroidPreset(e.$1),
                  ),
              ],
            ),
          ],
          SizedBox(height: _u * 16),
          CheckboxListTile(
            value: _destroyAck,
            onChanged: _busy
                ? null
                : (v) => setState(() => _destroyAck = v ?? false),
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              AppLocale.osFirstbootDestroyAck.getString(context),
              style: TextStyle(
                fontSize: WizardFrame.fontOf(context, 14),
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.error,
              ),
            ),
          ),
          SizedBox(height: _u * 12),
          SizedBox(
            height: _u * 52,
            child: FilledButton(
              onPressed: (_busy || !_destroyAck) ? null : _runInternalInstall,
              style: FilledButton.styleFrom(
                textStyle: TextStyle(
                  fontSize: WizardFrame.fontOf(context, 18),
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
              child: Text(
                AppLocale.osFirstbootInstallToInternal.getString(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  int _presetGib(String preset) {
    final minG = _androidMinGib;
    final maxG = _androidMaxGib;
    switch (preset) {
      case 'keep_android_large':
        return maxG;
      case 'neoos_large':
        return minG;
      case 'balanced':
      default:
        return ((minG + maxG) / 2).round().clamp(minG, maxG);
    }
  }

  Widget _internalFormatSdBody(
    TextStyle titleStyle,
    TextStyle bodyStyle,
    ThemeData theme,
  ) {
    return SingleChildScrollView(
      child: Column(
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
          SizedBox(height: _u * 16),
          CheckboxListTile(
            value: _formatSdAck,
            onChanged: _busy
                ? null
                : (v) => setState(() => _formatSdAck = v ?? false),
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              AppLocale.osFirstbootFormatSdAck.getString(context),
              style: TextStyle(
                fontSize: WizardFrame.fontOf(context, 14),
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.error,
              ),
            ),
          ),
          SizedBox(height: _u * 12),
          SizedBox(
            height: _u * 52,
            child: FilledButton(
              onPressed: (_busy || !_formatSdAck) ? null : _queueFormatSd,
              style: FilledButton.styleFrom(
                textStyle: TextStyle(
                  fontSize: WizardFrame.fontOf(context, 18),
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
              child: Text(
                AppLocale.osFirstbootFormatSdAction.getString(context),
              ),
            ),
          ),
        ],
      ),
    );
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
                        onTap: () => _confirmWifi(ssid),
                      );
                    },
                  ),
          ),
        ),
        if (showPass) ...[
          SizedBox(height: _u * 6),
          TextField(
            controller: _wifiPassword,
            focusNode: _wifiPasswordFocus,
            obscureText: true,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) {
              if (!_busy) _goNext();
            },
            onTap: _focusWifiPassword,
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
    } else if (onInternal && _internalPhase == 'configure') {
      primaryLabel = AppLocale.osFirstbootInternalSkip.getString(context);
    } else if (onInternal && _internalPhase == 'format_sd') {
      primaryLabel = AppLocale.osFirstbootFormatSdSkip.getString(context);
    } else if (onInternal && _internalPhase == 'running') {
      primaryLabel = AppLocale.osFirstbootInternalRunning.getString(context);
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
                          if (_steps[_index] == 'password') {
                            _enterPasswordStep();
                          }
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
            padding: EdgeInsets.only(top: _u * 10),
            child: SizedBox(
              height: _u * 48,
              width: double.infinity,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  textStyle: TextStyle(
                    fontSize: WizardFrame.fontOf(context, 18),
                    fontWeight: FontWeight.w600,
                  ),
                  padding: EdgeInsets.symmetric(
                    vertical: _u * 12,
                    horizontal: _u * 16,
                  ),
                ),
                onPressed: _busy ? null : _goNext,
                child: Text(AppLocale.skipForNow.getString(context)),
              ),
            ),
          ),
      ],
    );
  }
}
