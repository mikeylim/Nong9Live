import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// A check-in photo ready to upload: the photo itself and a small thumbnail.
typedef PreparedPhoto = ({Uint8List full, Uint8List thumb});

/// Turns a camera photo into an upload-sized JPEG plus a thumbnail.
///
/// Both are re-encoded from pixels, so nothing hidden in the original file
/// survives (GPS location, phone model, time). Photos the phone saved
/// sideways with an "upright" flag are rotated first, so they still look
/// right without that flag.
Future<PreparedPhoto> prepareCheckinPhoto(Uint8List bytes) => compute(_prepare, bytes);

const fullMaxSide = 1280;
const thumbMaxSide = 160;

PreparedPhoto _prepare(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException("That file isn't a photo we can read.");
  final upright = img.bakeOrientation(decoded);
  Uint8List encode(int maxSide, int quality) {
    final scaled = _fit(upright, maxSide);
    scaled.exif = img.ExifData(); // drop every tag
    return img.encodeJpg(scaled, quality: quality);
  }

  return (full: encode(fullMaxSide, 82), thumb: encode(thumbMaxSide, 70));
}

img.Image _fit(img.Image im, int maxSide) {
  if (im.width <= maxSide && im.height <= maxSide) return img.Image.from(im);
  return im.width >= im.height
      ? img.copyResize(im, width: maxSide, interpolation: img.Interpolation.average)
      : img.copyResize(im, height: maxSide, interpolation: img.Interpolation.average);
}
