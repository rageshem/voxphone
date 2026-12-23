import 'dart:ui' show Size;

class WindowPreset {
  const WindowPreset(this.id, this.label, this.size, this.textScale);
  final String id;
  final String label;
  final Size size;
  final double textScale;
}

/// The three window sizes offered in Settings > Appearance.
class WindowPresets {
  static const compact = WindowPreset('compact', 'Compact', Size(300, 520), 0.9);
  static const small = WindowPreset('small', 'Small', Size(340, 600), 1.0);
  static const large = WindowPreset('large', 'Large', Size(420, 740), 1.1);
  static const all = [compact, small, large];

  static WindowPreset byId(String id) => all.firstWhere((p) => p.id == id, orElse: () => small);

  /// Phones have no resizable window: only the text scale of the chosen preset applies.
  static Future<void> apply(WindowPreset p) async {}
}
