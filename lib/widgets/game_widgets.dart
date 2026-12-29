import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/app_store.dart';
import '../logic/stats.dart';
import '../models/game.dart';
import '../models/player.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// Compact card showing a game's two teams and score.
class GameScoreCard extends StatelessWidget {
  const GameScoreCard({super.key, required this.box, required this.store, this.onTap});
  final BoxScore box;
  final AppStore store;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final g = box.game;
    final cs = Theme.of(context).colorScheme;
    final mvp = store.player(box.mvpId);
    final mvpLine = mvp == null ? null : box.lineFor(mvp.id);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            children: [
              Row(
                children: [
                  Text(
                    g.title.toUpperCase(),
                    style: TextStyle(
                      fontFamily: displayFont,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      letterSpacing: 1,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(g.rules.summary, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                  const Spacer(),
                  if (g.videos.isNotEmpty) ...[
                    const Icon(Icons.smart_display_rounded, color: Color(0xFFFF0033), size: 20),
                    const SizedBox(width: 6),
                  ],
                  if (g.isLive && !g.isFixing)
                    const LivePill()
                  else if (g.isDraft)
                    Pill(g.draftLabel, color: AppColors.orange)
                  else
                    Pill('FINAL', color: cs.onSurfaceVariant),
                ],
              ),
              const SizedBox(height: 10),
              for (var t = 0; t < 2; t++) _teamRow(context, t),
              if (mvp != null && mvpLine != null && g.isFinished) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.star_rounded, color: AppColors.gold, size: 18),
                    const SizedBox(width: 4),
                    Text('MVP ', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: cs.onSurfaceVariant)),
                    Expanded(
                      child: Text(
                        '${mvp.displayName} · ${mvpLine.pts} PTS · ${mvpLine.ast} AST'
                        '${mvpLine.hasExtras ? ' · ${mvpLine.reb} REB' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _teamRow(BuildContext context, int t) {
    final g = box.game;
    final team = g.teams[t];
    final cs = Theme.of(context).colorScheme;
    final won = box.winner == t;
    final lost = box.winner != null && box.winner != t;
    final players = team.playerIds.map(store.player).whereType<Player>().toList();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          TeamSwatch(color: team.color, size: 16),
          const SizedBox(width: 10),
          // The name takes the spare room, so the bubbles, trophy and score sit in the same place on both rows.
          Expanded(
            child: Text(
              team.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 17,
                fontWeight: won ? FontWeight.w800 : FontWeight.w600,
                color: lost ? cs.onSurfaceVariant : cs.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 8),
          AvatarStack(players: players, size: 22, shrinkWrap: true),
          SizedBox(
            width: 28,
            child: won ? const Text('🏆', textAlign: TextAlign.center, style: TextStyle(fontSize: 16)) : null,
          ),
          SizedBox(
            width: 40,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                '${box.scores[t]}',
                style: scoreStyle(30, color: lost ? cs.onSurfaceVariant : cs.onSurface),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AvatarStack extends StatelessWidget {
  const AvatarStack({super.key, required this.players, this.size = 26, this.max = 6, this.shrinkWrap = false});
  final List<Player> players;
  final double size;
  final int max;

  /// Only as wide as the bubbles (for a row that isn't giving it all the room left).
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    final shown = players.take(max).toList();
    final extra = players.length - shown.length;
    final bg = Theme.of(context).colorScheme.surfaceContainer;
    final width = shown.isEmpty ? 0.0 : (shown.length - 1) * size * 0.78 + size + (extra > 0 ? 8 + 26 : 0);
    return SizedBox(
      width: shrinkWrap ? width : null,
      height: size + 4,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * size * 0.78,
              child: PlayerAvatar(player: shown[i], size: size, ring: bg),
            ),
          if (extra > 0)
            Positioned(
              left: (shown.length - 1) * size * 0.78 + size + 8,
              top: size * 0.18,
              child: Text('+$extra', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }
}

/// Baskets only, or every play. Both choices are always in sight, with the current one lit.
class PlayFilter extends StatelessWidget {
  const PlayFilter({super.key, required this.all, required this.onChanged});
  final bool all;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SegmentedButton<bool>(
    style: const ButtonStyle(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
    segments: const [
      ButtonSegment(value: false, label: Text('Scoring only')),
      ButtonSegment(value: true, label: Text('All plays')),
    ],
    selected: {all},
    onSelectionChanged: (v) => onChanged(v.first),
  );
}

/// Box score for one team with a frozen name column.
///
/// Only what the crew writes down for every game. Misses, free throws,
/// turnovers and fouls aren't, so their columns would read 100% or 0.
class BoxScoreTable extends StatelessWidget {
  const BoxScoreTable({super.key, required this.box, required this.team, required this.store, this.onPlayerTap});
  final BoxScore box;
  final int team;
  final AppStore store;
  final void Function(Player)? onPlayerTap;

  static const _rowH = 46.0;
  static const _headH = 34.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final side = box.game.teams[team];
    final scoring = box.game.rules.scoring;
    final entries = box.players[team].entries.toList()
      ..sort((a, b) => b.value.pts.compareTo(a.value.pts));
    final totals = box.teamTotals[team];
    final extras = box.extras;

    // Narrower with all six, so they fit across a phone without sliding.
    final minNameW = extras ? 124.0 : 138.0;
    final cols = <(String, double, String Function(StatLine))>[
      ('PTS', extras ? 42 : 44, (l) => '${l.pts}'),
      ('AST', extras ? 36 : 42, (l) => '${l.ast}'),
      (scoring == ScoringMode.standard ? '3PM' : 'LONG', extras ? 42 : 50, (l) => '${l.outM}'),
      if (extras) ...[
        ('REB', 36, (l) => '${l.reb}'),
        ('STL', 36, (l) => '${l.stl}'),
        ('BLK', 36, (l) => '${l.blk}'),
      ],
    ];
    final colsW = cols.fold<double>(8, (w, c) => w + c.$2);

    TextStyle head = TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: cs.onSurfaceVariant);
    Widget cell(String text, double w, {bool bold = false, Color? color}) => SizedBox(
          width: w,
          height: _rowH,
          child: Center(
            child: Text(
              text,
              style: TextStyle(
                fontFamily: displayFont,
                fontSize: 17,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        );

    final isMvp = box.mvpId;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: side.color.withValues(alpha: 0.9),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Text(
                  side.name.toUpperCase(),
                  style: TextStyle(
                    fontFamily: displayFont,
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                    letterSpacing: 1,
                    color: side.onColor,
                  ),
                ),
                const Spacer(),
                Text('${box.scores[team]}', style: scoreStyle(22, color: side.onColor)),
              ],
            ),
          ),
          LayoutBuilder(
            builder: (context, size) => Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  // Names get the room the columns leave.
                  width: max(minNameW, size.maxWidth - colsW),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: _headH,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 14),
                          child: Align(alignment: Alignment.centerLeft, child: Text('PLAYER', style: head)),
                        ),
                      ),
                      for (final e in entries)
                        InkWell(
                          onTap: store.player(e.key) == null || onPlayerTap == null
                              ? null
                              : () => onPlayerTap!(store.player(e.key)!),
                          child: SizedBox(
                            height: _rowH,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 12),
                              child: Row(
                                children: [
                                  PlayerAvatar(player: store.player(e.key), size: 26),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      store.player(e.key)?.displayName ?? 'Unknown',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                    ),
                                  ),
                                  if (isMvp == e.key)
                                    const Padding(
                                      padding: EdgeInsets.only(left: 2, right: 4),
                                      child: Icon(Icons.star_rounded, color: AppColors.gold, size: 16),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      Container(
                        height: _rowH,
                        decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
                        padding: const EdgeInsets.only(left: 14),
                        alignment: Alignment.centerLeft,
                        child: Text('TEAM', style: head.copyWith(color: cs.onSurface)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: _headH,
                          child: Row(
                            children: [
                              for (final c in cols) SizedBox(width: c.$2, child: Center(child: Text(c.$1, style: head))),
                              const SizedBox(width: 8),
                            ],
                          ),
                        ),
                        for (final e in entries)
                          Row(
                            children: [
                              for (var i = 0; i < cols.length; i++)
                                cell(cols[i].$3(e.value), cols[i].$2, bold: i == 0, color: i == 0 ? AppColors.orange : null),
                            ],
                          ),
                        Container(
                          decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
                          child: Row(
                            children: [
                              for (var i = 0; i < cols.length; i++) cell(cols[i].$3(totals), cols[i].$2, bold: true),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks for a game number, e.g. to match the "Game 3" in the video's title.
/// For an existing game ([gameId] set) a number that's already taken swaps
/// with that game; a new game can't take one.
Future<int?> askGameNumber(
  BuildContext context, {
  required AppStore store,
  required String dayId,
  required int current,
  String? gameId,
}) =>
    showDialog<int>(
      context: context,
      builder: (_) => _GameNumberDialog(store: store, dayId: dayId, current: current, gameId: gameId),
    );

class _GameNumberDialog extends StatefulWidget {
  const _GameNumberDialog({required this.store, required this.dayId, required this.current, this.gameId});
  final AppStore store;
  final String dayId;
  final int current;
  final String? gameId;

  @override
  State<_GameNumberDialog> createState() => _GameNumberDialogState();
}

class _GameNumberDialogState extends State<_GameNumberDialog> {
  late final _c = TextEditingController(text: '${widget.current}');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _c.text.trim();
    final parsed = int.tryParse(text);
    final n = parsed != null && parsed >= 1 && parsed <= 99 ? parsed : null;
    final taken = n == null || n == widget.current
        ? null
        : widget.store.gameNumbered(widget.dayId, n, exceptId: widget.gameId);
    final isNew = widget.gameId == null;
    String? error;
    String? help;
    if (text.isNotEmpty && n == null) {
      error = 'Pick a number from 1 to 99';
    } else if (taken != null) {
      if (isNew) {
        error = 'Game $n is already on this run';
      } else {
        help = 'Game $n is already on this run. The two games will swap numbers.';
      }
    }
    final ok = n != null && !(isNew && taken != null);
    void save() {
      if (ok) Navigator.pop(context, n);
    }

    return AlertDialog(
      title: const Text('Game number'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "Use the same number as the game's video.",
            style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _c,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
            decoration: InputDecoration(
              prefixText: 'Game ',
              errorText: error,
              errorMaxLines: 2,
              helperText: help,
              helperMaxLines: 3,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => save(),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: ok ? save : null, child: const Text('Save')),
      ],
    );
  }
}

/// Changes [g]'s number from its menu and says what happened.
Future<void> changeGameNumber(BuildContext context, AppStore store, Game g) async {
  final n = await askGameNumber(context, store: store, dayId: g.gameDayId, current: g.number, gameId: g.id);
  if (n == null || n == g.number) return;
  final other = store.renumberGame(g, n);
  if (context.mounted) {
    toast(context, other == null ? 'Now Game $n' : 'Now Game $n · the old Game $n is now Game ${other.number}');
  }
}
