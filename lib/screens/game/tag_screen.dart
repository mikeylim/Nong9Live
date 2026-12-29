import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../../data/app_store.dart';
import '../../logic/format.dart';
import '../../logic/play_text.dart';
import '../../logic/tag_log.dart';
import '../../logic/youtube.dart';
import '../../models/game.dart';
import '../../models/game_event.dart';
import '../../models/player.dart';
import '../../models/video_link.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../review/edit_teams.dart';
import '../video/video_widgets.dart';

/// Tag a finished game's rebounds, steals and blocks: the video keeps playing, and one tap on a player's button puts
/// the play at that moment. Every tap is saved right away; the game counts once it's marked as done.
class TagScreen extends StatefulWidget {
  const TagScreen({
    super.key,
    required this.gameId,
    this.videoLinkId,
    this.startSeconds,
    this.showVideo = true,
    this.videoTime,
  });
  final String gameId;

  /// The video to open and how far into it. Where the last tag was by default.
  final String? videoLinkId;
  final double? startSeconds;

  /// Off in widget tests (the YouTube player needs a real web view), which say what time it is in [videoTime].
  final bool showVideo;
  final double? Function()? videoTime;

  @override
  State<TagScreen> createState() => _TagScreenState();
}

class _TagScreenState extends State<TagScreen> {
  YoutubePlayerController? _yt;
  StreamSubscription<YoutubePlayerValue>? _player;
  bool _playing = false;

  /// The video that's open; tags get their time from it.
  String? _partId;

  static const _speeds = [1.0, 1.25, 1.5, 2.0];

  /// Kept for the next game too.
  static double _speed = 1;

  /// A video starts at normal speed, so [_speed] has to be set again once it plays.
  bool _speedIsSet = false;

  /// Showing what's tagged instead of the players.
  bool _list = false;

  /// What was tagged since the screen opened, for Undo.
  final _undo = <GameEvent>[];

  AppStore get _store => context.read<AppStore>();
  Game? get _game => _store.game(widget.gameId);

  @override
  void initState() {
    super.initState();
    final g = _game;
    if (g == null) return;
    final log = TagLog(_store, g);
    final asked = log.parts.where((v) => v.id == widget.videoLinkId).firstOrNull;
    if (asked != null) {
      _open(asked, at: widget.startSeconds);
    } else if (!g.extrasTagged && log.lastSpot != null) {
      final (v, sec) = log.lastSpot!;
      _open(v, at: sec.toDouble());
    } else if (log.parts.firstOrNull case final v?) {
      _open(v);
    }
  }

  @override
  void dispose() {
    _player?.cancel();
    _yt?.close();
    super.dispose();
  }

  void _open(VideoLink v, {double? at}) {
    _partId = v.id;
    _speedIsSet = false;
    if (!widget.showVideo) return;
    if (_yt case final yt?) {
      yt.cueVideoById(videoId: v.videoId, startSeconds: at);
      return;
    }
    final yt = _yt = YoutubePlayerController.fromVideoId(
      videoId: v.videoId,
      autoPlay: false,
      startSeconds: at,
      params: const YoutubePlayerParams(showFullscreenButton: false, strictRelatedVideos: true),
    );
    _player = yt.listen(_onPlayer);
  }

  void _onPlayer(YoutubePlayerValue value) {
    if (!mounted) return;
    final playing = value.playerState == PlayerState.playing;
    if (playing && !_speedIsSet) {
      _speedIsSet = true;
      if (_speed != 1) _yt!.setPlaybackRate(_speed);
    }
    if (playing != _playing) setState(() => _playing = playing);
  }

