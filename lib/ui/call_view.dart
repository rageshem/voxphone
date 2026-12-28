import 'dart:async';

import 'package:flutter/material.dart';

import '../sip/models.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../theme/glass.dart';
import 'account_chip.dart';
import 'video_view.dart';

/// Full-window call screen shown while there is at least one call (live or just ended).
class CallView extends StatefulWidget {
  const CallView({super.key, required this.onAddCall, required this.hasLive});
  final VoidCallback onAddCall;
  final bool hasLive;

  @override
  State<CallView> createState() => _CallViewState();
}

class _CallViewState extends State<CallView> {
  Timer? _tick;
  bool _pad = false;
  bool _vidFull = true; // video calls open on the full video screen; "More" shows the usual call controls

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// What the person is told when a call ends: plain words, no SIP code. (The code stays in the call log for troubleshooting.)
  String _endText(CallInfo c) {
    final code = int.tryParse((c.endReason ?? '').trim().split(' ').first) ?? 0;
    switch (code) {
      case 486:
      case 600:
        return 'Busy';
      case 603:
      case 604:
        return 'Declined';
      case 480:
      case 404:
      case 410:
      case 503:
        return 'Not available';
      case 408:
      case 504:
        return 'No answer';
      case 401:
      case 403:
      case 407:
        return 'Call not allowed';
      case 488:
      case 606:
        return 'Call could not be connected';
      default:
        return code >= 500 ? 'Call failed. Please try again.' : 'Call ended';
    }
  }

