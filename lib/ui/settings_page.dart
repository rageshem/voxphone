import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../sip/models.dart';
import '../sip/sip_engine.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../state/ringtones.dart';
import '../state/window_size.dart';
import '../theme/glass.dart';
import 'background_calls.dart';
import 'power_section.dart';
import 'ringtone_section.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _stun = TextEditingController();
  final _ca = TextEditingController();
  final _port = TextEditingController();
  final _ringFile = TextEditingController();
  String? _logoMsg;
  bool _logoOk = true;
  bool _logoBusy = false;
  bool _verify = true;
  bool _loaded = false;

  @override
  void dispose() {
    _stun.dispose();
    _ca.dispose();
    _port.dispose();
    _ringFile.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!_loaded) {
      _stun.text = app.store.stun;
      _ca.text = app.store.caFile;
      _port.text = '${app.store.localPort}';
      _ringFile.text = app.ringFile;
      _verify = app.store.tlsVerify;
      _loaded = true;
    }
    return Glass(
      radius: 24,
      blur: false, // a live blur behind a scrolling list is what made scrolling feel laggy
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 6),
      // No scroll bar: the list still scrolls with the wheel, touch and keyboard.
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: ListView(children: [
        const Padding(
          padding: EdgeInsets.only(left: 6),
          child: Text('Settings', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        ),
        const SizedBox(height: 10),
        _section('Appearance', Icons.palette_outlined, _appearance(app)),
        _section('Accounts', Icons.badge_outlined, _accounts(app)),
        _section('Audio', Icons.headset_mic_outlined, _audio(app)),
        _section('Background calls', Icons.phone_callback_outlined, const BackgroundCalls()),
        _section('Ringtone', Icons.notifications_active_outlined, const RingtoneSection()),
        _section('Video', Icons.videocam_outlined, _video(app)),
        _section('Codecs', Icons.graphic_eq_rounded, _codecs(app)),
        if (Platform.isAndroid) _section('Battery', Icons.battery_saver_outlined, const PowerSection()),
        _section('Network & security', Icons.lock_outline_rounded, _network(app)),
        if (app.engine is MockSipEngine)
          _section(
              'Developer',
              Icons.bug_report_outlined,
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton(
                    onPressed: () => (app.engine as MockSipEngine).simulateIncoming(), child: const Text('Simulate incoming call')),
              )),
        _section(
            'About',
            Icons.info_outline_rounded,
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Image.asset('assets/logo.png', height: 52, filterQuality: FilterQuality.high),
              const SizedBox(height: 8),
              Text(
                'Pulse Voxphone ${const String.fromEnvironment('APP_VERSION', defaultValue: '1.2')} · SIP softphone with video.\nSIP engine: PJSIP (GPLv2 / commercial licence).',
                style: TextStyle(color: P.muted, height: 1.5),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Icon(Icons.favorite_rounded, size: 15, color: P.accent),
                const SizedBox(width: 6),
                Text('Credits: ', style: TextStyle(color: P.muted)),
                const Text('REM', style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1.2)),
              ]),
              const SizedBox(height: 6),
              TextButton.icon(
                onPressed: () => showLicensePage(
                    context: context, applicationName: 'PULSE VOXPHONE', applicationVersion: const String.fromEnvironment('APP_VERSION', defaultValue: '1.2')),
                icon: const Icon(Icons.description_outlined, size: 18),
                label: const Text('Open-source licences'),
              ),
              TextButton.icon(
                onPressed: _showCrashReport,
                icon: const Icon(Icons.bug_report_outlined, size: 18),
                label: const Text('Last crash report'),
              ),
              if (Platform.isAndroid)
                TextButton.icon(
                  onPressed: _showCallLog,
                  icon: const Icon(Icons.receipt_long_outlined, size: 18),
                  label: const Text('Call log (troubleshooting)'),
                ),
            ])),
      ])),
    );
  }

  /// Optional signalling log for troubleshooting calls. Off by default; it stays on the phone until the user copies it.
  Future<void> _showCallLog() async {
    const ch = MethodChannel('voxphone/sip');
    bool on = false;
    String text = '';
    Future<void> load() async {
      try {
        final m = await ch.invokeMapMethod<String, dynamic>('traceGet');
        on = m?['on'] == true;
        text = (m?['text'] as String?) ?? '';
      } catch (_) {}
    }

    await load();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Call log'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Record the call log'),
                  subtitle: const Text(
                      'Keeps the messages exchanged with the server on this phone only. Login secrets and the push address are removed, '
                      'but the log shows extension numbers and server addresses: share it only with your administrator. '
                      'Takes effect after the app is closed (Quit) and opened again. It switches itself off and is deleted after 24 hours, '
                      'or when you switch it off.',
                      style: TextStyle(fontSize: 12)),
                  value: on,
                  onChanged: (v) async {
                    try {
                      await ch.invokeMethod<void>('traceSet', {'on': v});
                    } catch (_) {}
                    await load();
                    setS(() {});
                  },
                ),
                const SizedBox(height: 8),
                SelectableText(text.isEmpty ? 'Nothing recorded yet.' : text, style: const TextStyle(fontSize: 10)),
              ]),
            ),
          ),
          actions: [
            if (text.isNotEmpty)
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: text));
                  if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Copied')));
                },
                child: const Text('Copy'),
              ),
            if (text.isNotEmpty)
              TextButton(
                onPressed: () async {
                  try {
                    await ch.invokeMethod<void>('traceClear');
                  } catch (_) {}
                  await load();
                  setS(() {});
                },
                child: const Text('Clear'),
              ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ],
        ),
      ),
    );
  }

  /// Shows what Android recorded about the last time the app stopped unexpectedly (nothing is sent anywhere).
  Future<void> _showCrashReport() async {
    String text = '';
    try {
      text = (await const MethodChannel('voxphone/sip').invokeMethod<String>('crashReport')) ?? '';
    } catch (_) {}
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Last crash report'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: SelectableText(text.isEmpty ? 'No crash has been recorded.' : text, style: const TextStyle(fontSize: 11)),
          ),
        ),
        actions: [
          if (text.isNotEmpty)
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: text));
                if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Copied')));
              },
              child: const Text('Copy'),
            ),
          if (text.isNotEmpty)
            TextButton(
              onPressed: () async {
                try {
                  await const MethodChannel('voxphone/sip').invokeMethod<void>('clearCrashReport');
                } catch (_) {}
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Clear'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  /// Collapsed by default: the Settings page opens as a short list of headings.
  Widget _section(String title, IconData icon, Widget body) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: P.wash(0.05),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: P.line),
          ),
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              // A ValueKey, not a PageStorageKey: text fields inside would read the section's saved bool as a scroll offset.
              key: ValueKey<String>('settings-$title'),
              initiallyExpanded: false,
              maintainState: false, // collapsed sections are not built or laid out at all
              tilePadding: const EdgeInsets.symmetric(horizontal: 12),
              childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              shape: const Border(),
              collapsedShape: const Border(),
              iconColor: P.muted,
              collapsedIconColor: P.muted,
              leading: Icon(icon, size: 18, color: P.accent),
              title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
              children: [body],
            ),
          ),
        ),
      );

  // --------------------------------------------------------------- appearance
  Widget _appearance(AppState app) {
    Widget dot(Color c, double d) => Container(width: d, height: d, decoration: BoxDecoration(color: c, shape: BoxShape.circle));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text('Window size', style: TextStyle(fontSize: 12.5, color: P.muted)),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: SegmentedButton<String>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact, padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 2))),
          segments: [for (final p in WindowPresets.all) ButtonSegment(value: p.id, label: FittedBox(fit: BoxFit.scaleDown, child: Text(p.label, maxLines: 1, softWrap: false, style: const TextStyle(fontSize: 12.5))))],
          selected: {app.sizeId},
          onSelectionChanged: (v) => app.setWindowSize(v.first),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text('Theme', style: TextStyle(fontSize: 12.5, color: P.muted)),
      ),
      for (final s in VoxStyle.all)
        InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => app.setStyle(s.id),
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: s.bg[1],
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: app.style.id == s.id ? P.accent : P.line, width: app.style.id == s.id ? 2 : 1),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                dot(s.accent, 14),
                const SizedBox(width: 6),
                dot(s.good, 14),
                const SizedBox(width: 6),
                dot(s.bad, 14),
                const Spacer(),
                if (app.style.id == s.id) Icon(Icons.check_circle_rounded, size: 18, color: s.accent),
              ]),
              const SizedBox(height: 10),
              Text(s.name, style: TextStyle(color: s.text, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(s.blurb, style: TextStyle(color: s.muted, fontSize: 11.5)),
            ]),
          ),
        ),
      const SizedBox(height: 4),
      Text('Start screen logo', style: TextStyle(fontSize: 12.5, color: P.muted)),
      const SizedBox(height: 8),
      _homeLogo(app),
    ]);
  }

  // ------------------------------------------------------------ start-screen logo
  Widget _homeLogo(AppState app) {
    final custom = app.homeLogo != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Center(
        child: SizedBox(
          width: 72,
          height: 72,
          child: custom
              ? Image.memory(app.homeLogo!, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Image.asset('assets/logo_mark.png'))
              : Image.asset('assets/logo_mark.png'),
        ),
      ),
      const SizedBox(height: 4),
      Center(child: Text(custom ? 'Custom logo' : 'Default logo', style: TextStyle(fontSize: 12, color: P.muted))),
      const SizedBox(height: 10),
      Text('PNG or JPEG, up to 512 KB and 2048 x 2048 px. A square picture with a transparent background looks best.',
          style: TextStyle(fontSize: 12, color: P.muted)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, children: [
        FilledButton.icon(
          icon: const Icon(Icons.upload_file_rounded, size: 18),
          onPressed: _logoBusy
              ? null
              : () async {
                  setState(() => _logoBusy = true);
                  String? err;
                  var picked = true;
                  try {
                    final r = await FilePicker.platform.pickFiles(
                      type: FileType.custom,
                      allowedExtensions: const ['png', 'jpg', 'jpeg'],
                      allowMultiple: false,
                      withData: true,
                      dialogTitle: 'Choose the start-screen logo',
                    );
                    final f = r?.files.single;
                    if (f == null) {
                      picked = false; // cancelled
                    } else if (f.size > AppState.maxLogoBytes) {
                      err = 'The picture is larger than 512 KB. Use a smaller file.';
                    } else if (f.bytes == null) {
                      err = 'That file could not be read.';
                    } else {
                      err = await app.setHomeLogoBytes(f.bytes!);
                    }
                  } catch (_) {
                    err = 'The file chooser could not be opened.';
                  }
                  if (!mounted) return;
                  setState(() {
                    _logoBusy = false;
                    if (picked) {
                      _logoOk = err == null;
                      _logoMsg = err ?? 'The logo was changed.';
                    }
                  });
                },
          label: const Text('Choose picture'),
        ),
        OutlinedButton(
          onPressed: custom
              ? () async {
                  await app.resetHomeLogo();
                  if (mounted) setState(() {
                    _logoOk = true;
                    _logoMsg = 'The default logo is back.';
                  });
                }
              : null,
          child: const Text('Reset to default'),
        ),
      ]),
      if (_logoMsg != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_logoMsg!, style: TextStyle(fontSize: 12, color: _logoOk ? P.muted : const Color(0xFFFF5D5D))),
        ),
    ]);
  }

  // ------------------------------------------------------------------ accounts
  Widget _accounts(AppState app) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (app.accounts.isEmpty)
        Padding(padding: EdgeInsets.only(bottom: 10), child: Text('No accounts yet.', style: TextStyle(color: P.muted))),
      for (final a in app.accounts)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 5, right: 8),
              child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(color: regColor(app.reg[a.id] ?? RegState.off), shape: BoxShape.circle)),
            ),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.name.isEmpty ? '${a.user}@${a.domain}' : a.name, style: const TextStyle(fontSize: 13.5)),
                Text(
                    '${a.user}@${a.domain} · ${a.transport.toUpperCase()} · ${regLabel(app.reg[a.id] ?? RegState.off)}'
                    '${(app.regNote[a.id] ?? '').isNotEmpty ? '\n${app.regNote[a.id]}' : ''}',
                    style: TextStyle(color: P.muted, fontSize: 12)),
              ]),
            ),
            Transform.scale(
                scale: 0.8, child: Switch(value: a.enabled, onChanged: (v) => app.saveAccount(a..enabled = v))),
            PopupMenuButton<String>(
              tooltip: 'More',
              padding: EdgeInsets.zero,
              iconSize: 20,
              onSelected: (v) => v == 'edit' ? _editAccount(a) : _confirmDelete(a),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Edit')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ]),
        ),
      const SizedBox(height: 6),
      FilledButton.icon(
          onPressed: app.accounts.length >= AppState.maxAccounts ? null : () => _editAccount(null),
          icon: const Icon(Icons.add_rounded, size: 18),
          label: const Text('Add account')),
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
            app.accounts.length >= AppState.maxAccounts
                ? 'Limit reached: up to ${AppState.maxAccounts} accounts.'
                : '${app.accounts.length} of ${AppState.maxAccounts} accounts used.',
            style: TextStyle(fontSize: 12, color: P.muted)),
      ),
    ]);
  }

  Future<void> _confirmDelete(SipAccount a) async {
    final app = AppScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
                  title: const Text('Delete account?'),
        content: Text('${a.user}@${a.domain} and its saved password will be removed from this PC.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) await app.deleteAccount(a);
  }

  Future<void> _editAccount(SipAccount? existing) async {
    final app = AppScope.of(context);
    final a = existing ?? SipAccount(id: DateTime.now().microsecondsSinceEpoch.toString());
    final name = TextEditingController(text: a.name);
    final disp = TextEditingController(text: a.displayName);
    final user = TextEditingController(text: a.user);
    final auth = TextEditingController(text: a.authUser);
    final pass = TextEditingController(text: a.password);
    final dom = TextEditingController(text: a.domain);
    final proxy = TextEditingController(text: a.proxy);
    final exp = TextEditingController(text: '${a.expiry}');
    var transport = a.transport, srtp = a.srtp, dtmf = a.dtmf;
    var hide = true;
    var closed = false;
    String? err;

    Widget field(TextEditingController c, String label, {bool obscure = false, Widget? suffix, TextInputType? kb}) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextField(
              controller: c,
              obscureText: obscure,
              keyboardType: kb,
              enableSuggestions: !obscure,
              autocorrect: false,
              decoration: InputDecoration(labelText: label, suffixIcon: suffix)),
        );

    Widget drop(String label, String value, Map<String, String> items, ValueChanged<String> on) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: DropdownButtonFormField<String>(
            value: value,
            decoration: InputDecoration(labelText: label),
            items: [for (final e in items.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => on(v ?? value),
          ),
        );

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
                    titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
          title: Text(existing == null ? 'Add account' : 'Edit account'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(height: 10), // room for the floating label, which the scroll area would clip
                field(name, 'Account name (optional)'),
                field(disp, 'Display name (optional)'),
                field(user, 'Username / extension'),
                field(auth, 'Authentication username (if different)'),
                field(pass, 'Password',
                    obscure: hide,
                    suffix: IconButton(
                        icon: Icon(hide ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                        onPressed: () => set(() => hide = !hide))),
                field(dom, 'Server / domain (host or host:port)'),
                field(proxy, 'Outbound proxy (optional)'),
                drop('Transport', transport, {'udp': 'UDP', 'tcp': 'TCP', 'tls': 'TLS (encrypted)'}, (v) => set(() => transport = v)),
                drop('Media encryption (SRTP)', srtp, {'off': 'Off', 'optional': 'Optional', 'mandatory': 'Required'}, (v) => set(() => srtp = v)),
                drop('DTMF method', dtmf, {'rfc2833': 'RFC 2833 (telephone-event)', 'info': 'SIP INFO', 'inband': 'In-band audio'},
                    (v) => set(() => dtmf = v)),
                field(exp, 'Registration expiry (seconds)', kb: TextInputType.number),
                if (err != null) Align(alignment: Alignment.centerLeft, child: Text(err!, style: TextStyle(color: P.bad))),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final n = SipAccount(
                  id: a.id,
                  name: name.text.trim(),
                  displayName: disp.text.trim(),
                  user: user.text.trim(),
                  authUser: auth.text.trim(),
                  password: pass.text,
                  domain: dom.text.trim(),
                  proxy: proxy.text.trim(),
                  transport: transport,
                  srtp: srtp,
                  dtmf: dtmf,
                  expiry: int.tryParse(exp.text.trim()) ?? 300,
                  enabled: a.enabled,
                );
                if (closed) return; // a second tap while the window fades out must not pop another screen
                final problem = n.validate();
                if (problem != null) {
                  set(() => err = problem);
                  return;
                }
                // Close the window FIRST, then save: saving rebuilds the whole app, and that must not happen while this
                // window is still part of the screen.
                closed = true;
                Navigator.pop(ctx);
                await app.saveAccount(n);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    // The dialog is still fading out when showDialog returns: its text fields use these controllers until the
    // close animation ends. Disposing them at once caused "TextEditingController was used after being disposed".
    Future.delayed(const Duration(milliseconds: 600), () {
      for (final c in [name, disp, user, auth, pass, dom, proxy, exp]) {
        c.dispose();
      }
    });
  }

  // --------------------------------------------------------------------- audio
  Widget _audio(AppState app) {
    final ins = app.devices.where((d) => d.input).toList();
    final outs = app.devices.where((d) => d.output).toList();
    int? pick(List<AudioDev> l, int idx) => l.any((d) => d.index == idx) ? idx : (l.isEmpty ? null : l.first.index);
    final i = pick(ins, app.inDev), o = pick(outs, app.outDev);
    return Column(children: [
      DropdownButtonFormField<int>(
        value: i,
        isExpanded: true,
        itemHeight: null, // long device names may use two lines instead of being cut off
        decoration: const InputDecoration(labelText: 'Microphone', contentPadding: EdgeInsets.fromLTRB(12, 24, 8, 12)),
        selectedItemBuilder: (_) => [for (final d in ins) Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, height: 1.2))],
        items: [for (final d in ins) DropdownMenuItem(value: d.index, child: Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, height: 1.2)))],
        onChanged: (v) => v == null || o == null ? null : app.setDevices(v, o),
      ),
      const SizedBox(height: 10),
      DropdownButtonFormField<int>(
        value: o,
        isExpanded: true,
        itemHeight: null,
        decoration: const InputDecoration(labelText: 'Speakers / headset', contentPadding: EdgeInsets.fromLTRB(12, 24, 8, 12)),
        selectedItemBuilder: (_) => [for (final d in outs) Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, height: 1.2))],
        items: [for (final d in outs) DropdownMenuItem(value: d.index, child: Text(d.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, height: 1.2)))],
        onChanged: (v) => v == null || i == null ? null : app.setDevices(i, v),
      ),
      const SizedBox(height: 8),
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, runSpacing: 0, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.circle, size: 10, color: app.micOk ? const Color(0xFF3DDC97) : const Color(0xFFFF5D5D)),
          const SizedBox(width: 6),
          Text(app.micOk ? 'Microphone active' : 'No microphone available: you can listen but not speak',
              softWrap: true,
              style: TextStyle(fontSize: 12.5, color: app.micOk ? P.muted : const Color(0xFFFF5D5D))),
        ]),
        TextButton.icon(
            onPressed: app.refreshDevices,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Refresh devices')),
      ]),
      if (app.audioNote.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(app.audioNote, style: const TextStyle(fontSize: 12, color: Color(0xFFFF5D5D)))),
      SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Auto-answer incoming calls'),
          subtitle: Text('Only when no other call is active', style: TextStyle(fontSize: 12, color: P.muted)),
          value: app.autoAnswer,
          onChanged: app.setAutoAnswer),
      SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Dial tone'),
          subtitle: Text('Play a dial tone when you press Dial and the line is connected', style: TextStyle(fontSize: 12, color: P.muted)),
          value: app.dialToneEnabled,
          onChanged: app.setDialToneEnabled),
      SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Do not disturb'),
          subtitle: Text('Reject incoming calls with 486 Busy Here', style: TextStyle(fontSize: 12, color: P.muted)),
          value: app.dnd,
          onChanged: app.setDnd),
    ]);
  }

  // ------------------------------------------------------------------ video
  Widget _video(AppState app) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        DropdownButtonFormField<int>(
          value: app.videoQuality.clamp(0, 2),
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Video quality (picture you send)'),
          items: const [
            DropdownMenuItem(value: 0, child: Text('Low · 320×240 (saves data)')),
            DropdownMenuItem(value: 1, child: Text('Standard · 640×480 (VGA)')),
            DropdownMenuItem(value: 2, child: Text('HD · 1280×720 (needs a good connection)')),
          ],
          onChanged: (v) => v == null ? null : app.setVideoQuality(v),
        ),
        const SizedBox(height: 6),
        Text('Codecs: H264, then VP8. A change applies from the next video call.', style: TextStyle(fontSize: 12, color: P.muted)),
        const SizedBox(height: 10),
      ]);

  // ------------------------------------------------------------------ ringtone
  Widget _ringtone(AppState app) {
    final items = <String, String>{
      'off': 'Off (silent)',
      for (final o in Ringtones.options) o.id: o.label,
      'custom': 'Custom .wav file',
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      DropdownButtonFormField<String>(
        value: items.containsKey(app.ringtone) ? app.ringtone : 'classic',
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Incoming call ringtone'),
        items: [for (final e in items.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
        onChanged: (v) => v == null ? null : app.setRingtone(v),
      ),
      if (app.ringtone == 'custom') ...[
        const SizedBox(height: 10),
        TextField(
          controller: _ringFile,
          autocorrect: false,
          onChanged: app.setRingFile,
          decoration: const InputDecoration(
              labelText: 'Path of a .wav file', helperText: r'For example C:\Sounds\ring.wav (local drive, uncompressed)'),
        ),
      ],
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: app.ringtone == 'off'
            ? null
            : () async {
                final err = await app.previewRingtone();
                if (err != null && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                }
              },
        icon: Icon(app.previewing ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 18),
        label: Text(app.previewing ? 'Stop' : 'Play preview'),
      ),
      const SizedBox(height: 4),
      Text('Plays through the Windows default sound output while a call is ringing.',
          style: TextStyle(fontSize: 12, color: P.muted)),
    ]);
  }

  // -------------------------------------------------------------------- codecs
  Widget _codecs(AppState app) {
    if (app.codecs.isEmpty) {
      return Text('No codec list available (the SIP engine is not running).', style: TextStyle(color: P.muted));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Enabled codecs are offered to the PBX in this order. Use the arrows to change the preference.',
          style: TextStyle(fontSize: 12.5, color: P.muted)),
      const SizedBox(height: 8),
      for (var i = 0; i < app.codecs.length; i++)
        Builder(builder: (_) {
          final c = app.codecs[i];
          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            decoration: BoxDecoration(color: P.wash(c.enabled ? 0.07 : 0.03), borderRadius: BorderRadius.circular(12)),
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
            child: Row(children: [
              Transform.scale(scale: 0.8, child: Switch(value: c.enabled, onChanged: (v) => app.toggleCodec(c, v))),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${c.label}${c.rate.isEmpty ? '' : '  ·  ${c.rate}'}',
                      style: TextStyle(fontSize: 13, color: c.enabled ? P.text : P.muted)),
                  if (c.desc.isNotEmpty) Text(c.desc, style: TextStyle(fontSize: 11.5, color: P.faint)),
                ]),
              ),
              if (c.enabled) ...[
                IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 28, height: 32),
                    icon: const Icon(Icons.arrow_upward_rounded, size: 17),
                    onPressed: i == 0 ? null : () => app.moveCodec(i, -1)),
                IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 28, height: 32),
                    icon: const Icon(Icons.arrow_downward_rounded, size: 17),
                    onPressed: i == app.codecs.length - 1 ? null : () => app.moveCodec(i, 1)),
              ],
            ]),
          );
        }),
    ]);
  }

  // ------------------------------------------------------------------- network
  Widget _network(AppState app) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextField(controller: _stun, decoration: const InputDecoration(labelText: 'STUN server (optional, host:port)')),
      const SizedBox(height: 10),
      TextField(controller: _ca, decoration: const InputDecoration(labelText: 'CA certificate file for TLS (.pem, optional)')),
      const SizedBox(height: 10),
      TextField(
        controller: _port,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
            labelText: 'Local SIP port (0 = automatic)',
            helperMaxLines: 3,
            helperText: 'Use 5060 to receive direct IP calls. Needs a restart.'),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Allow direct IP calls'),
        subtitle: Text('Call user@192.168.1.50 without a PBX or account.', style: TextStyle(fontSize: 12, color: P.muted)),
        value: app.allowDirect,
        onChanged: app.setAllowDirect,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Verify the server certificate (TLS)'),
        subtitle: Text('Turn off only for a lab PBX with a self-signed certificate.',
            style: TextStyle(fontSize: 12, color: P.muted)),
        value: _verify,
        onChanged: (v) => setState(() => _verify = v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Save a SIP log (troubleshooting)'),
        subtitle: Text(
            'Records the SIP messages in a file. It contains numbers, server addresses and login hashes: '
            'share it only with support, and turn it off afterwards. Needs a restart.',
            style: TextStyle(fontSize: 12, color: P.muted)),
        value: app.sipLog,
        onChanged: (v) {
          app.setSipLog(v);
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(v ? 'The log starts after you restart VOXPHONE.' : 'The log is deleted when you restart VOXPHONE.')));
        },
      ),
      if (app.sipLog && AppState.logFile != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => Process.start('explorer.exe', ['/select,${AppState.logFile}']),
            icon: const Icon(Icons.folder_open_rounded, size: 18),
            label: const Text('Show log file'),
          ),
        ),
      Row(children: [
        FilledButton(
          onPressed: () async {
            await app.saveNetwork(stun: _stun.text, caFile: _ca.text, tlsVerify: _verify, port: int.tryParse(_port.text.trim()) ?? 0);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved. Restart VOXPHONE to apply network changes.')));
            }
          },
          child: const Text('Save'),
        ),
      ]),
    ]);
  }
}
