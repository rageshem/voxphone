import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sip/models.dart';

/// Settings, accounts, history and contacts live in shared_preferences.
/// SIP passwords are kept only in secure storage (Windows Credential Manager via DPAPI).
class Store {
  Store(this._prefs);

  final SharedPreferences _prefs;
  static const _secure = FlutterSecureStorage();
  static const _maxHistory = 300;

  static Future<Store> open() async => Store(await SharedPreferences.getInstance());

  List<T> _list<T>(String key, T Function(Map<String, dynamic>) f) {
    final raw = _prefs.getString(key);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).map((e) => f(Map<String, dynamic>.from(e as Map))).toList();
    } catch (_) {
      return []; // corrupted data must never stop the app from starting
    }
  }

  Future<List<SipAccount>> loadAccounts() async {
    final list = _list('accounts', SipAccount.fromJson);
    for (final a in list) {
      try {
        a.password = await _secure.read(key: 'pw.${a.id}') ?? '';
      } catch (_) {
        a.password = '';
      }
    }
    return list;
  }

  Future<void> saveAccounts(List<SipAccount> list) async {
    await _prefs.setString('accounts', jsonEncode(list.map((a) => a.toJson()).toList()));
    for (final a in list) {
      await _secure.write(key: 'pw.${a.id}', value: a.password);
    }
  }

  Future<void> deleteAccountSecret(String id) => _secure.delete(key: 'pw.$id');

  List<HistoryEntry> loadHistory() => _list('history', HistoryEntry.fromJson);
  Future<void> saveHistory(List<HistoryEntry> l) =>
      _prefs.setString('history', jsonEncode(l.take(_maxHistory).map((e) => e.toJson()).toList()));

  List<Contact> loadContacts() => _list('contacts', Contact.fromJson);
  Future<void> saveContacts(List<Contact> l) => _prefs.setString('contacts', jsonEncode(l.map((e) => e.toJson()).toList()));

  Map<String, int> loadCodecPriorities() {
    final raw = _prefs.getString('codecs');
    if (raw == null) return {};
    try {
      return Map<String, int>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return {};
    }
  }

  Future<void> saveCodecPriorities(Map<String, int> m) => _prefs.setString('codecs', jsonEncode(m));

  bool get welcomeDone => _prefs.getBool('welcomeDone') ?? false;
  Future<void> setWelcomeDone(bool v) => _prefs.setBool('welcomeDone', v);
  String get lastDialed => _prefs.getString('lastDialed') ?? '';
  Future<void> setLastDialed(String v) => _prefs.setString('lastDialed', v);
  bool get allowDirect => _prefs.getBool('allowDirect') ?? true;
  Future<void> setAllowDirect(bool v) => _prefs.setBool('allowDirect', v);
  int get localPort => _prefs.getInt('localPort') ?? 0;
  Future<void> setLocalPort(int v) => _prefs.setInt('localPort', v);
  bool get sipLog => _prefs.getBool('sipLog') ?? false;
  Future<void> setSipLog(bool v) => _prefs.setBool('sipLog', v);
  String get sizeId => _prefs.getString('winSize') ?? 'small';
  Future<void> setSizeId(String v) => _prefs.setString('winSize', v);
  String get ringtone => _prefs.getString('ringtone') ?? 'classic';
  Future<void> setRingtone(String v) => _prefs.setString('ringtone', v);
  String get ringFile => _prefs.getString('ringFile') ?? '';
  Future<void> setRingFile(String v) => _prefs.setString('ringFile', v);
  String get ringName => _prefs.getString('ringName') ?? '';
  int get videoQuality => _prefs.getInt('videoQuality') ?? 1; // 0 low, 1 standard (VGA), 2 HD (720p)
  Future<void> setVideoQuality(int v) => _prefs.setInt('videoQuality', v);
  Future<void> setRingName(String v) => _prefs.setString('ringName', v);
  String get styleId => _prefs.getString('style') ?? 'glass_dark';
  Future<void> setStyleId(String v) => _prefs.setString('style', v);
  String get stun => _prefs.getString('stun') ?? '';
  Future<void> setStun(String v) => _prefs.setString('stun', v);
  String get caFile => _prefs.getString('caFile') ?? '';
  Future<void> setCaFile(String v) => _prefs.setString('caFile', v);
  bool get tlsVerify => _prefs.getBool('tlsVerify') ?? true;
  Future<void> setTlsVerify(bool v) => _prefs.setBool('tlsVerify', v);
  bool get dnd => _prefs.getBool('dnd') ?? false;
  Future<void> setDnd(bool v) => _prefs.setBool('dnd', v);
  bool get dialToneOn => _prefs.getBool('dialTone') ?? true;
  Future<void> setDialToneOn(bool v) => _prefs.setBool('dialTone', v);
  /// Custom start-screen logo (a validated PNG/JPEG, kept as base64). Empty = the built-in logo.
  String get homeLogo => _prefs.getString('homeLogo') ?? '';
  Future<void> setHomeLogo(String b64) => b64.isEmpty ? _prefs.remove('homeLogo') : _prefs.setString('homeLogo', b64);
  bool get autoAnswer => _prefs.getBool('autoAnswer') ?? false;
  Future<void> setAutoAnswer(bool v) => _prefs.setBool('autoAnswer', v);
  int get inDev => _prefs.getInt('inDev') ?? -1;
  int get outDev => _prefs.getInt('outDev') ?? -1;
  // The chosen devices are remembered by name as well: Windows numbers them differently whenever a headset is plugged
  // in or removed, so the number alone can end up pointing at another device (often the "Sound Mapper").
  String get inName => _prefs.getString('inName') ?? '';
  String get outName => _prefs.getString('outName') ?? '';
  Future<void> setDevices(int i, int o, {String inName = '', String outName = ''}) async {
    await _prefs.setInt('inDev', i);
    await _prefs.setInt('outDev', o);
    await _prefs.setString('inName', inName);
    await _prefs.setString('outName', outName);
  }

  int get codecDefaultsVersion => _prefs.getInt('codecDefaults') ?? 0;
  Future<void> setCodecDefaultsVersion(int v) => _prefs.setInt('codecDefaults', v);
}