  String _status(CallInfo c, {bool conf = false}) {
    switch (c.phase) {
      case CallPhase.dialing:
        return 'Calling…';
      case CallPhase.ringing:
        return 'Ringing…';
      case CallPhase.incoming:
        return 'Incoming call';
      case CallPhase.active:
        if (c.remoteHeld) return 'On hold by other party · ${fmtDuration(c.seconds)}';
        return conf ? 'Conference · ${fmtDuration(c.seconds)}' : fmtDuration(c.seconds);
      case CallPhase.held:
        return 'On hold · ${fmtDuration(c.seconds)}';
      case CallPhase.ended:
        return _endText(c);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = app.focusedCall ?? (app.calls.isEmpty ? null : app.calls.last);
    if (c == null) return const SizedBox.shrink();
    final incoming = c.phase == CallPhase.incoming;
    final ended = c.phase == CallPhase.ended;
    final inCall = c.phase == CallPhase.active || c.phase == CallPhase.held;
    // A conference is one screen for everybody in it (the individual calls stay behind it).
    final confView = app.inConf(c) && app.confCalls.length >= 2;
    final note = app.takeVideoNotice();
    if (note != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(note)));
      });
    }
    if (c.video && inCall && _vidFull && !confView) return _videoScreen(app, c);

    // Attended transfer: this call is the consultation leg of another call.
    final origin = app.consultOf.entries.where((e) => e.value == c.engineId).map((e) => e.key).firstOrNull;
    final originCall = origin == null ? null : app.calls.where((x) => x.engineId == origin && x.live).firstOrNull;

    return Glass(
      radius: 24,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      tint: incoming ? P.good : null,
      // Scrolls instead of overflowing when the window is at its smallest or the keypad is open.
      child: LayoutBuilder(
        // Everything is scaled to the window height so the whole call screen fits at once, like a phone.
        builder: (context, box) {
          final k = (box.maxHeight / 540 < box.maxWidth / 300 ? box.maxHeight / 540 : box.maxWidth / 300).clamp(0.45, 1.0).toDouble();
          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
            child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: IntrinsicHeight(
              child: Column(children: confView ? _confChildren(app, c, k) : [
        if (_tabCount(app) > 1) _tabs(app, c),
        const SizedBox(height: 6),
        _Avatar(text: c.title, ringing: incoming || c.phase == CallPhase.ringing, scale: k),
        const SizedBox(height: 8),
        Text(c.title,
            maxLines: 1,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            overflow: TextOverflow.ellipsis),
        if (c.name.isNotEmpty)
          Text(c.remote, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: P.muted, fontSize: 12.5)),
        const SizedBox(height: 4),
        if (app.accounts.length > 1)
          Builder(builder: (_) {
            final acc = app.accounts.where((x) => x.id == c.accountId).firstOrNull;
            return acc == null
                ? const SizedBox.shrink()
                : Padding(padding: const EdgeInsets.only(bottom: 4), child: AccountChip(app: app, account: acc));
          }),
        Text(_status(c, conf: app.inConf(c)),
            textAlign: TextAlign.center,
            style: TextStyle(color: ended ? P.warn : P.text2, fontSize: 13.5)),
        if (app.inConf(c))
          Builder(builder: (_) {
            final others = app.calls.where((x) => x.engineId != c.engineId && app.inConf(x)).toList();
            return others.isEmpty
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('with ${others.map((x) => x.title).join(', ')}', textAlign: TextAlign.center, style: TextStyle(color: P.muted, fontSize: 12.5)));
          }),
        if (c.dtmfSent.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(c.dtmfSent.length > 24 ? '…${c.dtmfSent.substring(c.dtmfSent.length - 24)}' : c.dtmfSent,
                style: TextStyle(letterSpacing: 2, color: P.muted)),
          ),
        if (originCall != null) ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: inCall ? () => app.completeAttended(originCall) : null,
            icon: const Icon(Icons.phone_forwarded_rounded, size: 18),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 230),
              child: Text('Transfer ${originCall.title} to this call', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
        const Spacer(),
        if (incoming)
          _incomingButtons(app, c, k)
        else if (_pad && inCall)
          _dtmfPad(app, c, k)
        else if (!ended)
          _controls(app, c, inCall, k),
        SizedBox(height: 14 * k),
        if (!incoming && !ended)
          GlassButton(
            size: 62 * k,
            icon: Icons.call_end_rounded,
            color: P.bad,
            tooltip: 'End call',
            onTap: () => app.hangup(c),
          ),
      ]),
            ),
          ),
            ),
          );
        },
      ),
    );
  }

  /// Video call: the other person fills the screen, the own camera is a small picture in the corner.
  Widget _videoScreen(AppState app, CallInfo c) {
    final ar = (c.vidW > 0 && c.vidH > 0) ? c.vidW / c.vidH : 3 / 4;
    Widget btn(IconData i, String tip, VoidCallback? f, {bool on = false, Color? color, double size = 54}) =>
        GlassButton(size: size, icon: i, active: on, color: color, tooltip: tip, onTap: f);
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(children: [
          Positioned.fill(
            child: Center(child: AspectRatio(aspectRatio: ar, child: const NativeVideoView(kind: 'remote'))),
          ),
          // No picture yet: say what is going on instead of showing a plain black screen.
          if (c.vidRx == 0)
            const Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 32),
                    child: _BlinkText('Connecting video...'),
                  ),
                ),
              ),
            ),
          if (c.videoAsk && !c.askDismissed)
            Positioned(
              left: 12,
              right: 12,
              bottom: 84,
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.72), borderRadius: BorderRadius.circular(14)),
                child: Row(children: [
                  Expanded(
                    child: Text('${c.title} is sharing video. Share your camera too?',
                        style: const TextStyle(fontSize: 13, color: Colors.white)),
                  ),
                  TextButton(onPressed: () => app.dismissVideoAsk(c), child: const Text('Not now')),
                  FilledButton(onPressed: () => app.shareCamera(c), child: const Text('Share')),
                ]),
              ),
            ),
          Positioned(
            top: 12,
            left: 14,
            right: 130,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Colors.white)),
              Text(_status(c), style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
            ]),
          ),
          Positioned(
            top: 10,
            right: 10,
            width: 100,
            height: 136,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: c.camOn
                  ? const NativeVideoView(kind: 'local')
                  : const ColoredBox(color: Colors.black87, child: Center(child: Icon(Icons.videocam_off_rounded, color: Colors.white54, size: 30))),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 14,
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
              btn(c.muted ? Icons.mic_off_rounded : Icons.mic_rounded, 'Mute', () => app.toggleMute(c), on: c.muted),
              btn(c.camOn ? Icons.videocam_rounded : Icons.videocam_off_rounded, c.camOn ? 'Camera off' : 'Camera on', () => app.toggleCamera(c), on: !c.camOn),
              btn(Icons.cameraswitch_rounded, 'Front / back camera', c.camOn ? () => app.flipCamera(c) : null),
              btn(app.speakerOn ? Icons.volume_up_rounded : Icons.volume_down_rounded, 'Speaker', () => app.toggleSpeaker(), on: app.speakerOn),
              btn(Icons.more_horiz_rounded, 'More call controls', () => setState(() => _vidFull = false)),
              btn(Icons.call_end_rounded, 'End call', () => app.hangup(c), color: P.bad),
            ]),
          ),
        ]),
      ),
    );
  }

  /// Tabs: every call that is not in the conference, plus one tab for the conference itself.
  int _tabCount(AppState app) {
    final conf = app.confCalls.length >= 2;
    return app.calls.where((x) => !(conf && app.inConf(x))).length + (conf ? 1 : 0);
  }

  Widget _tabs(AppState app, CallInfo current) {
    final conf = app.confCalls.length >= 2;
    final members = app.confCalls;
    // A scrolling Row (not a ListView): the call screen is laid out with IntrinsicHeight.
    return SizedBox(
      height: 34,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final x in app.calls)
            if (!(conf && app.inConf(x)))
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  selected: x.engineId == current.engineId,
                  onSelected: (_) => app.focus(x),
                  avatar: Icon(x.phase == CallPhase.held || x.remoteHeld ? Icons.pause_rounded : Icons.call_rounded, size: 14),
                  label: Text(x.title, style: const TextStyle(fontSize: 12)),
                ),
              ),
          if (conf)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                selected: app.inConf(current),
                onSelected: (_) => app.focus(members.first),
                avatar: const Icon(Icons.groups_rounded, size: 14),
                label: Text('Conference (${members.length + 1})', style: const TextStyle(fontSize: 12)),
              ),
            ),
        ]),
      ),
    );
  }

  /// The conference screen: everyone in one list, with one set of controls for the whole conference.
  List<Widget> _confChildren(AppState app, CallInfo c, double k) {
    final members = app.confCalls;
    final allHeld = members.every((x) => x.phase == CallPhase.held);
    final allMuted = members.every((x) => x.muted);
    final secs = members.map((x) => x.seconds).fold<int>(0, (a, b) => a > b ? a : b);
    Widget item(IconData i, String l, VoidCallback? f, {bool on = false}) => SizedBox(
          width: 78,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            GlassButton(size: 56 * k, icon: i, active: on, onTap: f),
            SizedBox(height: 4 * k),
            Text(l, maxLines: 1, style: TextStyle(fontSize: 11, color: P.muted)),
          ]),
        );
    String state(CallInfo x) => x.remoteHeld ? 'On hold by other party' : (x.phase == CallPhase.held ? 'On hold' : 'In the conference');
    return [
      if (_tabCount(app) > 1) _tabs(app, c),
      const SizedBox(height: 6),
      Container(
        width: 72 * k,
        height: 72 * k,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(colors: [Color(0xFF2AA7C9), Color(0xFF7C5CD6)], begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: Icon(Icons.groups_rounded, size: 38 * k),
      ),
      const SizedBox(height: 8),
      const Text('Conference', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
      const SizedBox(height: 2),
      Text('${members.length + 1} people · ${fmtDuration(secs)}${allHeld ? ' · On hold' : ''}',
          textAlign: TextAlign.center, style: TextStyle(color: P.text2, fontSize: 13.5)),
      const SizedBox(height: 10),
      for (final x in members)
        Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.fromLTRB(10, 4, 2, 4),
          decoration: BoxDecoration(color: P.wash(0.07), borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            CircleAvatar(
                radius: 14,
                backgroundColor: P.accent.withValues(alpha: 0.3),
                child: Text(x.title.isEmpty ? '?' : x.title.characters.first.toUpperCase(), style: const TextStyle(fontSize: 12))),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(x.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5)),
                Text(state(x), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: P.muted)),
              ]),
            ),
            IconButton(
              tooltip: 'Remove from the conference',
              visualDensity: VisualDensity.compact,
              onPressed: () => app.hangup(x),
              icon: Icon(Icons.call_end_rounded, size: 20, color: P.bad),
            ),
          ]),
        ),
      const Spacer(),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        item(allMuted ? Icons.mic_off_rounded : Icons.mic_rounded, 'Mute', () => app.muteConference(!allMuted), on: allMuted),
        item(Icons.pause_rounded, allHeld ? 'Resume' : 'Hold', () => app.holdConference(!allHeld), on: allHeld),
        item(Icons.add_call, 'Add call', widget.onAddCall),
      ]),
      TextButton.icon(
        onPressed: () => app.split(c),
        icon: const Icon(Icons.call_split_rounded, size: 18),
        label: const Text('Split into separate calls'),
      ),
      SizedBox(height: 6 * k),
      GlassButton(
        size: 62 * k,
        icon: Icons.call_end_rounded,
        color: P.bad,
        tooltip: 'Leave the conference (ends all its calls)',
        onTap: () => app.endConference(),
      ),
    ];
  }

  Widget _incomingButtons(AppState app, CallInfo c, double k) => Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        Column(children: [
          GlassButton(size: 64 * k, icon: Icons.call_end_rounded, color: P.bad, tooltip: 'Decline', onTap: () => app.hangup(c)),
          const SizedBox(height: 6),
          Text('Decline', style: TextStyle(fontSize: 12, color: P.muted)),
        ]),
        Column(children: [
          GlassButton(size: 64 * k, icon: Icons.call_rounded, color: P.good, tooltip: 'Answer', onTap: () => app.answer(c)),
          const SizedBox(height: 6),
          Text(c.wantVideo ? 'Voice only' : 'Answer', style: TextStyle(fontSize: 12, color: P.muted)),
        ]),
        if (c.wantVideo)
          Column(children: [
            GlassButton(size: 64 * k, icon: Icons.videocam_rounded, color: P.good, tooltip: 'Answer with video', onTap: () => app.answer(c, video: true)),
            const SizedBox(height: 6),
            Text('Video', style: TextStyle(fontSize: 12, color: P.muted)),
          ]),
      ]);

  /// Back to a normal voice call: the video stream is removed, the audio goes on.
  Future<void> _voiceOnly(AppState app, CallInfo c) async {
    final err = await app.setVideo(c, false);
    if (!mounted) return;
    setState(() => _vidFull = true);
    if (err != null) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(err)));
  }

  Future<void> _addVideo(AppState app, CallInfo c) async {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Asking the other side for video...'), duration: Duration(seconds: 3)));
    final err = await app.setVideo(c, true);
    if (err != null) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    // The video screen opens only when the other side accepts. If nothing happens, say so.
    for (var i = 0; i < 8; i++) {
      await Future.delayed(const Duration(milliseconds: 500));
      if (!mounted || c.video || !c.live) return;
    }
    if (!c.video && c.live) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('The other side did not accept video. The call stays a voice call.')));
      }
      return;
    }
  }

  Widget _controls(AppState app, CallInfo c, bool inCall, double k) {
    Widget item(IconData i, String l, VoidCallback? f, {bool on = false}) => SizedBox(
          width: 78,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            GlassButton(size: 56 * k, icon: i, active: on, onTap: f),
            SizedBox(height: 4 * k),
            Text(l, maxLines: 1, style: TextStyle(fontSize: 11, color: P.muted)),
          ]),
        );
    // Three icons per row, two rows: all six stay on screen together.
    final row1 = [
      item(c.muted ? Icons.mic_off_rounded : Icons.mic_rounded, 'Mute', inCall ? () => app.toggleMute(c) : null, on: c.muted),
      item(Icons.pause_rounded, c.phase == CallPhase.held ? 'Resume' : 'Hold',
          inCall ? () => app.hold(c, c.phase != CallPhase.held) : null,
          on: c.phase == CallPhase.held),
      item(Icons.dialpad_rounded, 'Keypad', inCall ? () => setState(() => _pad = true) : null),
    ];
    final row2 = [
      item(Icons.phone_forwarded_rounded, 'Transfer', inCall ? () => _transferDialog(app, c) : null),
      item(Icons.add_call, 'Add call', widget.onAddCall),
      if (app.inConf(c))
        item(Icons.call_split_rounded, 'Split', () => app.split(c), on: true)
      else
        item(Icons.call_merge_rounded, 'Merge', inCall && app.otherLiveCall(c) != null ? () => _merge(app, c) : null),
    ];
    final row3 = [
      if (c.video) ...[
        item(Icons.videocam_rounded, 'Video', inCall ? () => setState(() => _vidFull = true) : null),
        item(Icons.phone_in_talk_rounded, 'Voice only', inCall ? () => _voiceOnly(app, c) : null),
      ] else
        item(Icons.videocam_outlined, 'Add video', inCall ? () => _addVideo(app, c) : null),
      item(app.speakerOn ? Icons.volume_up_rounded : Icons.volume_down_rounded, 'Speaker', inCall ? () => app.toggleSpeaker() : null, on: app.speakerOn),
    ];
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: row1),
      SizedBox(height: 10 * k),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: row2),
      SizedBox(height: 10 * k),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: row3),
    ]);
  }

  Widget _dtmfPad(AppState app, CallInfo c, double k) {
    const keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '*', '0', '#'];
    return Column(mainAxisSize: MainAxisSize.min, children: [
      for (var r = 0; r < 4; r++)
        Padding(
          padding: EdgeInsets.symmetric(vertical: 3 * k),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            for (var kk = 0; kk < 3; kk++)
              GlassButton(size: 50 * k, label: keys[r * 3 + kk], onTap: () => app.sendDtmf(c, keys[r * 3 + kk])),
          ]),
        ),
      TextButton.icon(
          onPressed: () => setState(() => _pad = false),
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          label: const Text('Hide keypad')),
    ]);
  }

  Future<void> _merge(AppState app, CallInfo c) async {
    final err = await app.merge(c);
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  Future<void> _transferDialog(AppState app, CallInfo c) async {
    final ctl = TextEditingController();
    String? err;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
                    title: const Text('Transfer call'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 6),
              TextField(
                controller: ctl,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Transfer to (number or SIP address)'),
              ),
              if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: TextStyle(color: P.bad))),
              const SizedBox(height: 10),
              Text(
                'Blind: hands the call over straight away.\nConsult: speak to the other person first, then complete the transfer.',
                style: TextStyle(fontSize: 12, color: P.muted),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            OutlinedButton(
              onPressed: () async {
                final e = await app.dial(ctl.text, consult: true);
                if (e != null) {
                  set(() => err = e);
                } else if (ctx.mounted) {
                  Navigator.pop(ctx);
                }
              },
              child: const Text('Consult first'),
            ),
            FilledButton(
              onPressed: () async {
                final e = await app.blindTransfer(c, ctl.text);
                if (e != null) {
                  set(() => err = e);
                } else if (ctx.mounted) {
                  Navigator.pop(ctx);
                }
              },
              child: const Text('Blind transfer'),
            ),
          ],
        ),
      ),
    );
    Future.delayed(const Duration(milliseconds: 600), ctl.dispose); // the dialog is still fading out
  }
}

