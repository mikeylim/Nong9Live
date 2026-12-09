import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

import 'app.dart';
import 'cloud/cloud_service.dart';
import 'cloud/session.dart';
import 'data/photo_store.dart';
import 'services/sound_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter('nong9live');
  await PhotoStore.init();
  // Without Firebase configured this falls back to phone-only mode.
  final cloud = await CloudService.init();
  final session = Session(cloud);
  await session.start();
  final sound = SoundService();
  unawaited(sound.init());
  runApp(Nong9Root(session: session, sound: sound));
}
