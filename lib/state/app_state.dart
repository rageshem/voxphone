import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;

import '../sip/models.dart';
import '../theme/glass.dart';
import '../sip/sip_engine.dart';
import 'ringtones.dart';
import 'store.dart';
import 'window_size.dart';

class AppState extends ChangeNotifier {
  AppState(this.engine, this.store) {
    style = VoxStyle.byId(store.styleId);
    P.s = style;
  }

  final SipEngine engine;
  final Store store;

  List<SipAccount> accounts = [];
  final Map<String, RegState> reg = {};
  final Map<String, String> regNote = {};
  final Map<String, int> _engId = {}; // account id -> engine id
  final Map<int, String> _accOf = {}; // engine id -> account id

  final List<CallInfo> calls = [];
  int? focused; // engine id of the call shown in the call view
  final Map<int, int> consultOf = {}; // original call -> consultation call (attended transfer)
  final Map<int, List<Map<String, dynamic>>> _orphans = {};

  List<HistoryEntry> history = [];
  List<Contact> contacts = [];
  List<CodecInfo> codecs = [];
  List<AudioDev> devices = [];
  int inDev = -1, outDev = -1;
  late VoxStyle style;
  String lastDialed = '';
  bool allowDirect = true;
  int? _localEngId; // account without registration, used for direct IP calls
  final Set<int> conf = {}; // engine ids of the calls that are in a conference
  /// PJSIP is built with 8 account slots; one is used internally for direct IP calls.
  static const maxAccounts = 7;

  bool dnd = false;
  bool speakerOn = false; // loudspeaker instead of the ear speaker
  bool autoAnswer = false;
  bool dialToneEnabled = true;
  bool _dialToneOn = false;
  String sizeId = 'small';
  String ringtone = 'classic'; // 'off', a built-in id, or 'custom'
  String ringFile = '';
  int videoQuality = 1; // 0 low, 1 standard, 2 HD
  String ringName = ''; // the file name the user picked (the stored copy has a generated name)
  Uint8List? homeLogo; // null = the built-in logo
  bool sipLog = false; // troubleshooting log of the SIP messages, off by default
  bool previewing = false;
  bool _ringing = false;
  Timer? _previewTimer;
  bool ready = false;
  String? error;
  String? defaultAccountId;
  String lastIncomingAlert = '';

  StreamSubscription<Map<String, dynamic>>? _sub;

