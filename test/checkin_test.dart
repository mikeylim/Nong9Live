import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:nong9live/cloud/checkins.dart';
import 'package:nong9live/data/app_store.dart';
import 'package:nong9live/logic/photo_prep.dart';
import 'package:nong9live/screens/runs/checkin_screen.dart';
import 'package:provider/provider.dart';

import 'helpers.dart';

/// In-memory stand-in for the Firestore check-in collections.
class FakeCheckins implements CheckinBackend {
  final docs = <String, (CheckinPhoto, Uint8List)>{};
  final _changed = StreamController<void>.broadcast();

  List<CheckinPhoto> _day(String id) => [
        for (final d in docs.values)
          if (d.$1.gameDayId == id) d.$1,
      ];

  @override
  Stream<List<CheckinPhoto>> watchDay(String gameDayId) async* {
    yield _day(gameDayId);
    await for (final _ in _changed.stream) {
      yield _day(gameDayId);
    }
  }

  @override
  void put(CheckinPhoto photo, Uint8List full) {
    docs[photo.id] = (photo, full);
    _changed.add(null);
  }

  @override
  Future<Uint8List?> full(String id) async => docs[id]?.$2;

  @override
  Future<void> delete(String id) async {
    docs.remove(id);
    _changed.add(null);
  }

  @override
  Future<List<String>> idsTakenBefore(DateTime cutoff) async => [
        for (final d in docs.values)
          if (d.$1.takenAt.isBefore(cutoff)) d.$1.id,
      ];
}

/// A 400x200 JPEG that a phone saved sideways (orientation 6) with its model
/// name in the hidden data.
Uint8List phonePhoto() {
  final im = img.Image(width: 400, height: 200);
  img.fill(im, color: img.ColorRgb8(200, 30, 30));
  im.exif.imageIfd.orientation = 6;
  im.exif.imageIfd['Make'] = img.IfdValueAscii('TestPhone');
  return img.encodeJpg(im);
}

void main() {
  test('photos are turned upright, shrunk, and stripped of hidden data', () async {
    final original = img.decodeJpg(phonePhoto())!;
    expect(original.exif.imageIfd['Make'], isNotNull); // the test photo really has it

    final out = await prepareCheckinPhoto(phonePhoto());
    final full = img.decodeJpg(out.full)!;
    final thumb = img.decodeJpg(out.thumb)!;
    expect((full.width, full.height), (200, 400)); // rotated upright
    expect(full.exif.imageIfd['Make'], isNull);
    expect(full.exif.imageIfd.orientation, isNull);
    expect(thumb.height, thumbMaxSide);
    expect(thumb.width, thumbMaxSide ~/ 2);
  });

  test('photos older than 30 days are cleaned up', () async {
    final backend = FakeCheckins();
    final service = CheckinService(backend);
    final now = DateTime.utc(2026, 12, 15);
    await service.add(
      gameDayId: 'd1',
      playerId: 'old',
      view: CheckinView.front,
      photo: phonePhoto(),
      now: now.subtract(const Duration(days: 31)),
    );
    await service.add(gameDayId: 'd2', playerId: 'new', view: CheckinView.front, photo: phonePhoto(), now: now);
    expect(await service.cleanUp(now: now), 1);
    expect(backend.docs.keys, ['d2_new_front']);
  });

  testWidgets('scorekeeper takes front and back photos for each player', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    late AppStore store;
    late String dayId;
    await tester.runAsync(() async {
      store = await freshStore();
      final jay = addPlayer(store, 'Jay');
      final danny = addPlayer(store, 'Danny');
      dayId = store.createGameDay(date: DateTime(2026, 12, 15), attendeeIds: [jay.id, danny.id]).id;
    });
    final backend = FakeCheckins();
    final sources = <ImageSource>[];
    await tester.pumpWidget(
      ChangeNotifierProvider<AppStore>.value(
        value: store,
        child: MaterialApp(
          home: CheckinScreen(
            dayId: dayId,
            service: CheckinService(backend),
            photoSource: (source) async {
              sources.add(source);
              return phonePhoto();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('0 of 2 players done'), findsOneWidget);

    Future<void> tapSlot(String label, {bool long = false}) async {
      final slot = find.bySemanticsLabel(label).first;
      long ? await tester.longPress(slot) : await tester.tap(slot);
      // Photo prep runs in a background isolate: give it real time.
      await tester.runAsync(() async {
        final before = backend.docs.length;
        for (var i = 0; i < 100 && backend.docs.length == before; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pump();
      await tester.pump();
    }

    // Danny sorts first: front with the camera, back from the gallery.
    await tapSlot('Front photo, not taken');
    await tapSlot('Back photo, not taken', long: true);
    expect(sources, [ImageSource.camera, ImageSource.gallery]);
    expect(find.text('1 of 2 players done'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('Needs front & back'), findsOneWidget);
    expect(backend.docs.keys, unorderedEquals([endsWith('_front'), endsWith('_back')]));

    // Open Danny's front photo and delete it.
    await tester.tap(find.bySemanticsLabel('Front photo').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Danny · Front'), findsOneWidget);
    await tester.tap(find.text('Delete photo'));
    await tester.pumpAndSettle();
    expect(find.text('0 of 2 players done'), findsOneWidget);
    expect(backend.docs, hasLength(1));
    semantics.dispose();
  });
}
