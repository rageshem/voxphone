import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/glass.dart';

/// Shows what the phone still has to allow so calls ring while VOXPHONE is closed or the screen is off,
/// with a button for each missing item. Android only; elsewhere the section just says it is not available.
class BackgroundCalls extends StatefulWidget {
  const BackgroundCalls({super.key});
  @override
  State<BackgroundCalls> createState() => _BackgroundCallsState();
}

class _BackgroundCallsState extends State<BackgroundCalls> with WidgetsBindingObserver {
  static const _ch = MethodChannel('voxphone/sip');
  Map<String, bool>? _st;
  bool _unavailable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load(); // the user may just have changed a setting
  }

  Future<void> _load() async {
    try {
      final m = await _ch.invokeMapMethod<String, dynamic>('backgroundStatus');
      if (!mounted) return;
      setState(() {
        _st = {for (final e in (m ?? <String, dynamic>{}).entries) e.key: e.value == true};
        _unavailable = false;
      });
    } catch (_) {
      if (mounted) setState(() => _unavailable = true);
    }
  }

  Future<void> _act(String method) async {
    try {
      await _ch.invokeMethod<dynamic>(method);
    } catch (_) {}
    await _load();
  }

  Widget _row(String label, String hint, bool? ok, String button, String method) {
    final good = ok == true;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Icon(good ? Icons.check_circle_rounded : Icons.error_outline_rounded, size: 20, color: good ? P.good : P.bad),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(good ? 'Allowed' : hint, style: TextStyle(fontSize: 12, color: P.muted)),
          ]),
        ),
        if (!good) OutlinedButton(onPressed: () => _act(method), child: Text(button)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_unavailable) {
      return Text('Not available on this device.', style: TextStyle(color: P.muted));
    }
    final st = _st;
    if (st == null) return const SizedBox(height: 24, child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('For calls to ring when VOXPHONE is closed or the screen is off, all of these must be allowed.',
          style: TextStyle(fontSize: 12.5, color: P.muted, height: 1.4)),
      const SizedBox(height: 6),
      _row('Notifications', 'Needed to show the incoming call.', st['notifications'], 'Open settings', 'notificationSettings'),
      _row('Unrestricted battery use', 'Without it Android stops the app in the background.', st['battery'], 'Allow', 'batteryExempt'),
      _row('Microphone', 'Needed to speak. Allowed when you first start a call.', st['microphone'], 'Refresh', 'backgroundStatus'),
      const SizedBox(height: 6),
      Text(
          'On some phones (Xiaomi, Oppo, Vivo, OnePlus, Huawei, Samsung) also switch on "Autostart" for VOXPHONE and lock it in the recent-apps list. Calls cannot be received after you swipe the app away or after the phone has been restarted until VOXPHONE is opened once.',
          style: TextStyle(fontSize: 12, color: P.muted, height: 1.4)),
    ]);
  }
}
