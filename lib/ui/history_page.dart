import 'package:flutter/material.dart';

import '../state/app_scope.dart';
import '../theme/glass.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  static String _when(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final t = '${two(d.hour)}:${two(d.minute)}';
    if (d.year == now.year && d.month == now.month && d.day == now.day) return 'Today $t';
    final y = now.subtract(const Duration(days: 1));
    if (d.year == y.year && d.month == y.month && d.day == y.day) return 'Yesterday $t';
    return '${d.year}-${two(d.month)}-${two(d.day)} $t';
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Glass(
      radius: 24,
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 6),
      child: Column(children: [
        Row(children: [
          const Text('Recents', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const Spacer(),
          TextButton.icon(
            onPressed: app.history.isEmpty ? null : () => app.clearHistory(),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: const Text('Clear'),
          ),
        ]),
        const Divider(height: 16),
        Expanded(
          child: app.history.isEmpty
              ? Center(child: Text('No calls yet.', style: TextStyle(color: P.muted)))
              : ListView.builder(
                  itemCount: app.history.length,
                  itemBuilder: (_, i) {
                    final h = app.history[i];
                    final (icon, color) = switch (h.kind) {
                      'in' => (Icons.call_received_rounded, P.good),
                      'missed' => (Icons.call_missed_rounded, P.bad),
                      _ => (Icons.call_made_rounded, P.accent),
                    };
                    return ListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 2),
                      minLeadingWidth: 20,
                      horizontalTitleGap: 8,
                      leading: Icon(icon, color: color, size: 20),
                      title: Text(h.name.isNotEmpty ? h.name : h.number, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                          '${h.name.isNotEmpty ? '${h.number} · ' : ''}${_when(h.ts)}${h.seconds > 0 ? ' · ${fmtDuration(h.seconds)}' : ''}${app.accounts.length > 1 && h.account.isNotEmpty ? '\nvia ${h.account}' : ''}',
                          style: TextStyle(color: P.muted, fontSize: 12.5)),
                      trailing: IconButton(
                        icon: Icon(Icons.call_rounded, color: P.good, size: 20),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                        tooltip: 'Call back',
                        onPressed: () async {
                          final err = await app.dial(h.number);
                          if (err != null && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
                          }
                        },
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
