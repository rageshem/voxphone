import 'dart:ui';

import 'package:flutter/material.dart';

import '../sip/models.dart';

/// One selectable look. Add a new style by adding a const here and listing it in [VoxStyle.all].
class VoxStyle {
  const VoxStyle({
    required this.id,
    required this.name,
    required this.blurb,
    required this.dark,
    required this.bg,
    required this.glows,
    required this.text,
    required this.text2,
    required this.muted,
    required this.faint,
    required this.line,
    required this.ink,
    required this.accent,
    required this.good,
    required this.bad,
    required this.warn,
    required this.panelBase,
    required this.panelTop,
    required this.panelBottom,
    required this.panelBorder,
    required this.keyFill,
    required this.fieldFill,
    required this.dialogBg,
    this.soft = false,
    this.blur = true,
  });

  final String id, name, blurb;
  final bool dark;
  final List<Color> bg; // three-stop background gradient
  final List<Color> glows; // three soft colour washes behind the panels
  final Color text, text2, muted, faint, line;
  final Color ink; // colour used for translucent washes (white on dark, near-black on light)
  final Color accent, good, bad, warn;
  final Color panelBase;
  final double panelTop, panelBottom; // panel fill opacity (top-left / bottom-right)
  final Color panelBorder;
  final Color keyFill;
  final Color fieldFill;
  final Color dialogBg;
  final bool soft; // embossed (neumorphic) panels and keys instead of frosted glass
  final bool blur;

  static const glassDark = VoxStyle(
    id: 'glass_dark',
    name: 'Glass dark',
    blurb: 'Frosted panels over a dark gradient.',
    dark: true,
    bg: [Color(0xF00B1220), Color(0xF0101B2E), Color(0xF0140F26)],
    glows: [Color(0x552AA7C9), Color(0x557C5CD6), Color(0x333AD6A0)],
    text: Color(0xFFEAF0FA),
    text2: Color(0xFFC9D6EA),
    muted: Color(0xFF9FB0C8),
    faint: Color(0xFF6F7F96),
    line: Color(0x1FFFFFFF),
    ink: Color(0xFFFFFFFF),
    accent: Color(0xFF2AA7C9),
    good: Color(0xFF4CC27A),
    bad: Color(0xFFEF6B6B),
    warn: Color(0xFFE9B04A),
    panelBase: Color(0xFFFFFFFF),
    panelTop: 0.13,
    panelBottom: 0.05,
    panelBorder: Color(0x29FFFFFF),
    keyFill: Color(0x19FFFFFF),
    fieldFill: Color(0x12FFFFFF),
    dialogBg: Color(0xEE141B24),
  );

  static const lightFrost = VoxStyle(
    id: 'light_frost',
    name: 'Light frost',
    blurb: 'Bright frosted glass with soft colour washes.',
    dark: false,
    bg: [Color(0xFFE9F0FB), Color(0xFFE3ECF8), Color(0xFFEAE6F8)],
    glows: [Color(0x998FC2F7), Color(0x99CDBDF5), Color(0x66A8E6CF)],
    text: Color(0xFF0F1B2D),
    text2: Color(0xFF2B3A52),
    muted: Color(0xFF5A6A82),
    faint: Color(0xFF8795AB),
    line: Color(0x1F0F1B2D),
    ink: Color(0xFF0F1B2D),
    accent: Color(0xFF1F7AE0),
    good: Color(0xFF1F9D55),
    bad: Color(0xFFD64545),
    warn: Color(0xFFB7791F),
    panelBase: Color(0xFFFFFFFF),
    panelTop: 0.78,
    panelBottom: 0.55,
    panelBorder: Color(0x1F0F1B2D),
    keyFill: Color(0xE6FFFFFF),
    fieldFill: Color(0x0D0F1B2D),
    dialogBg: Color(0xF5FFFFFF),
  );

  static const softUi = VoxStyle(
    id: 'soft_ui',
    name: 'Soft UI',
    blurb: 'Embossed, tactile buttons on a calm grey surface.',
    dark: false,
    bg: [Color(0xFFE3E8F0), Color(0xFFE3E8F0), Color(0xFFE3E8F0)],
    glows: [Color(0x00000000), Color(0x00000000), Color(0x00000000)],
    text: Color(0xFF2B3445),
    text2: Color(0xFF3F4A5E),
    muted: Color(0xFF7B879B),
    faint: Color(0xFFA0AABB),
    line: Color(0x1F2B3445),
    ink: Color(0xFF2B3445),
    accent: Color(0xFF4A6CF7),
    good: Color(0xFF33B27A),
    bad: Color(0xFFD9534F),
    warn: Color(0xFFB7791F),
    panelBase: Color(0xFFE3E8F0),
    panelTop: 1,
    panelBottom: 1,
    panelBorder: Color(0x00000000),
    keyFill: Color(0xFFE3E8F0),
    fieldFill: Color(0xFFDCE2EB),
    dialogBg: Color(0xFFE3E8F0),
    soft: true,
    blur: false,
  );

