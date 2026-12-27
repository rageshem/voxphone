import 'package:flutter/material.dart';

import 'package:flutter/services.dart';

import '../sip/models.dart';
import '../state/app_scope.dart';
import '../theme/glass.dart';
import 'account_chip.dart';
import 'full_message.dart';

class DialerPage extends StatefulWidget {
  const DialerPage({super.key, required this.onCallStarted});
  final VoidCallback onCallStarted;

  @override
  State<DialerPage> createState() => _DialerPageState();
}

class _DialerPageState extends State<DialerPage> {
  final _ctl = TextEditingController();
  final _focus = FocusNode();
  String? _msg;

  static const _keys = [
    ['1', ''], ['2', 'ABC'], ['3', 'DEF'],
    ['4', 'GHI'], ['5', 'JKL'], ['6', 'MNO'],
    ['7', 'PQRS'], ['8', 'TUV'], ['9', 'WXYZ'],
    ['*', ''], ['0', '+'], ['#', ''],
  ];

  @override
  void initState() {
    super.initState();
    // typing on the keyboard also ends the dial tone
    _ctl.addListener(() {
      if (_ctl.text.isNotEmpty) AppScope.of(context).stopDialTone();
    });
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  /// Phone: the on-screen keypad is the normal way to dial, so the system keyboard stays closed unless the user asks
  /// for it with the keyboard button (needed for letters, for example 1001@192.168.1.50).
  bool _sysKb = false;

  void _toggleKeyboard() {
    setState(() => _sysKb = !_sysKb);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_sysKb) {
        _focus.requestFocus();
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      } else {
        _focus.unfocus();
        SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      }
    });
  }

  /// PC keyboard: digits and dial characters go to the number field even when it does not have the focus
  /// (for example right after a button was clicked). Backspace edits, Enter calls.
  bool _onKey(KeyEvent e) {
    if (!mounted || e is! KeyDownEvent || !TickerMode.of(context)) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    if (_focus.hasFocus) return false; // the field handles it itself
    final primary = FocusManager.instance.primaryFocus?.context;
    if (primary != null && primary.findAncestorWidgetOfExactType<EditableText>() != null) return false;
    if (primary?.widget is EditableText) return false; // another text field (settings, search) keeps its keys
    final ch = e.character;
    if (ch != null && ch.length == 1 && RegExp(r'[0-9A-Za-z*#+@._:\-]').hasMatch(ch)) {
      _focus.requestFocus();
      _add(ch);
      return true;
    }
    if (e.logicalKey == LogicalKeyboardKey.backspace) {
      _back();
      return true;
    }
    if (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (_ctl.text.trim().isNotEmpty) _call();
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _add(String s) {
    AppScope.of(context).keyTone(s);
    // Always append at the end. Taking the field's selection made a digit replace the first one: the field may
    // be focused with everything selected or the caret at the start (focus change, click on the keypad).
    final t = _ctl.text;
    void toEnd() => _ctl.selection = TextSelection.collapsed(offset: _ctl.text.length);
    _ctl.value = TextEditingValue(text: t + s, selection: TextSelection.collapsed(offset: t.length + s.length));
    if (_sysKb) _focus.requestFocus();
    // keep the caret at the end after the frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) toEnd();
    });
    setState(() => _msg = null);
  }

  void _back() {
    final t = _ctl.text;
    if (t.isEmpty) return;
    _ctl.text = t.substring(0, t.length - 1);
    _ctl.selection = TextSelection.collapsed(offset: _ctl.text.length);
    setState(() {});
  }

  Future<void> _call({bool video = false}) async {
    final app = AppScope.of(context);
    final err = await app.dial(_ctl.text, video: video);
    if (!mounted) return;
    setState(() => _msg = err);
    if (err == null) {
      _ctl.clear();
      widget.onCallStarted();
    }
  }

  Future<void> _redial() async {
    final app = AppScope.of(context);
    final err = await app.redial();
    if (!mounted) return;
    setState(() => _msg = err);
    if (err == null) {
      _ctl.clear();
      widget.onCallStarted();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final a = app.activeAccount;
    return Glass(
      radius: 24,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: 330,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (app.accounts.length > 1 && a != null)
              Padding(
                // Read-only: the account is chosen with the switcher in the title bar.
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text('Calling from', style: TextStyle(fontSize: 12.5, color: P.muted)),
                  const SizedBox(width: 8),
                  AccountBadge(color: accountColor(app, a.id), text: a.user, size: 26),
                  const SizedBox(width: 8),
                  Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: regColor(app.reg[a.id] ?? RegState.off), shape: BoxShape.circle)),
                  const SizedBox(width: 5),
                  Text(regLabel(app.reg[a.id] ?? RegState.off), style: TextStyle(fontSize: 12.5, color: P.muted)),
                ]),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: TextButton.icon(
                onPressed: () async {
                  final err = await app.dial('*97');
                  if (!mounted) return;
                  setState(() => _msg = err);
                  if (err == null) widget.onCallStarted();
                },
                icon: Badge(
                  isLabelVisible: app.voicemailNew > 0,
                  label: Text('${app.voicemailNew}'),
                  child: const Icon(Icons.voicemail_rounded, size: 20),
                ),
                label: Text(app.voicemailNew > 0 ? 'Voicemail (${app.voicemailNew} new)' : 'Voicemail'),
              ),
            ),
            TextField(
              controller: _ctl,
              focusNode: _focus,
              autofocus: false,
              keyboardType: _sysKb ? TextInputType.emailAddress : TextInputType.none,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 26, letterSpacing: 1.0, fontWeight: FontWeight.w300),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9A-Za-z*#+@._:\[\]\-]'))],
              onSubmitted: (_) => _call(),
              decoration: InputDecoration(
                hintText: 'Number, SIP address or IP',
                hintStyle: TextStyle(fontSize: 15, letterSpacing: 0, color: P.faint),
                contentPadding: const EdgeInsets.symmetric(vertical: 13, horizontal: 12),
                suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      icon: Icon(_sysKb ? Icons.keyboard_hide_outlined : Icons.keyboard_outlined, size: 20),
                      onPressed: _toggleKeyboard,
                      tooltip: _sysKb ? 'Hide keyboard' : 'Keyboard (letters)'),
                  IconButton(
                      icon: const Icon(Icons.backspace_outlined, size: 20),
                      onPressed: _ctl.text.isEmpty ? null : _back,
                      tooltip: 'Delete'),
                ]),
              ),
              onChanged: (_) => setState(() => _msg = null),
            ),
            SizedBox(
              height: 44,
              child: Center(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _msg == null ? null : () => showFullMessage(context, _msg!, title: 'Details'),
                  child: Text(_msg ?? (a == null ? 'Add an account in Settings, or type an IP such as 1001@192.168.1.50.' : ''),
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: _msg != null ? P.bad : P.muted)),
                ),
              ),
            ),
            const SizedBox(height: 2),
            for (var r = 0; r < 4; r++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                  for (var c = 0; c < 3; c++)
                    GlassButton(
                      size: 64,
                      label: _keys[r * 3 + c][0],
                      caption: _keys[r * 3 + c][1].isEmpty ? null : _keys[r * 3 + c][1],
                      onTap: () => _add(_keys[r * 3 + c][0]),
                    ),
                ]),
              ),
            const SizedBox(height: 8),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              GlassButton(
                size: 48,
                icon: Icons.replay_rounded,
                tooltip: app.lastDialed.isEmpty ? 'Redial' : 'Redial ${app.lastDialed}',
                onTap: app.lastDialed.isEmpty ? null : _redial,
              ),
              const SizedBox(width: 22),
              GlassButton(
                size: 68,
                icon: Icons.call_rounded,
                color: P.good,
                tooltip: 'Call',
                onTap: _ctl.text.trim().isEmpty ? null : _call,
              ),
              const SizedBox(width: 22),
              GlassButton(
                size: 48,
                icon: Icons.videocam_rounded,
                tooltip: 'Video call',
                onTap: _ctl.text.trim().isEmpty ? null : () => _call(video: true),
              ),
            ]),
          ]),
          ),
        ),
      ),
    );
  }
}
