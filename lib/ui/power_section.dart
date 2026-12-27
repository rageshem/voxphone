import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/glass.dart';

/// Android only: two battery choices for the "always running" mode (see Power.kt on the native side).
class PowerSection extends StatefulWidget {
  const PowerSection({super.key});
  @override
  State<PowerSection> createState() => _PowerSectionState();
}

class _PowerSectionState extends State<PowerSection> {
  static const _ch = MethodChannel('voxphone/sip');
  bool _fast = false;
  bool _saver = true;
  bool _ready = false;
  bool _pushAvail = false;
  bool _push = false;
  bool _pushToken = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final m = await _ch.invokeMapMethod<String, dynamic>('powerGet');
      if (m != null && mounted) {
        setState(() {
          _fast = m['fast'] == true;
          _saver = m['saver'] != false;
        });
      }
    } catch (_) {}
    try {
      final m = await _ch.invokeMapMethod<String, dynamic>('pushState');
      if (m != null && mounted) {
        setState(() {
          _pushAvail = m['available'] == true;
          _push = m['enabled'] == true;
          _pushToken = m['token'] == true;
        });
      }
    } catch (_) {}
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _save() async {
    try {
      await _ch.invokeMethod<void>('powerSet', {'fast': _fast, 'saver': _saver});
    } catch (_) {}
  }

  Future<void> _setPush(bool on) async {
    setState(() => _push = on);
    try {
      await _ch.invokeMethod<void>('pushSet', {'on': on});
    } catch (_) {}
    // The token arrives a moment after switching on: look again.
    await Future.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    try {
      final m = await _ch.invokeMapMethod<String, dynamic>('pushState');
      if (m != null && mounted) setState(() => _pushToken = m['token'] == true);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Wake-up by push (VOXCORE)'),
        subtitle: Text(
            !_pushAvail
                ? 'Not included in this build.'
                : _push
                    ? (_pushToken
                        ? 'On. VOXCORE can wake this phone for a call. Calls on a PBX without push keep working as before.'
                        : 'On. Waiting for the push address from Google (needs internet)...')
                    : 'Lets VOXCORE wake a sleeping phone for a call. Needs a VOXCORE with push enabled and internet on the phone. '
                        'Phones on the same Wi-Fi work without it.',
            style: TextStyle(fontSize: 12, color: P.muted)),
        value: _pushAvail && _push,
        onChanged: (_ready && _pushAvail) ? _setPush : null,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Fast Wi-Fi for incoming calls'),
        subtitle: Text('Applies on Wi-Fi only (no effect on mobile data). Keeps the Wi-Fi connection fully awake so calls ring at once. '
            'Turn off to save battery; a call may ring a second or two later.', style: TextStyle(fontSize: 12, color: P.muted)),
        value: _fast && !_saver,
        onChanged: (_ready && !_saver)
            ? (v) {
                setState(() => _fast = v);
                _save();
              }
            : null,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Battery saver'),
        subtitle: Text('Wi-Fi and mobile data. Lets the phone sleep while it is idle. Uses much less battery, but calls can ring late or be missed '
            'when the screen has been off for a long time. During a call nothing changes.',
            style: TextStyle(fontSize: 12, color: P.muted)),
        value: _saver,
        onChanged: _ready
            ? (v) {
                setState(() => _saver = v);
                _save();
              }
            : null,
      ),
    ]);
  }
}