  static const all = [glassDark, lightFrost, softUi];

  static VoxStyle byId(String? id) => all.firstWhere((s) => s.id == id, orElse: () => glassDark);
}

/// Tells the widgets that call [StyleScope.watch] to rebuild when another style is chosen. Without it a widget that Flutter
/// considers unchanged (the background, a panel under a const parent) would keep drawing the colours of the old style.
class StyleScope extends InheritedWidget {
  const StyleScope({super.key, required this.styleId, required super.child});
  final String styleId;

  static void watch(BuildContext context) => context.dependOnInheritedWidgetOfExactType<StyleScope>();

  @override
  bool updateShouldNotify(StyleScope old) => old.styleId != styleId;
}

/// The palette of the style that is currently selected. Widgets rebuild when the style changes
/// (AppState notifies), so reading these getters during build always gives the active colours.
class P {
  static VoxStyle s = VoxStyle.glassDark;
  static Color get text => s.text;
  static Color get text2 => s.text2;
  static Color get muted => s.muted;
  static Color get faint => s.faint;
  static Color get line => s.line;
  static Color get accent => s.accent;
  static Color get good => s.good;
  static Color get bad => s.bad;
  static Color get warn => s.warn;
  static Color wash(double alpha) => s.ink.withValues(alpha: alpha);
}

/// Colours every text style and shrinks its size by [factor]. TextTheme.apply(fontSizeFactor:) fails on Android with
/// "fontSizeFactor == 1.0" when a style has no size yet, so the size is taken from the standard Material sizes then.
TextTheme _scaledText(TextTheme t, double factor, Color color) {
  const g = Typography.englishLike2021;
  TextStyle? one(TextStyle? a, TextStyle? geo) {
    final base = a ?? geo;
    if (base == null) return null;
    final size = a?.fontSize ?? geo?.fontSize;
    return base.copyWith(color: color, fontSize: size == null ? null : size * factor);
  }

  return TextTheme(
    displayLarge: one(t.displayLarge, g.displayLarge),
    displayMedium: one(t.displayMedium, g.displayMedium),
    displaySmall: one(t.displaySmall, g.displaySmall),
    headlineLarge: one(t.headlineLarge, g.headlineLarge),
    headlineMedium: one(t.headlineMedium, g.headlineMedium),
    headlineSmall: one(t.headlineSmall, g.headlineSmall),
    titleLarge: one(t.titleLarge, g.titleLarge),
    titleMedium: one(t.titleMedium, g.titleMedium),
    titleSmall: one(t.titleSmall, g.titleSmall),
    bodyLarge: one(t.bodyLarge, g.bodyLarge),
    bodyMedium: one(t.bodyMedium, g.bodyMedium),
    bodySmall: one(t.bodySmall, g.bodySmall),
    labelLarge: one(t.labelLarge, g.labelLarge),
    labelMedium: one(t.labelMedium, g.labelMedium),
    labelSmall: one(t.labelSmall, g.labelSmall),
  );
}

ThemeData buildTheme(VoxStyle s) {
  final base = ThemeData(
    useMaterial3: true,
    brightness: s.dark ? Brightness.dark : Brightness.light,
    colorScheme: ColorScheme.fromSeed(seedColor: s.accent, brightness: s.dark ? Brightness.dark : Brightness.light),
    fontFamily: 'Segoe UI',
    visualDensity: VisualDensity.compact,
  );
  return base.copyWith(
    scaffoldBackgroundColor: Colors.transparent,
    textTheme: _scaledText(base.textTheme, 0.94, s.text),
    iconTheme: IconThemeData(color: s.text),
    dialogTheme: DialogThemeData(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      titleTextStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: s.text, fontFamily: 'Segoe UI'),
      backgroundColor: s.dialogBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: s.fieldFill,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      hintStyle: TextStyle(color: s.faint),
      labelStyle: TextStyle(color: s.muted, fontSize: 13),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      isDense: true,
    ),
    switchTheme: const SwitchThemeData(materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, insetPadding: EdgeInsets.all(12)),
    dividerColor: s.line,
    listTileTheme: ListTileThemeData(
        textColor: s.text,
        iconColor: s.text,
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 6),
        minLeadingWidth: 28),
  );
}

/// Gradient background with soft colour glows, so the panels have something to sit on.
class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    StyleScope.watch(context);
    final s = P.s;
    return Stack(children: [
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: s.bg),
          ),
        ),
      ),
      Positioned(left: -120, top: -80, child: _glow(s.glows[0], 380)),
      Positioned(right: -140, bottom: -120, child: _glow(s.glows[1], 420)),
      Positioned(right: 160, top: 60, child: _glow(s.glows[2], 240)),
      Positioned.fill(child: child),
    ]);
  }

  Widget _glow(Color c, double size) => IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [c, Colors.transparent])),
        ),
      );
}

List<BoxShadow> softShadows({double d = 6, double blur = 14}) => [
      BoxShadow(color: const Color(0x66B4BCCB), offset: Offset(d * 0.5, d * 0.5), blurRadius: blur * 0.6),
      BoxShadow(color: const Color(0x80FFFFFF), offset: Offset(-d * 0.4, -d * 0.4), blurRadius: blur * 0.5),
    ];

