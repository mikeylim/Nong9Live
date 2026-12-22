import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nong9live/data/photo_store.dart';
import 'package:nong9live/models/player.dart';
import 'package:nong9live/widgets/common.dart';

void main() {
  const blue = Color(0xFF3B82F6);

  testWidgets("a photo keeps the player's color around it, at the same size as before", (tester) async {
    final jpg = img.encodeJpg(img.Image(width: 40, height: 60)..clear(img.ColorRgb8(20, 20, 20)));
    await tester.runAsync(() => PhotoStore.write('a.jpg', jpg));
    addTearDown(() => PhotoStore.delete('a.jpg'));
    final p = Player(id: 'a', name: 'Ann', colorValue: blue.toARGB32())..photoPath = 'a.jpg';
    for (final size in [18.0, 22.0, 38.0, 108.0]) {
      await tester.pumpWidget(
        MaterialApp(home: Center(child: PlayerAvatar(key: ValueKey(size), player: p, size: size))),
      );
      expect(tester.getSize(find.byType(PlayerAvatar)), Size.square(size));
      final band = tester.widget<Container>(
        find.descendant(of: find.byType(PlayerAvatar), matching: find.byType(Container)),
      );
      expect((band.decoration! as BoxDecoration).color, blue);
      final photo = tester.getSize(find.byType(Image));
      expect(photo, Size.square(size - 2 * PlayerAvatar.photoBand(size)));
      expect(size - photo.width, greaterThanOrEqualTo(5), reason: 'wide enough to see at $size');
    }
  });
}
