import 'dart:math';

import '../models/game.dart';
import '../models/game_event.dart';
import '../models/player.dart';
import 'basket_log.dart';
import 'youtube.dart';

/// One line of a pasted list: the basket it means, or why it can't be read.
class ListedBasket {
  ListedBasket(this.line, {this.basket, this.problem, this.alreadyIn = false});
  final String line;
  final BasketEdit? basket;
  final String? problem;

  /// The game has this basket already, e.g. the list was pasted twice.
  final bool alreadyIn;
}

/// A list of baskets as people write them down, one per line:
///
///     0:35 Taehan 2 (Dohyun)     time, scorer, points, (assist)
///     4:34 Youngbin 3
///
/// Lines that don't start with a time (a title, the line-ups...) are skipped,
/// except for a YouTube link and a "Game 3" that isn't this game.
class BasketList {
  BasketList(this.lines, {this.videoUrl, this.warnings = const []});
  final List<ListedBasket> lines;
  final String? videoUrl;
  final List<String> warnings;

  List<BasketEdit> get baskets => [
    for (final l in lines)
      if (l.basket != null && !l.alreadyIn) l.basket!,
  ];
  bool get hasProblems => lines.any((l) => l.problem != null);

  static final _timed = RegExp(r'^\s*[-•*]?\s*(\d{1,2}(?::\d{2}){1,2})(?=\s|$)\s*(.*)$');
  static final _play = RegExp(
    r'^(.+?)\s+([123]|ft)\s*(?:pts?|points?|점)?\s*(?:[(\[]\s*(.*?)\s*[)\]])?\s*$',
    caseSensitive: false,
  );

  factory BasketList.parse(
    String text, {
    required Game game,
    required List<Player> players,
    List<BasketEdit> existing = const [],
  }) {
    // Korean keyboards can type full-width punctuation.
    final clean = text.replaceAll('：', ':').replaceAll('（', '(').replaceAll('）', ')');
    final names = _Names(game, players);
    final lines = <ListedBasket>[];
    final warnings = <String>[];
    String? url;
    for (final raw in clean.split('\n')) {
      final line = raw.trim();
      final timed = _timed.firstMatch(line);
      if (timed != null) {
        lines.add(_read(line, timed.group(1)!, timed.group(2)!, game, names, existing));
        continue;
      }
      for (final word in line.split(RegExp(r'\s+'))) {
        if (word.contains('youtu') && parseYoutubeId(word) != null) url ??= word;
      }
      final number = RegExp(r'\bgame\s*#?(\d+)\b', caseSensitive: false).firstMatch(line)?.group(1);
      if (number != null && int.parse(number) != game.number) {
        warnings.add('This list says Game $number, but this is ${game.title}.');
      }
    }
    if (url != null && game.videos.isNotEmpty && game.videos.every((v) => v.videoId != parseYoutubeId(url!))) {
      warnings.add("The link in this list isn't this game's video.");
    }
    return BasketList(lines, videoUrl: url, warnings: warnings);
  }

  static ListedBasket _read(
    String line,
    String time,
    String rest,
    Game game,
    _Names names,
    List<BasketEdit> existing,
  ) {
    ListedBasket no(String why) => ListedBasket(line, problem: why);
    final sec = parseVideoTime(time);
    if (sec == null) return no("$time isn't a time.");
    final play = _play.firstMatch(rest);
    if (play == null) return no('Write it like "$time Name 2 (Assist)".');
    final digit = play.group(2)!.toLowerCase();
    final type = digit == 'ft'
        ? EventType.ftMade
        : [
            EventType.insideMade,
            EventType.outsideMade,
            EventType.ftMade,
          ].where((t) => game.rules.pointsFor(t) == int.parse(digit)).firstOrNull;
    if (type == null) return no("A $digit isn't possible with ${game.rules.scoring.short}.");

    final (scorer, why) = names.find(play.group(1)!);
    if (scorer == null) return no(why!);
    final team = game.teamIndexOf(scorer.id)!;
    Player? passer;
    final assist = play.group(3) ?? '';
    if (assist.isNotEmpty) {
      final (p, why) = names.find(assist);
      if (p == null) return no(why!);
      if (p.id == scorer.id) return no("${p.name} can't assist their own basket.");
      if (game.teamIndexOf(p.id) != team) return no('${p.name} is on the other team, so not the assist.');
      passer = p;
    }
    return ListedBasket(
      line,
      basket: BasketEdit(team: team, type: type, playerId: scorer.id, assistId: passer?.id, sec: sec.toDouble()),
      alreadyIn: existing.any((b) => b.sec?.floor() == sec && b.playerId == scorer.id),
    );
  }
}

/// Finds players by name or nickname, whatever the capitals and spaces.
class _Names {
  _Names(this.game, this.players);
  final Game game;
  final List<Player> players;

  static String _key(String s) => s.toLowerCase().replaceAll(RegExp(r'[\s._-]+'), '');
  static List<String> _keysOf(Player p) => [_key(p.name), if (p.nickname?.isNotEmpty ?? false) _key(p.nickname!)];

  /// The player, or why there isn't one to use.
  (Player?, String?) find(String name) {
    final want = _key(name);
    final hits = players.where((p) => _keysOf(p).contains(want)).toList();
    final playing = hits.where((p) => game.teamIndexOf(p.id) != null).toList();
    if (playing.length == 1) return (playing.single, null);
    if (playing.length > 1) return (null, 'More than one player here is called $name.');
    if (hits.isNotEmpty) return (null, "${hits.first.name} isn't in this game's line-ups.");
    final close = players.where((p) => _keysOf(p).any((k) => _distance(k, want) <= (want.length > 4 ? 2 : 1)));
    final guess = close.where((p) => game.teamIndexOf(p.id) != null).firstOrNull ?? close.firstOrNull;
    return (null, 'No player called $name.${guess == null ? '' : ' Did you mean ${guess.name}?'}');
  }

  /// Letters to add, drop or change to get from [a] to [b].
  static int _distance(String a, String b) {
    var row = List.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final next = [i];
      for (var j = 1; j <= b.length; j++) {
        next.add([row[j] + 1, next[j - 1] + 1, row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)].reduce(min));
      }
      row = next;
    }
    return row.last;
  }
}
