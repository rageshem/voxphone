import 'dart:async';
import 'package:flutter/widgets.dart';

import 'package:flutter/services.dart';

import 'models.dart';

/// Boundary between the Flutter UI and the SIP stack.
/// Events are maps with a 'type' key:
///   reg      {acc:int, state:'registering'|'ok'|'failed'|'off', code:int, reason:String}
///   incoming {call:int, acc:int, uri:String, name:String}
///   call     {call:int, state:'dialing'|'ringing'|'active'|'held'|'ended', code:int, reason:String}
///   dtmf     {call:int, digit:String}
///   error    {message:String}
abstract class SipEngine {
  Stream<Map<String, dynamic>> get events;
  Future<void> init(Map<String, dynamic> cfg);
  Future<void> dispose();
  Future<int> addAccount(Map<String, dynamic> acc);
  Future<void> removeAccount(int id);
  Future<void> setRegistration(int id, bool on);
  Future<int> makeCall(int accId, String uri, {bool video = false});
  Future<void> answer(int callId, {bool video = false});
  /// Video calls (Android): own camera on or off, front or back camera, adding or removing video during a call.
  Future<void> setCamera(int callId, bool on);
  Future<void> switchCamera(int callId);
  Future<void> addVideo(int callId, bool on);
  Future<void> hangup(int callId, {int code = 603});
  Future<void> hold(int callId, bool on);
  Future<void> mute(int callId, bool on);
  Future<void> sendDtmf(int callId, String digits, String mode);
  Future<void> transfer(int callId, String uri);
  Future<void> attendedTransfer(int callId, int otherCallId);
  Future<void> conference(int a, int b, bool on);
  Future<List<CodecInfo>> codecs();
  Future<void> setCodecPriority(String id, int priority);
  Future<List<AudioDev>> audioDevices();
  Future<void> setAudioDevices(int input, int output);
  Future<void> refreshAudioDevices();
  Future<void> keyTone(String digit);
  Future<void> dialTone(bool on);
  Future<Map<String, dynamic>> audioStatus();
  Future<void> setDnd(bool on);
  /// Video picture size sent: 0 = 320x240, 1 = 640x480, 2 = 1280x720 (used by the next video call).
  Future<void> setVideoQuality(int level);
  Future<void> ringStart(String path);
  Future<void> ringStop();
  /// Loudspeaker on/off (Android; ignored elsewhere).
  Future<void> setSpeaker(bool on);
}

/// Talks to the C++ plugin in packages/voxphone_sip (PJSIP / pjsua2).
/// Native callbacks run on PJSIP threads, so the plugin queues events and Dart polls them.
class NativeSipEngine with WidgetsBindingObserver implements SipEngine {
  static const _ch = MethodChannel('voxphone/sip');
  final _ctl = StreamController<Map<String, dynamic>>.broadcast();
  Timer? _poll;
  bool _polling = false;

  @override
  Stream<Map<String, dynamic>> get events => _ctl.stream;

  Future<T?> _call<T>(String m, [Map<String, dynamic>? args]) => _ch.invokeMethod<T>(m, args);

