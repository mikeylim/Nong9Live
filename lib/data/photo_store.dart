import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Player photos. On phones they live in the app documents `photos` folder;
/// on the web (no file system) they're kept in memory and re-filled from the
/// cloud. Players store only the file name, because absolute app paths can
/// change between app updates on iOS.
class PhotoStore {
  static Directory? _dir;
  static final Map<String, Uint8List> _memory = {};

  /// Bumped whenever a photo is added or removed, so avatars can rebuild
  /// (e.g. when a photo arrives from the cloud).
  static final ValueNotifier<int> changes = ValueNotifier(0);

  static Future<void> init() async {
    if (kIsWeb) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/photos');
      await dir.create(recursive: true);
      _dir = dir;
    } catch (e) {
      debugPrint('photo dir: $e');
    }
  }

  /// For tests.
  static void useDirectory(Directory dir) => _dir = dir;

  static File? _file(String name) {
    if (kIsWeb || _dir == null) return null;
    final f = File('${_dir!.path}/$name');
    return f.existsSync() ? f : null;
  }

  static bool has(String? name) => name != null && (_memory.containsKey(name) || _file(name) != null);

  /// Image for [name], or null if this device doesn't have it (yet).
  static ImageProvider? imageFor(String? name) {
    if (name == null) return null;
    final bytes = _memory[name];
    if (bytes != null) return MemoryImage(bytes);
    final f = _file(name);
    return f == null ? null : FileImage(f);
  }

  static Future<String?> pick(ImageSource source, String playerId) async {
    final picked = await ImagePicker().pickImage(
      source: source,
      maxWidth: 720,
      maxHeight: 720,
      imageQuality: 85,
      preferredCameraDevice: CameraDevice.front,
    );
    if (picked == null) return null;
    final name = '${playerId}_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await write(name, await picked.readAsBytes());
    return name;
  }

  static Future<void> delete(String? name) async {
    if (name == null) return;
    _memory.remove(name);
    final f = _file(name);
    if (f != null) {
      try {
        await f.delete();
      } catch (_) {}
    }
    changes.value++;
  }

  static Future<Uint8List?> read(String? name) async {
    if (name == null) return null;
    return _memory[name] ?? await _file(name)?.readAsBytes();
  }

  static Future<void> write(String name, List<int> bytes) async {
    final data = Uint8List.fromList(bytes);
    if (kIsWeb || _dir == null) {
      _memory[name] = data;
    } else {
      await File('${_dir!.path}/$name').writeAsBytes(data, flush: true);
    }
    changes.value++;
  }
}
