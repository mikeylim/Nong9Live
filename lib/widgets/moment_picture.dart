import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../logic/youtube.dart';
import '../models/ai_draft.dart';
import '../theme/app_theme.dart';

/// The part of a video picture around the player the AI means, with their box drawn in. A good deal wider than the
/// box: the camera moves, so the player is often beside it.
class MomentPicture extends StatelessWidget {
  const MomentPicture({super.key, required this.moment, this.picture, this.taking = false, this.onTap});
  final DraftMoment moment;

  /// The whole video frame; null while there isn't one.
  final Uint8List? picture;
  final bool taking;
  final VoidCallback? onTap;

  static const ratio = 4 / 3;
  static const _videoRatio = 16 / 9;

  /// The part to show, in shares of the frame: the box with room around it, kept inside the frame.
  static Rect cropOf(DraftMoment m) {
    final box = m.rect;
    final h = (box.height * 1.3).clamp(0.5, 1.0);
    final w = h * ratio / _videoRatio;
    final left = (box.center.dx - w / 2).clamp(0.0, 1 - w);
    final top = (box.center.dy - h / 2).clamp(0.0, 1 - h);
    return Rect.fromLTWH(left, top, w, h);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final crop = cropOf(moment);
    return Semantics(
      button: onTap != null,
      label: 'Picture at ${formatVideoTime(moment.sec.floor())}',
      child: GestureDetector(
        onTap: onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            color: cs.surfaceContainerHighest,
            child: AspectRatio(
              aspectRatio: ratio,
              child: LayoutBuilder(
                builder: (context, c) => Stack(
                  children: [
                    if (picture case final bytes?)
                      Positioned(
                        left: -crop.left / crop.width * c.maxWidth,
                        top: -crop.top / crop.height * c.maxHeight,
                        width: c.maxWidth / crop.width,
                        height: c.maxHeight / crop.height,
                        child: FramedPicture(picture: bytes, moment: moment),
                      )
                    else
                      Center(
                        child: taking
                            ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                            : Icon(Icons.photo_camera_rounded, color: cs.onSurfaceVariant),
                      ),
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          child: Text(
                            formatVideoTime(moment.sec.floor()),
                            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A whole video frame with the player's box drawn in.
class FramedPicture extends StatelessWidget {
  const FramedPicture({super.key, required this.picture, required this.moment});
  final Uint8List picture;
  final DraftMoment moment;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final box = moment.rect;
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.memory(picture, fit: BoxFit.fill, gaplessPlayback: true),
          Positioned(
            left: box.left * c.maxWidth,
            top: box.top * c.maxHeight,
            width: box.width * c.maxWidth,
            height: box.height * c.maxHeight,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.orange, width: 2),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ],
      );
    },
  );
}