class _Avatar extends StatefulWidget {
  const _Avatar({required this.text, required this.ringing, this.scale = 1});
  final String text;
  final bool ringing;
  final double scale;
  @override
  State<_Avatar> createState() => _AvatarState();
}

class _AvatarState extends State<_Avatar> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final letter = widget.text.isEmpty ? '?' : widget.text.characters.first.toUpperCase();
    return AnimatedBuilder(
      animation: _c,
      builder: (_, __) => SizedBox(
        width: 112 * widget.scale,
        height: 112 * widget.scale,
        child: Stack(alignment: Alignment.center, children: [
          if (widget.ringing)
            Container(
              width: (80 + 32 * _c.value) * widget.scale,
              height: (80 + 32 * _c.value) * widget.scale,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: P.good.withValues(alpha: 1 - _c.value), width: 2),
              ),
            ),
          Container(
            width: 80 * widget.scale,
            height: 80 * widget.scale,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: [Color(0xFF2AA7C9), Color(0xFF7C5CD6)], begin: Alignment.topLeft, end: Alignment.bottomRight),
            ),
            child: Text(letter, style: TextStyle(fontSize: 34 * widget.scale, fontWeight: FontWeight.w600)),
          ),
        ]),
      ),
    );
  }
}

/// Text that fades in and out slowly (used while the other side has not sent any video yet).
class _BlinkText extends StatefulWidget {
  const _BlinkText(this.text);
  final String text;

  @override
  State<_BlinkText> createState() => _BlinkTextState();
}

class _BlinkTextState extends State<_BlinkText> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween<double>(begin: 0.25, end: 1.0).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
        child: Text(
          widget.text,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: Colors.white, letterSpacing: 0.3),
        ),
      );
}
