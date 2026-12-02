import 'dart:convert';
import 'dart:io';

import 'package:neostation/services/logger_service.dart';

/// Thin client for NeoOS `neoos-host` (JSON CLI → later D-Bus).
///
/// Returns null / empty when not on NeoOS so the app stays portable.
class NeoOsHostService {
  NeoOsHostService._();
  static final NeoOsHostService instance = NeoOsHostService._();

  static const _bin = 'neoos-host';

  Future<bool> get isNeoOs async {
    final status = await getStatus();
    return status?['neoos'] == true;
  }

  Future<Map<String, dynamic>?> getStatus() => _call('GetStatus');

  Future<Map<String, dynamic>?> getFirstboot() => _call('GetFirstboot');

  Future<Map<String, dynamic>?> setFirstbootStep(String step) =>
      _call('SetFirstbootStep', {'step': step});

  Future<Map<String, dynamic>?> applyLocale(String locale) =>
      _call('ApplyLocale', {'locale': locale});

  Future<Map<String, dynamic>?> applyTimezone(String timezone) =>
      _call('ApplyTimezone', {'timezone': timezone});

  /// Full IANA list from `timedatectl list-timezones` (NeoOS host).
  Future<List<String>> listTimezones() async {
    final raw = await _callRaw('ListTimezones');
    if (raw is List) {
      return raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
    }
    return const ['UTC'];
  }

  /// GeoIP timezone guess once Wi‑Fi/Ethernet is up.
  Future<String?> detectTimezone() async {
    final r = await _call('DetectTimezone');
    final tz = r?['timezone']?.toString();
    return (tz != null && tz.isNotEmpty) ? tz : null;
  }

  Future<List<Map<String, dynamic>>> listWifi() async {
    final raw = await _callRaw('ListWifi');
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return const [];
  }

  Future<Map<String, dynamic>?> networkReady() => _call('NetworkReady');

  Future<Map<String, dynamic>?> connectWifi(String ssid, String password) =>
      _call('ConnectWifi', {'ssid': ssid, 'password': password});

  Future<Map<String, dynamic>?> setUserPassword(String password) =>
      _call('SetUserPassword', {'password': password});

  Future<Map<String, dynamic>?> checkUpdates() => _call('CheckUpdates');

  Future<Map<String, dynamic>?> completeFirstboot() =>
      _call('CompleteFirstboot');

  /// SD → internal install probe. `available: false` → OOBE skips the step.
  Future<Map<String, dynamic>?> internalInstallDetect() =>
      _call('InternalInstallDetect');

  /// Destructive UFS install. UI must confirm; prefer carry none|minimal|full.
  Future<Map<String, dynamic>?> internalInstallApply({
    String preset = 'balanced',
    String carry = 'none',
    bool formatSd = false,
    int? customAndroidGib,
  }) => _call('InternalInstallApply', {
    'preset': preset,
    'carry': carry,
    'format_sd': formatSd,
    'custom_android_gib': ?customAndroidGib,
  });

  /// Wipe installer SD for game storage (only when not booted from that SD).
  Future<Map<String, dynamic>?> formatSdDetect() => _call('FormatSdDetect');

  Future<Map<String, dynamic>?> formatSdApply() => _call('FormatSdApply');

  /// After SD→internal install: queue wipe for the next internal boot.
  Future<Map<String, dynamic>?> formatSdQueue() => _call('FormatSdQueue');

  Future<Map<String, dynamic>?> switchSession(String target) =>
      _call('SwitchSession', {'target': target});

  Future<Map<String, dynamic>?> setDefaultSession(String target) =>
      _call('SetDefaultSession', {'target': target});

  Future<dynamic> getDefaultSession() => _callRaw('GetDefaultSession');

  Future<Map<String, dynamic>?> setRemote(Map<String, dynamic> flags) =>
      _call('SetRemote', flags);

  Future<Map<String, dynamic>?> reboot() => _call('Reboot');

  /// Reboot into OpenABL / ABL (Qualcomm ``bootloader`` reboot reason).
  Future<Map<String, dynamic>?> rebootBootloader() => _call('RebootBootloader');

  Future<Map<String, dynamic>?> powerOff() => _call('PowerOff');

  Future<Map<String, dynamic>?> suspend() => _call('Suspend');

  Future<Map<String, dynamic>?> _call(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    final raw = await _callRaw(method, args);
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return null;
  }

  Future<dynamic> _callRaw(String method, [Map<String, dynamic>? args]) async {
    if (!Platform.isLinux) return null;
    try {
      final result = await Process.run(_bin, [
        method,
        if (args != null) jsonEncode(args),
      ]);
      if (result.exitCode != 0 && (result.stdout as String).isEmpty) {
        LoggerService.instance.w('neoos-host $method failed: ${result.stderr}');
        return null;
      }
      final out = (result.stdout as String).trim();
      if (out.isEmpty) return null;
      return jsonDecode(out);
    } on ProcessException {
      return null;
    } catch (e) {
      LoggerService.instance.w('neoos-host $method error: $e');
      return null;
    }
  }
}
