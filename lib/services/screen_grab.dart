import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Pictures of what the app itself is showing (a playing video included). Android only: a browser keeps the YouTube
/// player's picture to itself.
class ScreenGrab {
  static const _channel = MethodChannel('nong9live/screen');

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// A JPEG of [area] (in the app's own units), or null if it can't be read.
  static Future<Uint8List?> grab(Rect area, double pixelRatio) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('grab', {
        'left': (area.left * pixelRatio).round(),
        'top': (area.top * pixelRatio).round(),
        'right': (area.right * pixelRatio).round(),
        'bottom': (area.bottom * pixelRatio).round(),
      });
    } on PlatformException {
      return null;
    }
  }
}