  @override
  Future<void> init(Map<String, dynamic> cfg) async {
    await _call('init', cfg);
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  // Events are fetched often while the screen is in use and rarely while the app sits in the background (saves battery).
  bool _foreground = true;
  bool _closed = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && !_closed) {
      _poll?.cancel();
      _schedule();
    }
  }

  void _schedule() {
    if (_closed) return;
    _poll = Timer(Duration(milliseconds: _foreground ? 100 : 500), () async {
      if (!_polling) {
        _polling = true;
        try {
          final list = await _call<List<dynamic>>('poll') ?? const [];
          for (final e in list) {
            _ctl.add(Map<String, dynamic>.from(e as Map));
          }
        } catch (_) {
          // A failed poll is retried on the next tick.
        } finally {
          _polling = false;
        }
      }
      _schedule();
    });
  }

  @override
  Future<void> dispose() async {
    _closed = true;
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    try {
      await _call('shutdown');
    } catch (_) {}
    await _ctl.close();
  }

  @override
  Future<int> addAccount(Map<String, dynamic> acc) async => (await _call<int>('addAccount', acc)) ?? -1;
  @override
  Future<void> removeAccount(int id) => _call('removeAccount', {'id': id});
  @override
  Future<void> setRegistration(int id, bool on) => _call('setRegistration', {'id': id, 'on': on});
  @override
  Future<int> makeCall(int accId, String uri, {bool video = false}) async =>
      (await _call<int>('makeCall', {'acc': accId, 'uri': uri, 'video': video})) ?? -1;
  @override
  Future<void> answer(int callId, {bool video = false}) => _call('answer', {'call': callId, 'video': video});
  @override
  Future<void> setCamera(int callId, bool on) => _call('setCamera', {'call': callId, 'on': on});
  @override
  Future<void> switchCamera(int callId) => _call('switchCamera', {'call': callId});
  @override
  Future<void> addVideo(int callId, bool on) => _call('addVideo', {'call': callId, 'on': on});
  @override
  Future<void> hangup(int callId, {int code = 603}) => _call('hangup', {'call': callId, 'code': code});
  @override
  Future<void> hold(int callId, bool on) => _call('hold', {'call': callId, 'on': on});
  @override
  Future<void> mute(int callId, bool on) => _call('mute', {'call': callId, 'on': on});
  @override
  Future<void> sendDtmf(int callId, String digits, String mode) =>
      _call('dtmf', {'call': callId, 'digits': digits, 'mode': mode});
  @override
  Future<void> transfer(int callId, String uri) => _call('transfer', {'call': callId, 'uri': uri});
  @override
  Future<void> attendedTransfer(int callId, int otherCallId) =>
      _call('attendedTransfer', {'call': callId, 'other': otherCallId});

  @override
  Future<void> conference(int a, int b, bool on) => _call('conference', {'a': a, 'b': b, 'on': on});

  @override
  Future<List<CodecInfo>> codecs() async {
    final l = await _call<List<dynamic>>('codecs') ?? const [];
    return l.map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      return CodecInfo(id: m['id'] as String, priority: m['priority'] as int, desc: (m['desc'] ?? '') as String);
    }).toList();
  }

  @override
  Future<void> setCodecPriority(String id, int priority) => _call('setCodecPriority', {'id': id, 'priority': priority});

  @override
  Future<List<AudioDev>> audioDevices() async {
    final l = await _call<List<dynamic>>('audioDevices') ?? const [];
    return l.map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      return AudioDev(
          index: m['index'] as int, name: m['name'] as String, input: m['input'] as bool, output: m['output'] as bool);
    }).toList();
  }

  @override
  Future<void> setAudioDevices(int input, int output) => _call('setAudioDevices', {'input': input, 'output': output});
  @override
  Future<void> refreshAudioDevices() => _call('refreshAudioDevices');
  @override
  Future<void> keyTone(String digit) => _call('keyTone', {'digit': digit});
  @override
  Future<void> dialTone(bool on) => _call('dialTone', {'on': on});
  @override
  Future<Map<String, dynamic>> audioStatus() async => Map<String, dynamic>.from(await _call<Map<dynamic, dynamic>>('audioStatus') ?? const {});
  @override
  Future<void> setDnd(bool on) => _call('setDnd', {'on': on});
  @override
  Future<void> setVideoQuality(int level) => _call('setVideoQuality', {'level': level});

  @override
  Future<void> ringStart(String path) => _call('ringStart', {'path': path});

  @override
  Future<void> ringStop() => _call('ringStop');

  @override
  Future<void> setSpeaker(bool on) => _call('setSpeaker', {'on': on});
}

/// Simulated engine for UI work without PJSIP: run with --dart-define=MOCK=true.
/// It places no network traffic.
class MockSipEngine implements SipEngine {
  final _ctl = StreamController<Map<String, dynamic>>.broadcast();
  int _next = 1;
  final _timers = <Timer>[];
  final _codecs = <CodecInfo>[
    CodecInfo(id: 'G722/16000/1', priority: 255, desc: 'G.722 wideband'),
    CodecInfo(id: 'PCMU/8000/1', priority: 254, desc: 'G.711 u-law'),
    CodecInfo(id: 'PCMA/8000/1', priority: 253, desc: 'G.711 A-law'),
    CodecInfo(id: 'opus/48000/2', priority: 0, desc: 'Opus'),
    CodecInfo(id: 'GSM/8000/1', priority: 0, desc: 'GSM full rate'),
    CodecInfo(id: 'iLBC/8000/1', priority: 0, desc: 'iLBC'),
    CodecInfo(id: 'speex/16000/1', priority: 0, desc: 'Speex wideband'),
    CodecInfo(id: 'L16/44100/1', priority: 0, desc: 'Linear PCM'),
  ];

