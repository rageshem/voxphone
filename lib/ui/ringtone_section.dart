import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../state/ringtones.dart';
import '../theme/glass.dart';

/// Ringtone settings: the built-in ringtones, a preview that stops the moment you change the selection or leave
/// this section, and a file of your own chosen with the phone's file manager.
class RingtoneSection extends StatefulWidget {
  const RingtoneSection({super.key});
  @override
  State<RingtoneSection> createState() => _RingtoneSectionState();
}

class _RingtoneSectionState extends State<RingtoneSection> with WidgetsBindingObserver {
  AppState? _app;
  String? _msg;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppScope.of(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _app?.stopPreview(); // another app or the file picker came to the front
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final app = _app;
    if (app != null) Future.microtask(app.stopPreview); // closing the section stops the preview at once
    super.dispose();
  }

  Future<void> _pick(AppState app) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    String? err;
    try {
      final r = await FilePicker.platform.pickFiles(type: FileType.audio, allowMultiple: false);
      final f = (r == null || r.files.isEmpty) ? null : r.files.first;
      if (f != null) {
        err = f.path == null ? 'Could not read that file.' : await app.setCustomRingtone(f.path!, f.name);
      }
    } catch (_) {
      err = 'Could not open the file picker.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final items = <String, String>{
      'off': 'Off (silent)',
      for (final o in Ringtones.options) o.id: o.label,
      'custom': 'My ringtone (from this phone)',
    };
    final custom = app.ringtone == 'custom';
    final noFile = app.ringFile.isEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      DropdownButtonFormField<String>(
        value: items.containsKey(app.ringtone) ? app.ringtone : 'classic',
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Incoming call ringtone'),
        items: [for (final e in items.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
        onChanged: (v) async {
          if (v == null) return;
          setState(() => _msg = null);
          await app.setRingtone(v); // also stops a running preview at once
          if (v == 'custom' && app.ringFile.isEmpty && mounted) await _pick(app);
        },
      ),
      if (custom) ...[
        const SizedBox(height: 10),
        Row(children: [
          Icon(Icons.music_note_rounded, size: 20, color: P.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(noFile ? 'No file chosen' : (app.ringName.isEmpty ? 'My ringtone' : app.ringName),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: noFile ? P.muted : P.text)),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _pick(app),
            icon: const Icon(Icons.folder_open_rounded, size: 18),
            label: Text(noFile ? 'Choose file' : 'Change'),
          ),
        ]),
      ],
      if (_msg != null)
        Padding(padding: const EdgeInsets.only(top: 6), child: Text(_msg!, style: TextStyle(fontSize: 12, color: P.bad))),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        onPressed: app.ringtone == 'off' || (custom && noFile)
            ? null
            : () async {
                final err = await app.previewRingtone();
                if (err != null && mounted) setState(() => _msg = err);
              },
        icon: Icon(app.previewing ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 18),
        label: Text(app.previewing ? 'Stop' : 'Play preview'),
      ),
      const SizedBox(height: 4),
      Text('Plays at the ringer volume; silent or vibrate mode mutes it. Own ringtone: MP3, WAV, OGG, M4A, AAC or FLAC, up to 15 MB.',
          style: TextStyle(fontSize: 12, color: P.muted, height: 1.4)),
    ]);
  }
}
