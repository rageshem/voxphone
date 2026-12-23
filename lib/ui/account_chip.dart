import 'package:flutter/material.dart';
import '../sip/models.dart';
import '../state/app_state.dart';
import '../theme/glass.dart';

const _palette = <Color>[
  Color(0xFF4DA3FF), Color(0xFFFF8A4D), Color(0xFF3DDC97), Color(0xFFC77DFF),
  Color(0xFFFFD34D), Color(0xFFFF5D8F), Color(0xFF2EC4C4),
];

/// Each account gets its own colour (by its position in the list) so it is recognisable at a glance.
Color accountColor(AppState app, String id) {
  final i = app.accounts.indexWhere((a) => a.id == id);
  return _palette[(i < 0 ? 0 : i) % _palette.length];
}

/// "Office · 1001", or just "1001" when the account has no separate name.
String accountLabel(SipAccount a) => a.name.isEmpty || a.name == a.user ? a.user : '${a.name} · ${a.user}';

/// Coloured badge with the account's extension (last 4 characters) inside.
class AccountBadge extends StatelessWidget {
  const AccountBadge({super.key, required this.color, required this.text, this.size = 22});
  final Color color;
  final String text;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        // Rounded rectangle that grows with the number, so the whole extension (e.g. 1001) is readable.
        height: size,
        constraints: BoxConstraints(minWidth: size),
        padding: EdgeInsets.symmetric(horizontal: size * 0.3),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: color.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(size * 0.32)),
        child: Text(text,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(fontSize: size * 0.5, fontWeight: FontWeight.w700, color: Colors.black87, height: 1.1)),
      );
}

/// Small pill: "● Office · 1001". Used on the call screen.
class AccountChip extends StatelessWidget {
  const AccountChip({super.key, required this.app, required this.account});
  final AppState app;
  final SipAccount account;
  @override
  Widget build(BuildContext context) {
    final c = accountColor(app, account.id);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
          color: c.withValues(alpha: 0.18), borderRadius: BorderRadius.circular(20), border: Border.all(color: c.withValues(alpha: 0.7))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.account_circle_outlined, size: 14, color: c),
        const SizedBox(width: 5),
        Flexible(child: Text(accountLabel(account), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: P.text2))),
      ]),
    );
  }
}

/// Title-bar account indicator. With several accounts it opens a menu to switch.
class AccountSwitcher extends StatelessWidget {
  const AccountSwitcher({super.key, required this.app});
  final AppState app;
  @override
  Widget build(BuildContext context) {
    final a = app.activeAccount;
    if (a == null) return const SizedBox.shrink();
    final s = app.reg[a.id] ?? RegState.off;
    final c = accountColor(app, a.id);
    final usable = app.accounts.where((x) => x.enabled).toList(); // a disabled account is not offered
    final multi = usable.length > 1;
    final label = Row(mainAxisSize: MainAxisSize.min, children: [
      AccountBadge(color: c, text: a.user, size: 20),
      const SizedBox(width: 6),
      Container(width: 7, height: 7, decoration: BoxDecoration(color: regColor(s), shape: BoxShape.circle)),
      const SizedBox(width: 5),
      // Only the name/number here: the status text made it too long for a small window. The dot shows the state
      // and the tooltip spells it out.
      // The badge already shows the extension: add the account name only when there is a separate one.
      if (a.name.isNotEmpty && a.name != a.user)
        Flexible(
            child: Tooltip(
                message: '${accountLabel(a)} · ${regLabel(s)}',
                child: Text(a.name, maxLines: 1, softWrap: false, overflow: TextOverflow.fade, style: TextStyle(fontSize: 11.5, color: P.text2)))),
      if (multi) Icon(Icons.arrow_drop_down_rounded, size: 18, color: P.text2),
    ]);
    if (!multi) return label;
    return PopupMenuButton<String>(
      tooltip: 'Switch account',
      padding: EdgeInsets.zero,
      onSelected: app.selectAccount,
      itemBuilder: (_) => [
        for (final x in usable)
          PopupMenuItem(
            value: x.id,
            child: Row(children: [
              AccountBadge(color: accountColor(app, x.id), text: x.user, size: 22),
              const SizedBox(width: 10),
              Expanded(child: Text(accountLabel(x), overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 8),
              Container(width: 8, height: 8, decoration: BoxDecoration(color: regColor(app.reg[x.id] ?? RegState.off), shape: BoxShape.circle)),
              if (x.id == a.id) ...[const SizedBox(width: 8), const Icon(Icons.check_rounded, size: 16)],
            ]),
          ),
      ],
      child: label,
    );
  }
}
