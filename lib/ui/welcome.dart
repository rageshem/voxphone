import 'package:flutter/material.dart';

import '../sip/models.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../state/provision.dart';
import '../theme/glass.dart';

/// First-run screen: three fields, one button. Shown once, when there is no account yet.
Future<void> showWelcome(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const _Welcome(),
  );
}

class _Welcome extends StatefulWidget {
  const _Welcome();
  @override
  State<_Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<_Welcome> {
  final _server = TextEditingController();
  final _ext = TextEditingController();
  final _pass = TextEditingController();
  String _transport = 'udp';
  bool _hide = true;
  bool _loaded = false;
  String? _err;
  SipAccount? _acc; // set once Connect was pressed

  @override
  void initState() {
    super.initState();
    Provision.load().then((p) {
      if (!mounted) return;
      setState(() {
        _server.text = p.server;
        _ext.text = p.extension;
        _transport = p.transport;
        _loaded = true;
      });
    });
  }

  @override
  void dispose() {
    _server.dispose();
    _ext.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _connect(AppState app) async {
    final a = SipAccount(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: _server.text.trim(),
      user: _ext.text.trim(),
      password: _pass.text,
      domain: _server.text.trim(),
      transport: _transport,
    );
    final problem = a.validate();
    if (problem != null) {
      setState(() => _err = problem);
      return;
    }
    if (_pass.text.isEmpty) {
      setState(() => _err = 'Enter the password for this extension.');
      return;
    }
    setState(() {
      _err = null;
      _acc = a;
    });
    await app.saveAccount(a);
  }

  Future<void> _finish(AppState app) async {
    await app.store.setWelcomeDone(true);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final st = _acc == null ? null : app.reg[_acc!.id];
    final connected = st == RegState.ok;
    final failed = st == RegState.failed;
    final busy = _acc != null && !connected && !failed;

    return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
                contentPadding: const EdgeInsets.fromLTRB(18, 18, 18, 6),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(child: Image.asset('assets/logo.png', height: 52, filterQuality: FilterQuality.high)),
            const SizedBox(height: 18),
            Text(connected ? 'You are connected' : 'Connect to your phone system',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              connected
                  ? 'Registered as ${_acc!.user}. You can make and receive calls now.'
                  : 'Ask your administrator for these three details. You can change everything later in Settings.',
              style: TextStyle(color: P.muted, fontSize: 13),
            ),
            const SizedBox(height: 16),
            if (!connected) ...[
              TextField(
                controller: _server,
                enabled: !busy,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Server address', hintText: 'pbx.company.com or 192.168.1.10'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _ext,
                enabled: !busy,
                decoration: const InputDecoration(labelText: 'Extension / username', hintText: '1001'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _pass,
                enabled: !busy,
                obscureText: _hide,
                enableSuggestions: false,
                autocorrect: false,
                onSubmitted: busy ? null : (_) => _connect(app),
                decoration: InputDecoration(
                  labelText: 'Password',
                  suffixIcon: IconButton(
                    icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                    onPressed: () => setState(() => _hide = !_hide),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (_err != null) Text(_err!, style: TextStyle(color: P.bad, fontSize: 13)),
            if (busy)
              Row(children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                Text('Connecting…', style: TextStyle(color: P.muted)),
              ]),
            if (failed)
              Text(
                '${app.regNote[_acc!.id] ?? 'Could not connect.'}\nCheck the address, extension and password, or try TCP.',
                style: TextStyle(color: P.bad, fontSize: 13),
              ),
          ]),
        ),
      ),
      actions: [
        if (!connected)
          TextButton(onPressed: busy ? null : () => _finish(app), child: const Text('Skip for now')),
        if (failed) ...[
          OutlinedButton(
            onPressed: () async {
              await app.deleteAccount(_acc!);
              setState(() {
                _acc = null;
                _transport = _transport == 'udp' ? 'tcp' : 'udp';
              });
              await _connect(app);
            },
            child: Text('Try ${_transport == 'udp' ? 'TCP' : 'UDP'}'),
          ),
          FilledButton(
            onPressed: () async {
              await app.deleteAccount(_acc!);
              setState(() => _acc = null);
            },
            child: const Text('Edit details'),
          ),
        ] else if (connected)
          FilledButton(onPressed: () => _finish(app), child: const Text('Start using VOXPHONE'))
        else
          FilledButton(onPressed: busy || !_loaded ? null : () => _connect(app), child: const Text('Connect')),
      ],
    );
  }
}