  // ------------------------------------------------------------------ startup
  Future<void> start() async {
    accounts = await store.loadAccounts();
    history = store.loadHistory();
    contacts = store.loadContacts();
    dnd = store.dnd;
    autoAnswer = store.autoAnswer;
    dialToneEnabled = store.dialToneOn;
    sizeId = store.sizeId;
    sipLog = store.sipLog;
    ringtone = store.ringtone;
    ringFile = store.ringFile;
    ringName = store.ringName;
    videoQuality = store.videoQuality;
    try {
      final b = store.homeLogo;
      homeLogo = b.isEmpty ? null : base64Decode(b);
    } catch (_) {
      homeLogo = null;
    }
    lastDialed = store.lastDialed;
    allowDirect = store.allowDirect;
    inDev = store.inDev;
    outDev = store.outDev;
    if (accounts.isNotEmpty) defaultAccountId = accounts.first.id;
    _sub = engine.events.listen(_onEvent);
    try {
      await engine.init({
        'userAgent': 'VOXPHONE/${const String.fromEnvironment('APP_VERSION', defaultValue: '1.2')}',
        'logPath': _prepareLog(),
        'stun': store.stun,
        'tlsVerify': store.tlsVerify,
        'caFile': store.caFile,
        'port': store.localPort,
      });
      ready = true;
      try {
        _localEngId = await engine.addAccount({'local': true, 'transport': 'udp', 'srtp': 'off'});
        if (_localEngId != null && _localEngId! >= 0) _accOf[_localEngId!] = '';
      } catch (_) {
        _localEngId = null; // direct IP calls are simply unavailable
      }
      final saved = store.loadCodecPriorities();
      for (final e in saved.entries) {
        await engine.setCodecPriority(e.key, e.value);
      }
      await _loadCodecs();
      if (store.codecDefaultsVersion < 1) {
        await _applyDefaultCodecs();
        await store.setCodecDefaultsVersion(1);
      }
      devices = await engine.audioDevices();
      await _applyAudio();
      await engine.setDnd(dnd);
      try {
        await engine.setVideoQuality(videoQuality);
      } catch (_) {}
      await _pushRingPath();
      for (final a in accounts) {
        if (a.enabled) await _register(a);
      }
    } catch (e) {
      ready = false;
      error = 'The SIP engine could not start: $e';
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _sub?.cancel();
    engine.dispose();
    super.dispose();
  }

  // ----------------------------------------------------------------- accounts
  Future<void> _register(SipAccount a) async {
    final problem = a.validate();
    if (problem != null) {
      reg[a.id] = RegState.failed;
      regNote[a.id] = problem;
      return;
    }
    reg[a.id] = RegState.registering;
    try {
      final id = await engine.addAccount(a.toEngine());
      if (id < 0) throw 'engine refused the account';
      _engId[a.id] = id;
      _accOf[id] = a.id;
    } catch (e) {
      reg[a.id] = RegState.failed;
      regNote[a.id] = 'Could not add account: $e';
    }
  }

  Future<void> _unregister(SipAccount a) async {
    final id = _engId.remove(a.id);
    if (id != null) {
      _accOf.remove(id);
      try {
        await engine.removeAccount(id);
      } catch (_) {}
    }
    reg[a.id] = RegState.off;
  }

  Future<void> saveAccount(SipAccount a) async {
    final i = accounts.indexWhere((x) => x.id == a.id);
    if (i >= 0) {
      await _unregister(accounts[i]);
      accounts[i] = a;
    } else {
      if (accounts.length >= maxAccounts) return;
      accounts.add(a);
    }
    defaultAccountId ??= a.id;
    await store.saveAccounts(accounts);
    if (a.enabled && ready) await _register(a);
    notifyListeners();
  }

  Future<void> deleteAccount(SipAccount a) async {
    await _unregister(a);
    accounts.removeWhere((x) => x.id == a.id);
    reg.remove(a.id);
    regNote.remove(a.id);
    if (defaultAccountId == a.id) defaultAccountId = accounts.isEmpty ? null : accounts.first.id;
    await store.saveAccounts(accounts);
    await store.deleteAccountSecret(a.id);
    notifyListeners();
  }

  SipAccount? get activeAccount {
    SipAccount? chosen;
    for (final a in accounts) {
      if (a.id == defaultAccountId) chosen = a;
    }
    if (chosen != null && chosen.enabled) return chosen;
    for (final a in accounts) {
      if (a.enabled) return a; // the selected account is switched off: use the first enabled one
    }
    return chosen ?? (accounts.isEmpty ? null : accounts.first);
  }

  /// The account selected in the title bar is registered (the one a call would go out from).
  bool get activeRegistered {
    final a = activeAccount;
    return a != null && reg[a.id] == RegState.ok;
  }

  bool get anyRegistered => reg.values.any((s) => s == RegState.ok);

  void selectAccount(String? id) {
    if (id == null) return;
    defaultAccountId = id;
    notifyListeners();
  }

  // ------------------------------------------------------------------- events
  /// What the person reads when the server refuses or does not answer a registration: plain words, with the code only when unknown.
  String _regProblem(int code, String reason) {   // reason: kept for the call log, not shown
    switch (code) {
      case 401:
      case 403:
      case 407:
        return 'Wrong extension or password.';
      case 404:
        return 'This extension does not exist on the server.';
      case 0:
      case 408:
      case 480:
      case 503:
      case 504:
        return 'The server is not reachable.';
      default:
        return code >= 500 ? 'The server has a problem. Try again later.' : 'The server refused the registration ($code).';
    }
  }

  void _onEvent(Map<String, dynamic> e) {
    switch (e['type']) {
      case 'mwi':
        final macc = _accOf[e['acc'] as int];
        if (macc == null) break;
        final nn = e['new'];
        mwi[macc] = nn is int ? nn : 0;
        notifyListeners();
        break;
      case 'reg':
        final acc = _accOf[e['acc'] as int];
        if (acc == null) break;
        reg[acc] = switch (e['state']) {
          'ok' => RegState.ok,
          'registering' => RegState.registering,
          'failed' => RegState.failed,
          _ => RegState.off,
        };
        final code = e['code'] ?? 0;
        regNote[acc] = reg[acc] == RegState.failed ? _regProblem(code is int ? code : int.tryParse('$code') ?? 0, '${e['reason'] ?? ''}') : '';
        break;
      case 'incoming':
        _onIncoming(e);
        break;
      case 'call':
        _onCall(e);
        break;
      case 'video':
        _onVideo(e);
        break;
      case 'error':
        error = '${e['message']}';
        break;
    }
    notifyListeners();
  }

  void _onIncoming(Map<String, dynamic> e) {
    final id = e['call'] as int;
    final accId = _accOf[e['acc'] as int] ?? (activeAccount?.id ?? '');
    final number = _userPart('${e['uri']}');
    final known = contacts.where((c) => c.number == number);
    final name = known.isNotEmpty ? known.first.name : '${e['name'] ?? ''}';
    final c = CallInfo(engineId: id, accountId: accId, remote: number, name: name, incoming: true, phase: CallPhase.incoming);
    c.wantVideo = e['video'] == true;
    calls.add(c);
    focused ??= id;
    lastIncomingAlert = c.title;
    if (autoAnswer && !calls.any((x) => x.live && x.engineId != id)) {
      answer(c);
    }
  }

  void _onVideo(Map<String, dynamic> e) {
    final c = _find(e['call'] as int);
    if (c == null) return;
    final was = c.video;
    c.video = e['active'] == true;
    c.camOn = e['cam'] != false;
    final w = e['w'], h = e['h'];
    if (w is int && h is int && w > 0 && h > 0) {
      c.vidW = w;
      c.vidH = h;
    }
    final rx = e['rx'];
    if (rx is int) c.vidRx = rx;
    c.videoAsk = e['ask'] == true;
    if (!c.videoAsk) c.askDismissed = false;
    if (!c.video) c.vidRx = 0;
    // A video call is held in front of the face: use the loudspeaker.
    if (c.video && !was && !speakerOn) toggleSpeaker();
    _syncAwake();
    // No picture arrives (the PBX accepted video for a phone that has none): go back to voice instead of a black screen.
    if (c.video && !was) {
      // Video added during a call: the other person may need longer to decide than for a call that began with video.
      Timer(Duration(seconds: c.wantVideo ? 12 : 30), () async {
        if (c.live && c.video && c.vidRx == 0) {
          await setVideo(c, false);
          videoNotice = 'No video came from the other side, so the call is back to voice only.';
          notifyListeners();
        }
      });
    }
  }

  /// The other side started video: the own camera stays off until the user agrees.
  Future<void> shareCamera(CallInfo c) async {
    try {
      await engine.setCamera(c.engineId, true);
      c.camOn = true;
      c.videoAsk = false;
    } catch (e) {
      videoNotice = (e is PlatformException ? e.message : null) ?? 'The camera could not be started.';
    }
    notifyListeners();
  }

  void dismissVideoAsk(CallInfo c) {
    c.askDismissed = true;
    notifyListeners();
  }

  /// A short message for the call screen (shown once).
  String? videoNotice;
  String? takeVideoNotice() {
    final n = videoNotice;
    videoNotice = null;
    return n;
  }

  void _onCall(Map<String, dynamic> e) {
    final id = e['call'] as int;
    final c = _find(id);
    if (c == null) {
      // The event can arrive before makeCall() returns; keep it and replay it afterwards.
      _orphans.putIfAbsent(id, () => []).add(e);
      return;
    }
    final prev = c.phase;
    switch (e['state']) {
      case 'dialing':
        c.phase = CallPhase.dialing;
        break;
      case 'ringing':
        if (c.phase == CallPhase.dialing) c.phase = CallPhase.ringing;
        break;
      case 'active':
        c.phase = CallPhase.active;
        c.connected ??= DateTime.now();
        break;
      case 'held':
        c.phase = CallPhase.held;
        break;
      case 'remote_hold':
        c.remoteHeld = true;
        break;
      case 'remote_resume':
        c.remoteHeld = false;
        break;
      case 'ended':
        c.phase = CallPhase.ended;
        c.video = false;
        c.endReason = '${e['code'] ?? ''} ${e['reason'] ?? ''}'.trim();
        break;
    }
    if (prev != CallPhase.ended && c.phase == CallPhase.ended) _finish(c);
    _syncAwake();
  }

  bool _awake = false;

  /// Android: the screen must not lock while a video call is on (the picture is watched, not touched).
  void _syncAwake() {
    if (!Platform.isAndroid) return;
    final on = calls.any((x) => x.live && x.video);
    if (on == _awake) return;
    _awake = on;
    _awakeTimer?.cancel();
    void send() => const MethodChannel('voxphone/sip').invokeMethod<void>('keepAwake', {'on': _awake}).catchError((_) {});
    send();
    // Said again every few seconds while the video lasts: the flag is lost when the screen is rebuilt, and this puts it back.
    if (on) _awakeTimer = Timer.periodic(const Duration(seconds: 5), (_) => send());
  }

  Timer? _awakeTimer;

  void _finish(CallInfo c) {
    final connected = c.connected != null;
    final kind = c.incoming ? (connected ? 'in' : 'missed') : 'out';
    history.insert(
        0,
        HistoryEntry(
            number: c.remote,
            name: c.name,
            kind: kind,
            ts: c.started.millisecondsSinceEpoch,
            seconds: connected ? DateTime.now().difference(c.connected!).inSeconds : 0,
            account: accounts.where((x) => x.id == c.accountId).map((x) => x.name.isEmpty || x.name == x.user ? x.user : '${x.name} · ${x.user}').firstOrNull ?? ''));
    store.saveHistory(history);
    consultOf.removeWhere((k, v) => k == c.engineId || v == c.engineId);
    if (conf.remove(c.engineId) && conf.length < 2) conf.clear();
    Timer(const Duration(seconds: 3), () {
      calls.removeWhere((x) => x.engineId == c.engineId);
      if (focused == c.engineId) {
        final live = calls.where((x) => x.live);
        focused = live.isEmpty ? null : live.first.engineId;
      }
      notifyListeners();
    });
  }

  CallInfo? _find(int id) {
    for (final c in calls) {
      if (c.engineId == id) return c;
    }
    return null;
  }

  CallInfo? get focusedCall => focused == null ? null : _find(focused!);
  List<CallInfo> get liveCalls => calls.where((c) => c.live).toList();

  static String _userPart(String uri) {
    final m = RegExp(r'sips?:([^@;>\s]+)').firstMatch(uri);
    final u = m?.group(1) ?? uri;
    return Uri.decodeComponent(u.replaceAll('+', '%2B'));
  }

  // ------------------------------------------------------------------ actions
  static bool _sameHost(String a, String b) => b.isNotEmpty && hostOnly(a) == hostOnly(b);

  /// Returns an error message, or null when the call was started.
  /// A plain number goes through the active account. An address with a host goes through the
  /// registered account for that server, or directly (no registration) when no account matches.
  Future<String?> dial(String input, {bool consult = false, bool video = false}) async {
    stopDialTone();
    final acc = activeAccount;
    final t = parseDial(input, acc?.domain);
    if (t == null) {
      return acc == null
          ? 'Type a full address such as 1001@192.168.1.50, or add an account in Settings.'
          : 'That number or address is not valid.';
    }

    // The account picked in the dialer always wins when it fits the dialled address: a plain extension, or a
    // full address on that account's own server. Only an address on another server falls back to an account
    // registered there.
    SipAccount? via;
    if (acc != null && (!t.explicitHost || _sameHost(t.host, acc.domain) || _sameHost(t.host, acc.proxy))) {
      via = acc;
    } else {
      for (final a in accounts) {
        if (reg[a.id] == RegState.ok && (_sameHost(t.host, a.domain) || _sameHost(t.host, a.proxy))) {
          via = a;
          break;
        }
      }
    }
    int? engineAcc;
    var accountId = '';
    if (via != null) {
      if (reg[via.id] != RegState.ok) return 'The account is not registered yet.';
      engineAcc = _engId[via.id];
      accountId = via.id;
      if (engineAcc == null) return 'The account is not active.';
    } else {
      if (!allowDirect) return 'Direct IP calls are turned off in Settings.';
      engineAcc = _localEngId;
      if (engineAcc == null) return 'Direct calling is not available.';
    }

    // Put an active call on hold when another one starts (call waiting behaviour).
    for (final c in liveCalls) {
      if (c.phase == CallPhase.active && !conf.contains(c.engineId)) await hold(c, true);
    }
    final previous = focused;
    try {
      final id = await engine.makeCall(engineAcc, t.uri, video: video);
      if (id < 0) return 'The call could not be started.';
      final number = _userPart(t.uri);
      final known = contacts.where((x) => x.number == number);
      final c = CallInfo(
          engineId: id,
          accountId: accountId,
          remote: number,
          name: known.isNotEmpty ? known.first.name : '',
          incoming: false,
          phase: CallPhase.dialing);
      c.wantVideo = video;
      calls.add(c);
      focused = id;
      if (consult && previous != null) consultOf[previous] = id;
      lastDialed = input.trim();
      store.setLastDialed(lastDialed);
      final pending = _orphans.remove(id);
      if (pending != null) {
        for (final e in pending) {
          _onCall(e);
        }
      }
      notifyListeners();
      return null;
    } catch (e) {
      final why = e is PlatformException ? (e.message ?? e.code) : '$e';
      return 'The call failed: $why';
    }
  }

  /// New voicemail messages per account, as the server reports them.
  final Map<String, int> mwi = {};
  int get voicemailNew => mwi.values.fold(0, (a, b) => a + b);

  Future<String?> redial() {
    if (lastDialed.isEmpty) return Future.value('There is no number to redial yet.');
    return dial(lastDialed);
  }

  // --------------------------------------------------------------- conference
  bool inConf(CallInfo c) => conf.contains(c.engineId);

  /// The live calls that make up the conference (one per other participant).
  List<CallInfo> get confCalls => calls.where((x) => x.live && conf.contains(x.engineId)).toList();

  /// Hold or resume every call of the conference together.
  Future<void> holdConference(bool on) async {
    for (final x in confCalls) {
      if ((x.phase == CallPhase.held) != on) await hold(x, on);
    }
  }

  /// Mute or unmute the microphone for the whole conference.
  Future<void> muteConference(bool on) async {
    for (final x in confCalls) {
      if (x.muted != on) await toggleMute(x);
    }
  }

  /// Leave the conference: every call of it is ended.
  Future<void> endConference() async {
    for (final x in confCalls) {
      try {
        await hangup(x);
      } catch (_) {}
    }
  }

  CallInfo? otherLiveCall(CallInfo c) {
    for (final x in calls) {
      if (x.engineId != c.engineId && (x.phase == CallPhase.active || x.phase == CallPhase.held)) return x;
    }
    return null;
  }

  /// Standard conference size: you plus 7 other people = 8 participants. Change this one number to change the limit
  /// (keep VOXCORE's call-waiting limit, MAX_CONF_PARTICIPANTS in astcfg.py, at least as large).
  static const maxConfParticipants = 8;

  /// Calls bridged together in a conference (every participant except you has one call).
  static const maxConfCalls = maxConfParticipants - 1;

  /// Joins this call to the conference. The first merge joins two calls (three-way); every further merge adds one more
  /// call to the running conference, up to [maxConfCalls] calls ([maxConfParticipants] people including you).
  Future<String?> merge(CallInfo c) async {
    if (inConf(c)) return 'This call is already in the conference.';
    final List<CallInfo> members;
    if (conf.isEmpty) {
      final o = otherLiveCall(c);
      if (o == null) return 'Start or resume a second call first, then merge.';
      members = [o];
    } else {
      members = calls.where((x) => conf.contains(x.engineId)).toList();
    }
    final after = conf.isEmpty ? 2 : conf.length + 1;
    if (after > maxConfCalls) return 'A conference can have up to $maxConfParticipants people: you and ${maxConfParticipants - 1} others.';
    try {
      for (final m in members) {
        await engine.conference(c.engineId, m.engineId, true);
      }
    } catch (e) {
      return 'The conference could not be started: $e';
    }
    conf.add(c.engineId);
    for (final m in members) {
      conf.add(m.engineId);
    }
    for (final x in [c, ...members]) {
      x.phase = CallPhase.active;
      x.connected ??= DateTime.now();
    }
    notifyListeners();
    return null;
  }

  /// Ends the conference: the focused call stays active, the others go on hold.
  Future<void> split(CallInfo c) async {
    final ids = conf.toList();
    conf.clear();
    for (var i = 0; i < ids.length; i++) {
      for (var j = i + 1; j < ids.length; j++) {
        try {
          await engine.conference(ids[i], ids[j], false);
        } catch (_) {}
      }
    }
    for (final x in calls) {
      if (x.live && x.engineId != c.engineId && ids.contains(x.engineId)) await hold(x, true);
    }
    notifyListeners();
  }

  Future<void> answer(CallInfo c, {bool video = false}) async {
    for (final o in liveCalls) {
      // calls inside a running conference stay live, so a new caller can be added with Merge (same rule as dial())
      if (o.engineId != c.engineId && o.phase == CallPhase.active && !conf.contains(o.engineId)) await hold(o, true);
    }
    focused = c.engineId;
    await engine.answer(c.engineId, video: video);
  }

  Future<void> hangup(CallInfo c) async {
    final declining = c.phase == CallPhase.incoming;
    await engine.hangup(c.engineId, code: declining ? 603 : 200);
  }

  Future<void> hold(CallInfo c, bool on) async {
    await engine.hold(c.engineId, on);
    c.phase = on ? CallPhase.held : CallPhase.active;
    notifyListeners();
  }

  /// Own camera on or off during a video call.
  Future<void> toggleCamera(CallInfo c) async {
    final on = !c.camOn;
    c.camOn = on;
    notifyListeners();
    try {
      await engine.setCamera(c.engineId, on);
    } catch (_) {
      c.camOn = !on;
      notifyListeners();
    }
  }

  /// Front camera / back camera.
  Future<void> flipCamera(CallInfo c) async {
    try {
      await engine.switchCamera(c.engineId);
    } catch (_) {}
  }

  /// Adds video to an audio call (or removes it). Returns an error text, or null.
  Future<String?> setVideo(CallInfo c, bool on) async {
    try {
      await engine.addVideo(c.engineId, on);
      return null;
    } catch (e) {
      return e is PlatformException ? (e.message ?? e.code) : '$e';
    }
  }

  Future<void> setVideoQuality(int level) async {
    videoQuality = level.clamp(0, 2);
    await store.setVideoQuality(videoQuality);
    try {
      await engine.setVideoQuality(videoQuality);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    speakerOn = !speakerOn;
    notifyListeners();
    try {
      await engine.setSpeaker(speakerOn);
    } catch (_) {
      speakerOn = !speakerOn;
      notifyListeners();
    }
  }

  Future<void> toggleMute(CallInfo c) async {
    c.muted = !c.muted;
    await engine.mute(c.engineId, c.muted);
    notifyListeners();
  }

  /// Local key-press tone (not sent to the far end); failures never matter to the caller.
  void keyTone(String digit) {
    stopDialTone();
    engine.keyTone(digit).catchError((_) {});
  }

  Future<void> sendDtmf(CallInfo c, String digits) async {
    if (!RegExp(r'^[0-9A-D*#]+$').hasMatch(digits)) return;
    final mode = accounts.where((a) => a.id == c.accountId).map((a) => a.dtmf).firstOrNull ?? 'rfc2833';
    c.dtmfSent += digits;
    keyTone(digits.substring(0, 1));
    await engine.sendDtmf(c.engineId, digits, mode);
    notifyListeners();
  }

  Future<String?> blindTransfer(CallInfo c, String target) async {
    final a = accounts.where((x) => x.id == c.accountId).firstOrNull ?? activeAccount;
    if (a == null) return 'No account.';
    final uri = buildDialUri(target, a.domain);
    if (uri == null) return 'That transfer target is not valid.';
    await engine.transfer(c.engineId, uri);
    return null;
  }

  Future<void> completeAttended(CallInfo original) async {
    final other = consultOf[original.engineId];
    if (other == null) return;
    await engine.attendedTransfer(original.engineId, other);
  }

  void focus(CallInfo c) {
    focused = c.engineId;
    notifyListeners();
  }

  // ----------------------------------------------------------------- ringtone
  @override
  void notifyListeners() {
    _syncRing();
    super.notifyListeners();
  }

  Future<String> _ringPath() async => ringtone == 'custom' ? ringFile : await Ringtones.pathFor(ringtone);

  /// Tells the native side which ringtone to use when a call arrives and no screen is open (app in the background).
  Future<void> _pushRingPath() async {
    try {
      final p = ringtone == 'off' ? 'off' : await _ringPath();
      await const MethodChannel('voxphone/sip').invokeMethod<void>('setRingPath', {'path': p});
    } catch (_) {} // the Windows app and the UI preview have no native side for this
  }

  /// Rings while a call is waiting to be answered (not in do-not-disturb, not when the ringtone is off).
  void _syncRing() {
    final want = ringtone != 'off' && !dnd && calls.any((c) => c.phase == CallPhase.incoming);
    if (want == _ringing) return;
    _ringing = want;
    if (want) {
      _previewTimer?.cancel();      // a real call ringing replaces a ringtone preview: never two sounds at once
      previewing = false;
      _ringPath().then(engine.ringStart).catchError((_) {});
    } else if (!previewing) {
      engine.ringStop().catchError((_) {});
    }
  }

  /// Plays the selected ringtone for a few seconds. Returns an error text, or null.
  Future<String?> previewRingtone() async {
    if (previewing) {
      stopPreview();
      return null;
    }
    if (ringtone == 'off') return null;
    if (ringtone == 'custom' && ringFile.isEmpty) return 'Choose a ringtone file first.';
    try {
      await engine.ringStart(await _ringPath());
    } catch (_) {
      return 'Could not play that ringtone. Choose another audio file.';
    }
    previewing = true;
    _previewTimer?.cancel();
    _previewTimer = Timer(const Duration(seconds: 5), stopPreview);
    notifyListeners();
    return null;
  }

  void stopPreview() {
    _previewTimer?.cancel();
    if (!previewing) return;
    previewing = false;
    if (!_ringing) engine.ringStop().catchError((_) {});
    notifyListeners();
  }

  Future<void> setRingtone(String id) async {
    stopPreview();
    ringtone = id;
    await store.setRingtone(id);
    await _pushRingPath();
    notifyListeners();
  }

  /// Android: copies the file picked in the phone's file manager into the app's private folder and makes it the
  /// ringtone. Returns an error text, or null when it worked.
  Future<String?> setCustomRingtone(String sourcePath, String name) async {
    stopPreview();
    try {
      final old = ringFile;
      final dest = await Ringtones.importCustom(sourcePath);
      ringFile = dest;
      ringName = name;
      ringtone = 'custom';
      await store.setRingFile(dest);
      await store.setRingName(name);
      await store.setRingtone('custom');
      if (old.isNotEmpty && old != dest) await Ringtones.deleteIfOwned(old);
      await _pushRingPath();
      notifyListeners();
      return null;
    } on FormatException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not use that file.';
    }
  }

  Future<void> setRingFile(String path) async {
    ringFile = path.trim();
    await store.setRingFile(ringFile);
  }

  // ------------------------------------------------------------ SIP log
  /// %LOCALAPPDATA%\\VOXPHONE\\sip.log, or null when the log cannot be placed there.
  static String? get logFile {
    final base = Platform.environment['LOCALAPPDATA'];
    return base == null ? null : '$base${Platform.pathSeparator}VOXPHONE${Platform.pathSeparator}sip.log';
  }

  /// Returns the log path to hand to the engine, or '' when logging is off. A log left over from an earlier
  /// session is deleted when logging is off, because it holds numbers and server addresses.
  String _prepareLog() {
    final path = logFile;
    if (path == null) return '';
    try {
      if (!sipLog) {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
        return '';
      }
      Directory(File(path).parent.path).createSync(recursive: true);
      return path;
    } catch (_) {
      return '';
    }
  }

  Future<void> setSipLog(bool v) async {
    sipLog = v;
    await store.setSipLog(v);
    notifyListeners();
  }

  // ------------------------------------------------------------- window size
  Future<void> setWindowSize(String id) async {
    sizeId = WindowPresets.byId(id).id;
    await store.setSizeId(sizeId);
    notifyListeners();
    try {
      await WindowPresets.apply(WindowPresets.byId(sizeId));
    } catch (_) {}
  }

  // ----------------------------------------------------------------- settings
  Future<void> setStyle(String id) async {
    style = VoxStyle.byId(id);
    P.s = style;
    await store.setStyleId(style.id);
    notifyListeners();
  }

  Future<void> setDnd(bool v) async {
    dnd = v;
    await store.setDnd(v);
    await engine.setDnd(v);
    notifyListeners();
  }

  /// Dial tone: only while the line is connected (an account is registered) and the user has not turned it off.
  void startDialTone() {
    if (!dialToneEnabled || !activeRegistered || _dialToneOn || calls.isNotEmpty) return;
    _dialToneOn = true;
    engine.dialTone(true).catchError((_) {});
  }

  void stopDialTone() {
    if (!_dialToneOn) return;
    _dialToneOn = false;
    engine.dialTone(false).catchError((_) {});
  }

  static const maxLogoBytes = 512 * 1024;

  /// Uses the picture [b] as the start-screen logo. Returns an error text, or null when it was accepted.
  /// Only PNG and JPEG pictures are taken (checked by content, not by file name), up to 512 KB and 2048 px, and
  /// the picture must decode: nothing else from the file is ever used.
  Future<String?> setHomeLogoBytes(Uint8List b) async {
    try {
      if (b.length > maxLogoBytes) return 'The picture is larger than 512 KB. Use a smaller file.';
      final png = b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;
      final jpg = b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;
      if (!png && !jpg) return 'Only PNG or JPEG pictures can be used.';
      final codec = await ui.instantiateImageCodec(b);
      final fr = await codec.getNextFrame();
      final w = fr.image.width, h = fr.image.height;
      fr.image.dispose();
      codec.dispose();
      if (w < 32 || h < 32) return 'The picture is too small (at least 32 x 32 pixels).';
      if (w > 2048 || h > 2048) return 'The picture is too large (at most 2048 x 2048 pixels).';
      homeLogo = b;
      await store.setHomeLogo(base64Encode(b));
      notifyListeners();
      return null;
    } catch (_) {
      return 'That file could not be read as a picture.';
    }
  }

  /// Back to the built-in logo.
  Future<void> resetHomeLogo() async {
    homeLogo = null;
    await store.setHomeLogo('');
    notifyListeners();
  }

  Future<void> setDialToneEnabled(bool v) async {
    dialToneEnabled = v;
    await store.setDialToneOn(v);
    if (!v) stopDialTone();
    notifyListeners();
  }

  Future<void> setAutoAnswer(bool v) async {
    autoAnswer = v;
    await store.setAutoAnswer(v);
    notifyListeners();
  }

  bool micOk = true; // false when no microphone could be opened (you can listen but not speak)
  String audioNote = ''; // problem text shown under the audio settings

  String _nameOf(int idx, bool input) {
    for (final d in devices) {
      if (d.index == idx && (input ? d.input : d.output)) return d.name;
    }
    return '';
  }

  int _findDevice(String name, bool input, int saved) {
    if (name.isNotEmpty) {
      for (final d in devices) {
        if (d.name == name && (input ? d.input : d.output)) return d.index;
      }
      return -1; // that device is not connected now: automatic, instead of silently using another one
    }
    return devices.any((d) => d.index == saved && (input ? d.input : d.output)) ? saved : -1;
  }

  /// Finds the saved microphone and speaker again by name and switches the engine to them.
  Future<void> _applyAudio() async {
    final inName = store.inName, outName = store.outName;
    inDev = _findDevice(inName, true, store.inDev);
    outDev = _findDevice(outName, false, store.outDev);
    if (inName.isEmpty && outName.isEmpty && inDev >= 0 && outDev >= 0) {
      await store.setDevices(inDev, outDev, inName: _nameOf(inDev, true), outName: _nameOf(outDev, false)); // upgrade old settings
    }
    try {
      await engine.setAudioDevices(inDev, outDev); // -1 = automatic (first suitable device)
      audioNote = '';
    } catch (e) {
      audioNote = e is PlatformException ? (e.message ?? 'The sound device could not be opened.') : '$e';
    }
    try {
      micOk = (await engine.audioStatus())['mic'] == true;
    } catch (_) {
      micOk = true;
    }
  }

  Future<void> setDevices(int i, int o) async {
    await store.setDevices(i, o, inName: _nameOf(i, true), outName: _nameOf(o, false));
    await _applyAudio();
    notifyListeners();
  }

  /// Re-reads the sound devices (headset plugged in or removed). Not while a call is running.
  Future<void> refreshDevices() async {
    if (calls.isNotEmpty) {
      audioNote = 'Finish the call first, then refresh the devices.';
      notifyListeners();
      return;
    }
    try {
      await engine.refreshAudioDevices();
    } catch (_) {}
    devices = await engine.audioDevices();
    await _applyAudio();
    notifyListeners();
  }

  Future<void> setAllowDirect(bool v) async {
    allowDirect = v;
    await store.setAllowDirect(v);
    notifyListeners();
  }

  Future<void> saveNetwork({required String stun, required String caFile, required bool tlsVerify, required int port}) async {
    await store.setLocalPort(port.clamp(0, 65535));
    await store.setStun(stun.trim());
    await store.setCaFile(caFile.trim());
    await store.setTlsVerify(tlsVerify);
    notifyListeners();
  }

  // ------------------------------------------------------------------- codecs
  Future<void> _loadCodecs() async {
    codecs = await engine.codecs();
    codecs.sort((a, b) => b.priority.compareTo(a.priority));
  }

  Future<void> _applyCodecOrder() async {
    // Enabled codecs keep their on-screen order (255 downwards); disabled ones get 0.
    var p = 255;
    final saved = <String, int>{};
    for (final c in codecs) {
      c.priority = c.enabled ? p-- : 0;
      saved[c.id] = c.priority;
      await engine.setCodecPriority(c.id, c.priority);
    }
    await store.saveCodecPriorities(saved);
    notifyListeners();
  }

  /// Default offer: G.722 first, then G.711 u-law and A-law; everything else off (can be switched on in Settings).
  Future<void> _applyDefaultCodecs() async {
    const prefer = ['G722', 'PCMU', 'PCMA'];
    int rank(CodecInfo c) {
      final i = prefer.indexOf(c.id.split('/').first.toUpperCase());
      return i < 0 ? 99 : i;
    }
    for (final c in codecs) {
      c.priority = rank(c) < 99 ? 1 : 0;
    }
    codecs.sort((a, b) => rank(a).compareTo(rank(b)));
    await _applyCodecOrder();
  }

  Future<void> toggleCodec(CodecInfo c, bool on) async {
    c.priority = on ? 1 : 0;
    // Keep enabled codecs above disabled ones.
    codecs.sort((a, b) => (b.enabled ? 1 : 0).compareTo(a.enabled ? 1 : 0));
    await _applyCodecOrder();
  }

  Future<void> moveCodec(int index, int delta) async {
    final j = index + delta;
    if (j < 0 || j >= codecs.length) return;
    if (codecs[index].enabled != codecs[j].enabled) return;
    final c = codecs.removeAt(index);
    codecs.insert(j, c);
    await _applyCodecOrder();
  }

  // ----------------------------------------------------------------- contacts
  Future<void> saveContact(Contact c) async {
    final i = contacts.indexWhere((x) => x.id == c.id);
    if (i >= 0) {
      contacts[i] = c;
    } else {
      contacts.add(c);
    }
    contacts.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    await store.saveContacts(contacts);
    notifyListeners();
  }

  Future<void> deleteContact(Contact c) async {
    contacts.removeWhere((x) => x.id == c.id);
    await store.saveContacts(contacts);
    notifyListeners();
  }

  Future<void> clearHistory() async {
    history.clear();
    await store.saveHistory(history);
    notifyListeners();
  }
}
