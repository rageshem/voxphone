import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

/// A video surface drawn by the Android side (see VideoSupport.kt): [kind] is 'remote' (the other person) or
/// 'local' (the own camera). Hybrid composition is used because a plain Android view would stay black.
class NativeVideoView extends StatelessWidget {
  const NativeVideoView({super.key, required this.kind});
  final String kind;

  static const String _type = 'voxphone/video';

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.android) return const ColoredBox(color: Colors.black);
    return PlatformViewLink(
      viewType: _type,
      surfaceFactory: (context, controller) => AndroidViewSurface(
        controller: controller as AndroidViewController,
        gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
        hitTestBehavior: PlatformViewHitTestBehavior.transparent,
      ),
      onCreatePlatformView: (params) {
        return PlatformViewsService.initExpensiveAndroidView(
          id: params.id,
          viewType: _type,
          layoutDirection: TextDirection.ltr,
          creationParams: <String, dynamic>{'kind': kind},
          creationParamsCodec: const StandardMessageCodec(),
          onFocus: () => params.onFocusChanged(true),
        )
          ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
          ..create();
      },
    );
  }
}
