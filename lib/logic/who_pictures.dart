import 'package:flutter/foundation.dart';

import '../models/ai_draft.dart';

/// A picture of the video at [moment], or null if it couldn't be taken.
typedef TakePicture = Future<Uint8List?> Function(DraftMoment moment);

/// The pictures behind "Who's who": what each of the AI's codes looks like at the moments it picked. They're taken
/// one by one while the video plays, kept until another game is reviewed, and never leave the phone.
class WhoPictures extends ChangeNotifier {
  WhoPictures({required this.gameId, required this.people, required TakePicture take}) : _take = take {
    if (_keptFor != gameId) {
      _kept.clear();
      _keptFor = gameId;
    }
  }

  static final _kept = <String, Uint8List>{};
  static String? _keptFor;

  final String gameId;
  final List<DraftPerson> people;
  final TakePicture _take;
  final _failed = <String>{};
  int _run = 0;

  /// Being taken right now.
  DraftMoment? current;
  int done = 0, total = 0;
  bool get running => current != null;

  /// Stopped before it was done.
  bool stopped = false;

  static String _key(DraftMoment m) => '${m.sec}|${m.box.join(',')}';

  Uint8List? of(DraftMoment m) => _kept[_key(m)];

  /// The (at most two) moments shown for [p]: the AI's best one and the one furthest from it in the game, so two
  /// people under one code (a sub) show up as two different people.
  static List<DraftMoment> shown(DraftPerson p) {
    if (p.moments.length < 2) return p.moments;
    final first = p.moments.first;
    final other = p.moments.skip(1).reduce((a, b) => (b.sec - first.sec).abs() > (a.sec - first.sec).abs() ? b : a);
    return [first, other];
  }

  /// Everyone's first picture, then everyone's second one.
  List<DraftMoment> get _missing => [
    for (var i = 0; i < 2; i++)
      for (final p in people)
        for (final m in shown(p).skip(i).take(1))
          if (of(m) == null && !_failed.contains(_key(m))) m,
  ];

  bool get complete => _missing.isEmpty;

  /// Takes the pictures that are still missing.
  Future<void> start() async {
    final run = ++_run;
    final todo = _missing;
    stopped = false;
    done = 0;
    total = todo.length;
    for (final m in todo) {
      current = m;
      notifyListeners();
      final picture = await _take(m);
      if (run != _run) return; // stopped, or started again
      picture == null ? _failed.add(_key(m)) : _kept[_key(m)] = picture;
      done++;
    }
    current = null;
    notifyListeners();
  }

  void stop() {
    if (!running) return;
    _run++;
    stopped = true;
    current = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _run++;
    super.dispose();
  }
}
