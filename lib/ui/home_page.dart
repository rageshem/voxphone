import 'package:flutter/material.dart';

import '../sip/models.dart';
import '../state/app_scope.dart';
import '../theme/glass.dart';

/// Start screen: the animated logo, the connection state and a Dial button.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.onDial});
  final VoidCallback onDial;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final a = app.activeAccount;
    final st = a == null ? RegState.off : (app.reg[a.id] ?? RegState.off);
    final on = st == RegState.ok;
    return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Expanded(
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
            AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final t = _c.value;
                // gentle "breathing" of the logo plus three ripples that spread out and fade, in a loop
                final breathe = 1 + 0.035 * (0.5 - 0.5 * (1 - 2 * (t < .5 ? t : 1 - t)).abs());
                return SizedBox(
                  width: 190,
                  height: 190,
                  child: Stack(alignment: Alignment.center, children: [
                    for (var i = 0; i < 3; i++)
                      Builder(builder: (_) {
                        final p = (t + i / 3) % 1.0;
                        return Opacity(
                          opacity: (1 - p) * 0.45,
                          child: Container(
                            width: 110 + 80 * p,
                            height: 110 + 80 * p,
                            decoration: BoxDecoration(
                                shape: BoxShape.circle, border: Border.all(color: P.accent, width: 1.6)),
                          ),
                        );
                      }),
                    Transform.scale(
                      scale: breathe,
                      child: app.homeLogo == null
                          ? Image.asset('assets/logo_mark.png', width: 120, height: 120, filterQuality: FilterQuality.high)
                          : Image.memory(app.homeLogo!,
                              width: 120,
                              height: 120,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.high,
                              errorBuilder: (_, __, ___) =>
                                  Image.asset('assets/logo_mark.png', width: 120, height: 120, filterQuality: FilterQuality.high)),
                    ),
                  ]),
                );
              },
            ),
            const SizedBox(height: 6),
            const Text('VoxPhone', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, letterSpacing: .5)),
            // The active account and its state are shown in the title bar. Here only a problem is spelled out.
            if (a == null || !on) ...[
              const SizedBox(height: 6),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: regColor(st))),
                const SizedBox(width: 6),
                Text(a == null ? 'No account' : '${regLabel(st)} - ${a.user}', style: TextStyle(fontSize: 12.5, color: P.muted)),
              ]),
            ],
          ]),
          ),
        ),
      ),
      FilledButton.icon(
        onPressed: widget.onDial,
        icon: const Icon(Icons.call_rounded),
        label: const Padding(padding: EdgeInsets.symmetric(vertical: 8, horizontal: 14), child: Text('Dial')),
        style: FilledButton.styleFrom(shape: const StadiumBorder()),
      ),
      const SizedBox(height: 10),
    ]);
  }
}
