import 'dart:convert';
import 'dart:io';

/// Optional pre-fill for the first-run screen, so IT can ship the installer with the server already set.
/// Looked for next to voxphone.exe as provision.json. The installer writes it when it is started with
/// /SERVER=pbx.company.com [/EXT=1001] [/TRANSPORT=udp|tcp|tls]. It never contains a password.
class Provision {
  const Provision({this.server = '', this.extension = '', this.transport = 'udp'});
  final String server, extension, transport;

  static Future<Provision> load() async {
    try {
      final f = File('${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}provision.json');
      if (!await f.exists()) return const Provision();
      final raw = await f.readAsString();
      if (raw.length > 4096) return const Provision();
      final m = jsonDecode(raw) as Map<String, dynamic>;
      String pick(String k) => m[k] is String ? (m[k] as String).trim() : '';
      final t = pick('transport');
      return Provision(
        server: pick('server'),
        extension: pick('extension'),
        transport: ['udp', 'tcp', 'tls'].contains(t) ? t : 'udp',
      );
    } catch (_) {
      return const Provision(); // a broken file must never stop the app
    }
  }
}