  void _emit(Map<String, dynamic> e) {
    if (!_ctl.isClosed) _ctl.add(e);
  }

  void _later(int ms, void Function() f) => _timers.add(Timer(Duration(milliseconds: ms), f));

  @override
  Stream<Map<String, dynamic>> get events => _ctl.stream;
  @override
  Future<void> init(Map<String, dynamic> cfg) async {}
  @override
  Future<void> dispose() async {
    for (final t in _timers) {
      t.cancel();
    }
    await _ctl.close();
  }

  @override
  Future<int> addAccount(Map<String, dynamic> acc) async {
    final id = _next++;
    _emit({'type': 'reg', 'acc': id, 'state': 'registering', 'code': 0, 'reason': ''});
    _later(600, () => _emit({'type': 'reg', 'acc': id, 'state': 'ok', 'code': 200, 'reason': 'OK'}));
    return id;
  }

  @override
  Future<void> removeAccount(int id) async {}
  @override
  Future<void> setRegistration(int id, bool on) async {
    _emit({'type': 'reg', 'acc': id, 'state': on ? 'ok' : 'off', 'code': on ? 200 : 0, 'reason': ''});
  }

  @override
  Future<int> makeCall(int accId, String uri, {bool video = false}) async {
    final id = _next++;
    _emit({'type': 'call', 'call': id, 'state': 'dialing', 'code': 0, 'reason': ''});
    _later(500, () => _emit({'type': 'call', 'call': id, 'state': 'ringing', 'code': 180, 'reason': 'Ringing'}));
    _later(2500, () => _emit({'type': 'call', 'call': id, 'state': 'active', 'code': 200, 'reason': 'OK'}));
    return id;
  }

  @override
  Future<void> setCamera(int callId, bool on) async {}
  @override
  Future<void> switchCamera(int callId) async {}
  @override
  Future<void> addVideo(int callId, bool on) async {}
  @override
  Future<void> answer(int callId, {bool video = false}) async =>
      _emit({'type': 'call', 'call': callId, 'state': 'active', 'code': 200, 'reason': 'OK'});
  @override
  Future<void> hangup(int callId, {int code = 603}) async =>
      _emit({'type': 'call', 'call': callId, 'state': 'ended', 'code': code, 'reason': 'Ended'});
  @override
  Future<void> hold(int callId, bool on) async =>
      _emit({'type': 'call', 'call': callId, 'state': on ? 'held' : 'active', 'code': 200, 'reason': 'OK'});
  @override
  Future<void> mute(int callId, bool on) async {}
  @override
  Future<void> sendDtmf(int callId, String digits, String mode) async {}
  @override
  Future<void> transfer(int callId, String uri) async => hangup(callId, code: 200);
  @override
  Future<void> attendedTransfer(int callId, int otherCallId) async {
    await hangup(callId, code: 200);
    await hangup(otherCallId, code: 200);
  }

  @override
  Future<void> conference(int a, int b, bool on) async {}
  @override
  Future<List<CodecInfo>> codecs() async => _codecs;
  @override
  Future<void> setCodecPriority(String id, int priority) async {
    for (final c in _codecs) {
      if (c.id == id) c.priority = priority;
    }
  }

  @override
  Future<List<AudioDev>> audioDevices() async => [
        AudioDev(index: 0, name: 'Default microphone', input: true, output: false),
        AudioDev(index: 1, name: 'Default speakers', input: false, output: true),
      ];
  @override
  Future<void> setAudioDevices(int input, int output) async {}
  @override
  Future<void> refreshAudioDevices() async {}
  @override
  Future<void> keyTone(String digit) async {}
  @override
  Future<void> dialTone(bool on) async {}
  @override
  Future<Map<String, dynamic>> audioStatus() async => {'mic': true};
  @override
  Future<void> setDnd(bool on) async {}
  @override
  Future<void> setVideoQuality(int level) async {}

  @override
  Future<void> ringStart(String path) async {}

  @override
  Future<void> ringStop() async {}
  @override
  Future<void> setSpeaker(bool on) async {}

  /// Used by the debug button in Settings.
  void simulateIncoming() {
    final id = _next++;
    _emit({'type': 'incoming', 'call': id, 'acc': 1, 'uri': 'sip:2001@pbx.example.com', 'name': 'Reception'});
  }
}
