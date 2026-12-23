import 'package:flutter/material.dart';

import '../state/app_scope.dart';
import '../theme/glass.dart';
import 'account_chip.dart';
import 'call_view.dart';
import 'contacts_page.dart';
import 'dialer_page.dart';
import 'full_message.dart';
import 'history_page.dart';
import 'home_page.dart';
import 'settings_page.dart';
import 'welcome.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;
  bool _home = true; // the start screen shows over the dialer until Dial is pressed
  bool _welcomeShown = false;
  bool _showCall = true; // false while the user adds a second call from the dialer
  int _prevCalls = 0;

  void _go(int i) {
    AppScope.of(context).stopDialTone();
    setState(() {
      _tab = i;
      if (i == 0) _home = false;
    });
  }

  void _goHome() {
    AppScope.of(context).stopDialTone();
    setState(() {
      _tab = 0;
      _home = true;
      _showCall = false;
    });
  }

  void _dial() {
    setState(() => _home = false);
    AppScope.of(context).startDialTone();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final live = app.liveCalls;

    // A new call (incoming or outgoing) always brings the call screen forward.
    if (app.calls.length > _prevCalls || app.calls.isEmpty) _showCall = true;
    // When the last call ends, return to the start screen.
    if (_prevCalls > 0 && app.calls.isEmpty) {
      _home = true;
      _tab = 0;
    }
    _prevCalls = app.calls.length;
    final inCall = app.calls.isNotEmpty;
    final showCall = inCall && _showCall;

    // First start with no account: guide the user through the three details.
    if (!_welcomeShown && app.ready && app.accounts.isEmpty && !app.store.welcomeDone) {
      _welcomeShown = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showWelcome(context);
      });
    }

    return Scaffold(
      // stretch: panels must fill the window width instead of shrinking to their contents
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const _TitleBar(),
        if (app.error != null) _ErrorBar(message: app.error!),
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(10, 0, 10, showCall ? 10 : 6),
            child: showCall
                // The menu bar stays at the bottom during a call; a tap on it steps the call screen aside
                // (the green "Call in progress" bar leads back). The call itself keeps running.
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(
                      child: CallView(
                          onAddCall: () => setState(() {
                                _showCall = false;
                                _tab = 0;
                                _home = false;
                              }),
                          hasLive: live.isNotEmpty),
                    ),
                    const SizedBox(height: 8),
                    _NavBar(
                        tab: -1,
                        home: false,
                        onHome: _goHome,
                        onTab: (i) => setState(() {
                              _tab = i;
                              _showCall = false;
                            }),
                        missed: app.history.where((h) => h.kind == 'missed').length),
                  ])
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    if (inCall)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: P.good.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => setState(() => _showCall = true),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              child: Row(children: [
                                Icon(Icons.call_rounded, size: 18, color: P.good),
                                const SizedBox(width: 8),
                                const Expanded(child: Text('Call in progress - tap to return')),
                                const Icon(Icons.chevron_right_rounded),
                              ]),
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      child: IndexedStack(index: _tab, children: [
                        // the start screen replaces the dialer (not drawn over it) until Dial is pressed
                        _home
                            ? HomePage(onDial: _dial)
                            : DialerPage(onCallStarted: () => setState(() => _showCall = true)),
                        const HistoryPage(),
                        const ContactsPage(),
                        const SettingsPage(),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    _NavBar(tab: _tab, home: _home && _tab == 0, onHome: _goHome, onTab: _go, missed: app.history.where((h) => h.kind == 'missed').length),
                  ]),
          ),
        ),
      ]),
    );
  }
}

class _TitleBar extends StatelessWidget {
  const _TitleBar();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final a = app.activeAccount;
    final s = a == null ? null : app.reg[a.id];
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            Image.asset('assets/logo.png', height: 26, filterQuality: FilterQuality.high),
            const SizedBox(width: 10),
            if (a != null && s != null) Flexible(child: AccountSwitcher(app: app)),
          ]),
        ),
      ),
    );
  }
}

class _ErrorBar extends StatelessWidget {
  const _ErrorBar({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(color: P.bad.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(12)),
        child: InkWell(
          onTap: () => showFullMessage(context, message, title: 'Details'),
          child: Text(message, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: P.bad, fontSize: 13)),
        ),
      );
}

class _NavBar extends StatelessWidget {
  const _NavBar({required this.tab, required this.home, required this.onHome, required this.onTab, required this.missed});
  final int tab;
  final bool home;
  final VoidCallback onHome;
  final ValueChanged<int> onTab;
  final int missed;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return SizedBox(
      height: 62,
      child: Glass(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        radius: 20,
        child: Row(children: [
          _item(Icons.home_rounded, 'Home', -2, selected: home, onTap: onHome),
          _item(Icons.dialpad_rounded, 'Dialer', 0),
          _item(Icons.history_rounded, 'Recents', 1, badge: missed),
          _item(Icons.people_alt_rounded, 'Contacts', 2),
          Tooltip(
            message: app.dnd ? 'Do not disturb: on' : 'Do not disturb: off',
            child: IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              padding: EdgeInsets.zero,
              onPressed: () => app.setDnd(!app.dnd),
              icon: Icon(app.dnd ? Icons.do_not_disturb_on_rounded : Icons.notifications_active_outlined,
                  size: 22, color: app.dnd ? P.bad : P.muted),
            ),
          ),
          _item(Icons.tune_rounded, 'Settings', 3),
        ]),
      ),
    );
  }

  Widget _item(IconData icon, String label, int i, {int badge = 0, bool? selected, VoidCallback? onTap}) {
    final on = selected ?? (!home && tab == i);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap ?? () => onTab(i),
          child: Container(
            decoration: BoxDecoration(
              color: on ? P.accent.withValues(alpha: 0.22) : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: on ? P.accent.withValues(alpha: 0.5) : Colors.transparent),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Badge(
                isLabelVisible: badge > 0,
                label: Text('$badge'),
                child: Icon(icon, color: on ? P.text : P.muted, size: 22),
              ),
              const SizedBox(height: 2),
              FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: TextStyle(fontSize: 10, color: on ? P.text : P.muted))),
            ]),
          ),
        ),
      ),
    );
  }
}