/// Panel: frosted glass, light frost or embossed, depending on the selected style.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.radius = 22, this.tint, this.blur = true});
  final Widget child;
  /// false = same translucent look without the live blur of what is behind (much cheaper while scrolling).
  final bool blur;
  final EdgeInsets padding;
  final double radius;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    StyleScope.watch(context);
    final s = P.s;
    if (s.soft) {
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          color: tint == null ? s.panelBase : Color.alphaBlend(tint!.withValues(alpha: 0.12), s.panelBase),
          borderRadius: BorderRadius.circular(radius),
          boxShadow: softShadows(d: 8, blur: 18),
        ),
        child: child,
      );
    }
    final base = tint ?? s.panelBase;
    if (!blur || !s.blur) {
      return Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [base.withValues(alpha: (s.panelTop + 0.05).clamp(0.0, 1.0)), base.withValues(alpha: (s.panelBottom + 0.05).clamp(0.0, 1.0))],
          ),
          border: Border.all(color: s.panelBorder),
        ),
        child: child,
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [base.withValues(alpha: s.panelTop), base.withValues(alpha: s.panelBottom)],
            ),
            border: Border.all(color: s.panelBorder),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Round glass button with an optional caption.
class GlassButton extends StatefulWidget {
  const GlassButton({
    super.key,
    this.icon,
    this.label,
    this.caption,
    required this.onTap,
    this.color,
    this.size = 64,
    this.active = false,
    this.tooltip,
  });
  final IconData? icon;
  final String? label; // big text inside (dial pad digit)
  final String? caption; // small text under the label
  final VoidCallback? onTap;
  final Color? color;
  final double size;
  final bool active;
  final String? tooltip;

  @override
  State<GlassButton> createState() => _GlassButtonState();
}

class _GlassButtonState extends State<GlassButton> {
  bool _hover = false, _down = false;

  @override
  Widget build(BuildContext context) {
    StyleScope.watch(context);
    final s = P.s;
    final c = widget.color;
    final enabled = widget.onTap != null;
    final fg = c != null ? Colors.white : s.text;

    Color fill;
    Border? border;
    List<BoxShadow>? shadow;
    if (s.soft) {
      fill = c != null
          ? c.withValues(alpha: _down ? 0.85 : 1)
          : (widget.active ? Color.alphaBlend(s.accent.withValues(alpha: 0.2), s.keyFill) : s.keyFill);
      shadow = _down ? softShadows(d: 2, blur: 5) : softShadows(d: _hover ? 7 : 5, blur: 11);
      border = widget.active ? Border.all(color: s.accent, width: 1.5) : null;
    } else {
      final a = widget.active ? 0.34 : (_down ? 0.28 : (_hover ? 0.2 : (c != null ? 0.3 : 0)));
      fill = c != null ? c.withValues(alpha: a + (s.dark ? 0 : 0.2)) : (widget.active ? s.accent.withValues(alpha: 0.28) : s.keyFill);
      if (c == null && (_hover || _down)) fill = Color.alphaBlend(s.ink.withValues(alpha: _down ? 0.14 : 0.07), fill);
      border = Border.all(color: (c ?? s.ink).withValues(alpha: widget.active ? 0.8 : 0.22));
    }

    Widget disc = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: fill, border: border, boxShadow: shadow),
      alignment: Alignment.center,
      child: widget.icon != null
          ? Icon(widget.icon, size: widget.size * 0.4, color: fg)
          : Column(mainAxisSize: MainAxisSize.min, children: [
              Text(widget.label ?? '',
                  style: TextStyle(fontSize: widget.size * 0.36, fontWeight: FontWeight.w500, height: 1, color: fg)),
              if (widget.caption != null)
                Text(widget.caption!, style: TextStyle(fontSize: widget.size * 0.14, letterSpacing: 1.2, color: s.muted)),
            ]),
    );
    if (!s.soft && s.blur) {
      disc = ClipOval(child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: disc));
    }

    final w = MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _down = false;
      }),
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapUp: (_) => setState(() => _down = false),
        onTapCancel: () => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.95 : 1,
          duration: const Duration(milliseconds: 90),
          child: Opacity(opacity: enabled ? 1 : 0.4, child: disc),
        ),
      ),
    );
    return widget.tooltip == null ? w : Tooltip(message: widget.tooltip!, child: w);
  }
}

Color regColor(RegState s) => switch (s) {
      RegState.ok => P.good,
      RegState.registering => P.warn,
      RegState.failed => P.bad,
      RegState.off => P.faint,
    };

String regLabel(RegState s) => switch (s) {
      RegState.ok => 'Registered',
      RegState.registering => 'Registering…',
      RegState.failed => 'Failed',
      RegState.off => 'Offline',
    };

String fmtDuration(int s) {
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, x = s % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(x)}' : '${two(m)}:${two(x)}';
}