  /// Seconds into the video right now. Null if it hasn't been played, or can't load.
  Future<double?> _now() async {
    if (widget.videoTime case final time?) return time();
    try {
      final at = await _yt!.currentTime.timeout(const Duration(seconds: 2));
      return at > 0 ? at : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _tag(TagLog log, Player p, EventType type) async {
    unawaited(HapticFeedback.selectionClick());
    final part = log.parts.where((v) => v.id == _partId).firstOrNull;
    final now = await _now();
    if (!mounted) return;
    if (part == null || now == null) {
      toast(context, 'Play the video first. A tag goes where the video is.');
      return;
    }
    final e = log.add(p.id, type, part: part, sec: now, speed: _speed);
    setState(() => _undo.add(e));
  }

  void _remove(TagLog log, GameEvent e) {
    log.remove(e);
    setState(() => _undo.removeWhere((x) => x.id == e.id));
  }

  Future<void> _skip(double seconds) async {
    final yt = _yt, now = await _now();
    if (yt == null || now == null) return;
    await yt.jumpTo((now + seconds).clamp(0, double.infinity));
  }

  Future<void> _watch(TagLog log, GameEvent e) async {
    final part = log.partOf(e), sec = log.secondsOf(e), yt = _yt;
    if (part == null || sec == null || yt == null) return;
    final from = (sec - 3).clamp(0, 1 << 30).toDouble();
    if (part.id != _partId) {
      setState(() => _partId = part.id);
      _speedIsSet = false;
      await yt.loadVideoById(videoId: part.videoId, startSeconds: from);
      return;
    }
    await yt.jumpTo(from);
    await yt.playVideo();
  }

  void _setSpeed(double s) {
    setState(() => _speed = s);
    _yt?.setPlaybackRate(s);
  }

  Future<void> _done(TagLog log) async {
    unawaited(_yt?.pauseVideo());
    if (log.tags.isEmpty) {
      final ok = await confirm(
        context,
        title: 'Nothing tagged yet',
        message: 'Mark ${log.game.title} as done anyway? Everyone gets 0 rebounds, steals and blocks for it.',
        confirmLabel: 'Mark as done',
      );
      if (!ok || !mounted) return;
    }
    log.setDone(true);
  }

  void _openGame(Game g) => Navigator.pushReplacement(
    context,
    MaterialPageRoute(
      builder: (_) => TagScreen(gameId: g.id, showVideo: widget.showVideo, videoTime: widget.videoTime),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final g = _game;
    if (g == null) return const Scaffold(body: SizedBox.shrink());
    final log = TagLog(store, g);
    final tags = log.tags;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        title: Text('Tag · ${g.title}'),
        actions: [
          TextButton(
            onPressed: () => setState(() => _list = !_list),
            child: Text(_list ? 'Players' : 'Tagged · ${tags.length}'),
          ),
          PopupMenuButton<VoidCallback>(
            onSelected: (go) => go(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: () {
                  _yt?.pauseVideo();
                  editTeamsAndShirts(context, store, g);
                },
                child: const Text('Edit teams & shirts'),
              ),
              if (g.extrasTagged)
                PopupMenuItem(value: () => log.setDone(false), child: const Text('Mark as not done')),
            ],
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, size) {
          // Side by side on a computer. The same widgets either way, so turning a tablet doesn't restart the video.
          final wide = size.maxWidth >= 800 && size.maxWidth > size.maxHeight;
          return Flex(
            direction: wide ? Axis.horizontal : Axis.vertical,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: wide ? size.maxWidth * 0.58 : size.maxWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_yt != null) GameVideoPlayer(controller: _yt!),
                    _controls(log),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 12),
                  children: [
                    if (log.parts.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SegmentedButton<String>(
                          showSelectedIcon: false,
                          segments: [
                            for (final (i, v) in log.parts.indexed)
                              ButtonSegment(value: v.id, label: Text('Part ${i + 1}')),
                          ],
                          selected: {_partId ?? log.parts.first.id},
                          onSelectionChanged: (s) =>
                              setState(() => _open(log.parts.firstWhere((v) => v.id == s.first))),
                        ),
                      ),
                    if (_list)
                      ..._rows(log, tags)
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _side(log, 0)),
                          const SizedBox(width: 8),
                          Expanded(child: _side(log, 1)),
                        ],
                      ),
                    if (!store.settings.trackExtras)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                        child: Text(
                          'The crew can\'t see these yet. To show them, turn on "Rebounds, steals & blocks" in Settings.',
                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
      bottomNavigationBar: _bottom(log),
    );
  }

  Widget _controls(TagLog log) {
    final last = _undo.lastOrNull;
    final sec = last == null ? null : log.secondsOf(last);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back 5 seconds',
            icon: const Icon(Icons.replay_5_rounded),
            onPressed: () => _skip(-5),
          ),
          IconButton.filledTonal(
            tooltip: _playing ? 'Pause' : 'Play',
            icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
            onPressed: () => _playing ? _yt?.pauseVideo() : _yt?.playVideo(),
          ),
          PopupMenuButton<double>(
            tooltip: 'Speed',
            initialValue: _speed,
            onSelected: _setSpeed,
            itemBuilder: (_) => [for (final s in _speeds) PopupMenuItem(value: s, child: Text(_speedLabel(s)))],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              child: Text(_speedLabel(_speed), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
          Expanded(
            child: Text(
              last == null
                  ? ''
                  : '${sec == null ? '' : '${formatVideoTime(sec)} '}'
                        '${playText(last, log.game, _store.player(last.playerId))}',
              textAlign: TextAlign.end,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
            ),
          ),
          IconButton(
            tooltip: 'Undo',
            icon: const Icon(Icons.undo_rounded),
            onPressed: last == null ? null : () => _remove(log, last),
          ),
        ],
      ),
    );
  }

  static String _speedLabel(double s) => '${s == s.roundToDouble() ? s.toInt() : s}×';

  Widget _side(TagLog log, int t) {
    final side = log.game.teams[t];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 3),
          child: Row(
            children: [
              TeamSwatch(color: side.color, size: 14),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  sideShortName(side),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
        for (final id in side.playerIds)
          if (_store.player(id) case final p?) _playerCard(log, p, side),
      ],
    );
  }

  Widget _playerCard(TagLog log, Player p, TeamSide side) {
    final mine = log.tags.where((e) => e.playerId == p.id);
    return Card(
      margin: const EdgeInsets.only(bottom: 4),
      child: Padding(
        // Tight on purpose: five a side have to fit under the video without scrolling.
        padding: const EdgeInsets.fromLTRB(5, 4, 5, 5),
        child: Column(
          children: [
            Row(
              children: [
                PlayerAvatar(player: p, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    p.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, height: 1.2),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                for (final (i, type) in TagLog.types.indexed) ...[
                  if (i > 0) const SizedBox(width: 4),
                  Expanded(
                    child: _TagButton(
                      key: ValueKey('${p.id}-${type.name}'),
                      type: type,
                      who: p.displayName,
                      count: mine.where((e) => e.type == type).length,
                      onTap: () => _tag(log, p, type),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _rows(TagLog log, List<GameEvent> tags) {
    final cs = Theme.of(context).colorScheme;
    if (tags.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text('Nothing tagged yet.', style: TextStyle(color: cs.onSurfaceVariant)),
        ),
      ];
    }
    return [
      for (final e in tags)
        Card(
          margin: const EdgeInsets.only(bottom: 6),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            dense: true,
            leading: Container(
              width: 5,
              height: 28,
              decoration: BoxDecoration(
                color: visibleTeamColorIn(context, log.game.teams[e.team].color),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            title: Text(
              playText(e, log.game, _store.player(e.playerId)),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
            subtitle: switch (log.secondsOf(e)) {
              final sec? => Text(
                formatVideoTime(sec),
                style: const TextStyle(color: AppColors.orange, fontWeight: FontWeight.w800),
              ),
              null => const Text('no time'),
            },
            trailing: IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => _remove(log, e),
            ),
            onTap: () => _watch(log, e),
          ),
        ),
    ];
  }

  static final _small = FilledButton.styleFrom(
    minimumSize: const Size(72, 44),
    padding: const EdgeInsets.symmetric(horizontal: 18),
  );

  Widget _bottom(TagLog log) {
    final g = log.game;
    final cs = Theme.of(context).colorScheme;
    final p = TagLog.progress(_store);
    final next = g.extrasTagged ? TagLog.next(_store, g) : null;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    g.extrasTagged ? '✓ ${g.title} is done' : 'Counts once you tap Done',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                  ),
                  Text(
                    '${p.done} of ${p.of} games tagged',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            if (!g.extrasTagged)
              FilledButton(style: _small, onPressed: () => _done(log), child: const Text('Done'))
            else if (next != null)
              FilledButton(
                style: _small,
                onPressed: () => _openGame(next),
                child: Text('Next: ${next.gameDayId == g.gameDayId ? '' : '${_night(next)} '}${next.title}'),
              )
            else
              FilledButton(style: _small, onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        ),
      ),
    );
  }

  String _night(Game g) => switch (_store.gameDay(g.gameDayId)) {
    final day? => formatDayShort(day.date),
    null => '',
  };
}

class _TagButton extends StatelessWidget {
  const _TagButton({super.key, required this.type, required this.who, required this.count, required this.onTap});
  final EventType type;
  final String who;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (label, color) = switch (type) {
      EventType.rebound => ('REB', const Color(0xFF3B82F6)),
      EventType.steal => ('STL', const Color(0xFF8B5CF6)),
      _ => ('BLK', const Color(0xFFEC4899)),
    };
    return Semantics(
      button: true,
      label: '$who ${type.name}, $count so far',
      excludeSemantics: true,
      child: Material(
        color: color.withValues(alpha: count > 0 ? 0.3 : 0.14),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: SizedBox(
            height: 40,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (count > 0) Text('$count', style: scoreStyle(17, weight: FontWeight.w800).copyWith(height: 1.1)),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: count > 0 ? 10 : 12.5,
                    height: 1.1,
                    fontWeight: FontWeight.w800,
                    color: cs.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
