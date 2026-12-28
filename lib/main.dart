import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'sip/sip_engine.dart';
import 'state/app_scope.dart';
import 'state/app_state.dart';
import 'state/store.dart';
import 'state/window_size.dart';
import 'theme/glass.dart';
import 'ui/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // A screen that fails to draw shows its error text instead of a blank box.
  FlutterError.onError = FlutterError.presentError;
  PlatformDispatcher.instance.onError = (e, st) => true;
  ErrorWidget.builder = (d) => Directionality(
        textDirection: TextDirection.ltr,
        child: ColoredBox(
          color: const Color(0xFF3B1F24),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Text('Display error:\n${d.exceptionAsString()}',
                maxLines: 14,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 11, decoration: TextDecoration.none, fontWeight: FontWeight.normal)),
          ),
        ),
      );

  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent, systemNavigationBarColor: Colors.transparent));

  final store = await Store.open();
  // MOCK=true runs the screens without a SIP engine (look and feel only):
  //   flutter run --dart-define=MOCK=true
  const mock = bool.fromEnvironment('MOCK');
  final SipEngine engine = mock ? MockSipEngine() : NativeSipEngine();
  final state = AppState(engine, store);
  runApp(VoxPhoneApp(state: state));
  state.start();
}

final Map<String, ThemeData> _themeCache = {};
ThemeData _themeFor(VoxStyle s) => _themeCache.putIfAbsent(s.id, () => buildTheme(s));

class VoxPhoneApp extends StatelessWidget {
  const VoxPhoneApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => AppScope(
        state: state,
        child: MaterialApp(
          title: 'Pulse Voxphone',
          debugShowCheckedModeBanner: false,
          theme: _themeFor(state.style),
          builder: (context, child) => StyleScope(
            styleId: state.style.id,
            // The status bar and navigation bar icons must contrast with the chosen style (dark icons on a light style).
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
                statusBarIconBrightness: state.style.dark ? Brightness.light : Brightness.dark,
                systemNavigationBarIconBrightness: state.style.dark ? Brightness.light : Brightness.dark,
              ),
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(WindowPresets.byId(state.sizeId).textScale)),
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
          home: const GlassBackground(child: Shell()),
        ),
      ),
    );
  }
}
