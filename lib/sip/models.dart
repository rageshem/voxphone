// Plain data models. No Flutter imports, so they stay unit-testable.

enum RegState { off, registering, ok, failed }

enum CallPhase { dialing, ringing, incoming, active, held, ended }

final RegExp _hostRe = RegExp(r'^[A-Za-z0-9]([A-Za-z0-9.\-]{0,253}[A-Za-z0-9])?(:\d{1,5})?$');
final RegExp _userRe = RegExp(r'^[A-Za-z0-9*#+._\-]{1,64}$');
const String _hostRx = r'(?:[A-Za-z0-9.\-]{1,253}|\[[0-9A-Fa-f:.]{2,45}\])(?::\d{1,5})?';
final RegExp _dialRe = RegExp('^[0-9A-Za-z*#+._\\-]{1,64}(?:@$_hostRx)?\$');
final RegExp _bareHostRe = RegExp(r'^(?:\d{1,3}(?:\.\d{1,3}){3}|\[[0-9A-Fa-f:.]{2,45}\])(?::\d{1,5})?$');

class SipAccount {
  SipAccount({
    required this.id,
    this.name = '',
    this.displayName = '',
    this.user = '',
    this.authUser = '',
    this.password = '',
    this.domain = '',
    this.proxy = '',
    this.transport = 'udp', // udp | tcp | tls
    this.srtp = 'off', // off | optional | mandatory
    this.dtmf = 'rfc2833', // rfc2833 | info | inband
    this.expiry = 300,
    this.enabled = true,
  });

  final String id;
  String name, displayName, user, authUser, password, domain, proxy, transport, srtp, dtmf;
  int expiry;
  bool enabled;

  /// Returns an error message, or null when the account is usable.
  String? validate() {
    if (!_userRe.hasMatch(user)) return 'Username is required (letters, digits and * # + . _ -).';
    if (authUser.isNotEmpty && !_userRe.hasMatch(authUser)) return 'Authentication username has invalid characters.';
    if (!_hostRe.hasMatch(domain)) return 'Server / domain is invalid.';
    if (proxy.isNotEmpty && !_hostRe.hasMatch(proxy)) return 'Outbound proxy is invalid.';
    if (!['udp', 'tcp', 'tls'].contains(transport)) return 'Unknown transport.';
    if (expiry < 60 || expiry > 3600) return 'Registration expiry must be 60-3600 seconds.';
    return null;
  }

  /// Stored in preferences. The password is NOT included: it goes to secure storage.
  Map<String, dynamic> toJson() => {
        'id': id, 'name': name, 'displayName': displayName, 'user': user, 'authUser': authUser,
        'domain': domain, 'proxy': proxy, 'transport': transport, 'srtp': srtp, 'dtmf': dtmf,
        'expiry': expiry, 'enabled': enabled,
      };

  factory SipAccount.fromJson(Map<String, dynamic> j) => SipAccount(
        id: j['id'] as String,
        name: (j['name'] ?? '') as String,
        displayName: (j['displayName'] ?? '') as String,
        user: (j['user'] ?? '') as String,
        authUser: (j['authUser'] ?? '') as String,
        domain: (j['domain'] ?? '') as String,
        proxy: (j['proxy'] ?? '') as String,
        transport: (j['transport'] ?? 'udp') as String,
        srtp: (j['srtp'] ?? 'off') as String,
        dtmf: (j['dtmf'] ?? 'rfc2833') as String,
        expiry: (j['expiry'] ?? 300) as int,
        enabled: (j['enabled'] ?? true) as bool,
      );

  /// Sent to the native engine (includes the password, never logged or persisted).
  Map<String, dynamic> toEngine() => {...toJson(), 'password': password};
}

class CallInfo {
  CallInfo({
    required this.engineId,
    required this.accountId,
    required this.remote,
    required this.name,
    required this.incoming,
    required this.phase,
  });

  final int engineId;
  final String accountId;
  final String remote; // number or user part
  String name;
  final bool incoming;
  CallPhase phase;
  DateTime started = DateTime.now();
  DateTime? connected;
  bool muted = false;
  bool remoteHeld = false; // the other party put the call on hold
  bool wantVideo = false; // incoming: the caller offers video / outgoing: started as a video call
  bool video = false; // a video stream is running
  bool camOn = true; // the own camera is sending
  int vidW = 0, vidH = 0; // size of the picture received
  bool videoAsk = false; // the other side started video: the own camera is off until the user agrees
  bool askDismissed = false;
  int vidRx = 0; // video packets received: 0 = the other side sends no picture
  String dtmfSent = '';
  String? endReason;

  bool get live => phase != CallPhase.ended;
  int get seconds => connected == null ? 0 : DateTime.now().difference(connected!).inSeconds;
  String get title => name.isNotEmpty ? name : remote;
}

class HistoryEntry {
  HistoryEntry({required this.number, required this.name, required this.kind, required this.ts, required this.seconds, this.account = ''});

  final String number, name;
  final String kind; // in | out | missed
  final int ts; // epoch ms
  final int seconds;
  final String account; // label of the account the call used

  Map<String, dynamic> toJson() => {'number': number, 'name': name, 'kind': kind, 'ts': ts, 'seconds': seconds, 'account': account};
  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        number: (j['number'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        kind: (j['kind'] ?? 'out') as String,
        ts: (j['ts'] ?? 0) as int,
        seconds: (j['seconds'] ?? 0) as int,
        account: (j['account'] ?? '') as String,
      );
}

class Contact {
  Contact({required this.id, required this.name, required this.number});
  final String id;
  String name, number;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'number': number};
  factory Contact.fromJson(Map<String, dynamic> j) =>
      Contact(id: j['id'] as String, name: (j['name'] ?? '') as String, number: (j['number'] ?? '') as String);
}

class CodecInfo {
  CodecInfo({required this.id, required this.priority, this.desc = ''});
  final String id; // e.g. "opus/48000/2", "PCMU/8000/1"
  int priority; // 0 = disabled, 1..255 higher = preferred
  final String desc;
  bool get enabled => priority > 0;
  String get label => id.split('/').first.toUpperCase();
  String get rate => id.split('/').length > 1 ? '${(int.tryParse(id.split('/')[1]) ?? 0) ~/ 1000} kHz' : '';
}

class AudioDev {
  AudioDev({required this.index, required this.name, required this.input, required this.output});
  final int index;
  final String name;
  final bool input, output;
}

/// A destination the user typed, checked and turned into a SIP URI.
class DialTarget {
  const DialTarget(this.uri, this.host, this.explicitHost);
  final String uri; // sip:user@host or sip:host
  final String host; // host (and port) the call goes to
  final bool explicitHost; // true when the user typed the host or IP themselves
}

/// Host name without the :port part (IPv6 in brackets is kept whole).
String hostOnly(String h) {
  if (h.startsWith('[')) {
    final e = h.indexOf(']');
    return e < 0 ? h.toLowerCase() : h.substring(0, e + 1).toLowerCase();
  }
  final c = h.indexOf(':');
  return (c < 0 ? h : h.substring(0, c)).toLowerCase();
}

/// Accepts: 1001, +1 555 010 2030, *97#, 1001@pbx.example.com:5060, sip:bob@host,
/// 192.168.1.50, 192.168.1.50:5060, [2001:db8::1], 1001@[2001:db8::1]:5060.
/// Blocks anything that could inject URI parameters or headers (';', '?', '<', '>', ',', quotes...).
/// [domain] is used for a plain number; without it only addresses that contain a host are valid.
DialTarget? parseDial(String input, String? domain) {
  var s = input.trim().replaceAll(RegExp(r'\s'), '');
  if (s.isEmpty) return null;
  final lower = s.toLowerCase();
  if (lower.startsWith('sips:')) {
    s = s.substring(5);
  } else if (lower.startsWith('sip:')) {
    s = s.substring(4);
  }
  if (_bareHostRe.hasMatch(s)) return DialTarget('sip:$s', s, true);
  final at = s.indexOf('@');
  var user = at < 0 ? s : s.substring(0, at);
  final host = at < 0 ? null : s.substring(at + 1);
  user = user.replaceAll(RegExp(r'[()\-]'), '');
  if (!_dialRe.hasMatch(host == null ? user : '$user@$host')) return null;
  user = user.replaceAll('#', '%23');
  if (host == null) {
    if (domain == null || domain.isEmpty) return null;
    return DialTarget('sip:$user@$domain', domain, false);
  }
  return DialTarget('sip:$user@$host', host, true);
}

/// Same check, returning only the URI (used for contacts and transfer targets).
String? buildDialUri(String input, String? domain) => parseDial(input, domain)?.uri;
