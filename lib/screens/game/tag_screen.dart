import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../../cloud/ai_jobs.dart';
import '../../data/app_store.dart';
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
/// the play at that moment. If the AI has watched the game, it starts with what the AI saw: the video jumps from play to
/// play, and one tap says who it was. Every tap is saved right away. Done makes the game count and goes back to where it
/// was opened.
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

/// What's under the video: the AI's plays one by one, the players to tag by hand, or what's tagged so far.
enum _View { check, players, tagged }

class _TagScreenState extends State<TagScreen> {
  YoutubePlayerController? _yt;
  StreamSubscription<YoutubePlayerValue>? _player;
  bool _playing = false;

  /// The video that's open; tags get their time from it.
  String? _partId;

  static const _speeds = [1.0, 1.25, 1.5, 2.0];

  /// Kept for the next game that's opened.
  static double _speed = 1;

  /// A video starts at normal speed, so [_speed] has to be set again once it plays.
  bool _speedIsSet = false;

  /// The player only takes orders to play once somebody has pressed play.
  bool _started = false;

  _View _view = _View.players;

  /// What the AI saw in this game. Empty if it never watched it.
  AiJob? _job;
  StreamSubscription<AiJob?>? _jobSub;

  /// Which of the AI's plays is up ([AiTag.id]), and what it was if the AI got that wrong.
  String? _current;
  EventType? _type;

  /// The video starts this long before one of the AI's plays.
  static const _lead = 4;

  /// What was tagged since the screen opened, for Undo.
  final _undo = <_Step>[];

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
    _jobSub = aiJobsOf(context)?.watch(g.id).listen(_onJob, onError: (_) {});
  }

  /// The AI's plays are in: start checking them, from where the video was if it was opened somewhere.
  void _onJob(AiJob? job) {
    final g = _game;
    if (!mounted || g == null || job == null || job.plays.isEmpty) return;
    final first = _job == null;
    setState(() => _job = job);
    if (!first || _undo.isNotEmpty) return;
    final log = TagLog(_store, g), left = log.toCheck(_ai(log)), from = widget.startSeconds ?? 0;
    bool after(AiTag s) => s.sec >= from && (widget.videoLinkId ?? s.part.id) == s.part.id;
    final next = left.where(after).firstOrNull ?? left.firstOrNull;
    if (next == null) return;
    setState(() => _view = _View.check);
    _goTo(next);
  }

  List<AiTag> _ai(TagLog log) => switch (_job) {
    final job? => log.fromAi(job.plays, videoId: job.videoId),
    null => const [],
  };

  @override
  void dispose() {
    _jobSub?.cancel();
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
    if (playing) _started = true;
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
    setState(() => _undo.add((label: _labelOf(log, e), id: e.id, back: () => _store.removeEvent(e))));
  }

  String _labelOf(TagLog log, GameEvent e) => [
    if (log.secondsOf(e) case final sec?) formatVideoTime(sec),
    playText(e, log.game, _store.player(e.playerId)),
  ].join(' ');

  void _remove(TagLog log, GameEvent e) {
    final ai = _ai(log), found = log.tagsFor(ai);
    // One of the AI's plays: it was checked and it doesn't count, so it isn't asked about again.
    if (ai.where((s) => found[s.id]?.id == e.id).firstOrNull case final s?) {
      log.leaveOut(s, tag: e);
    } else {
      log.remove(e);
    }
    setState(() => _undo.removeWhere((x) => x.id == e.id));
  }

  /// Puts one of the AI's plays up, with the video just before it.
  void _goTo(AiTag s) {
    setState(() {
      _current = s.id;
      _type = null;
    });
    final from = max(0, s.sec - _lead).toDouble();
    if (_started) {
      unawaited(_playFrom(s.part, from));
    } else {
      setState(() => _open(s.part, at: from));
    }
  }

  /// On to the next play in the list, or to what's left after the last one.
  void _next(List<AiTag> ai, int i) {
    if (i + 1 < ai.length) return _goTo(ai[i + 1]);
    unawaited(_yt?.pauseVideo());
    setState(() => _current = null);
  }

  /// Says what [s] was: [playerId]'s, or nobody's (it doesn't count). It stays up, so the answer can be seen and
  /// changed.
  void _answer(TagLog log, AiTag s, {String? playerId, EventType? type}) {
    unawaited(HapticFeedback.selectionClick());
    final ai = _ai(log), before = log.tagsFor(ai)[s.id], wasOut = log.game.aiTagsLeftOut.contains(s.id);
    if (playerId == null) {
      log.leaveOut(s, tag: before);
    } else {
      log.keep(s, playerId, type ?? _type ?? before?.type ?? s.type, tag: before);
    }
    final kept = log.tags.where((e) => e.id == s.id).firstOrNull;
    setState(() {
      _type = null;
      _undo.add((
        label: kept == null ? '${formatVideoTime(s.sec)} left out' : _labelOf(log, kept),
        id: s.id,
        back: () {
          final g = _game;
          if (g == null) return;
          TagLog(_store, g).putBack(s, tag: before, leftOut: wasOut);
          _view = _View.check;
          _goTo(s);
        },
      ));
    });
  }

  Future<void> _skip(double seconds) async {
    final yt = _yt, now = await _now();
    if (yt == null || now == null) return;
    await yt.jumpTo((now + seconds).clamp(0, double.infinity));
  }

  Future<void> _watch(TagLog log, GameEvent e) async {
    final part = log.partOf(e), sec = log.secondsOf(e);
    if (part == null || sec == null) return;
    await _playFrom(part, max(0, sec - 3).toDouble());
  }

  Future<void> _playFrom(VideoLink part, double from) async {
    final yt = _yt;
    if (yt == null) return;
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
    final left = log.toCheck(_ai(log)).length;
    if (left > 0) {
      final ok = await confirm(
        context,
        title: '$left play${left == 1 ? '' : 's'} left to check',
        message:
            "What the AI saw only counts once it's checked. Mark ${log.game.title} as done without "
            '${left == 1 ? 'it' : 'them'}?${log.tags.isEmpty ? ' Everyone gets 0 rebounds, steals and blocks.' : ''}',
        confirmLabel: 'Mark as done',
      );
      if (!ok || !mounted) return;
    } else if (log.tags.isEmpty) {
      final ok = await confirm(
        context,
        title: 'Nothing tagged yet',
        message: 'Mark ${log.game.title} as done anyway? Everyone gets 0 rebounds, steals and blocks for it.',
        confirmLabel: 'Mark as done',
      );
      if (!ok || !mounted) return;
    }
    log.setDone(true);
    toast(context, '${log.game.title} is done. Its rebounds, steals and blocks count now.');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final g = _game;
    if (g == null) return const Scaffold(body: SizedBox.shrink());
    final log = TagLog(store, g);
    final tags = log.tags, ai = _ai(log);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        title: Text('Tag · ${g.title}'),
        actions: [
          if (ai.isEmpty)
            TextButton(
              onPressed: () => setState(() => _view = _view == _View.tagged ? _View.players : _View.tagged),
              child: Text(_view == _View.tagged ? 'Players' : 'Tagged · ${tags.length}'),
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
              if (g.extrasTagged) PopupMenuItem(value: () => log.setDone(false), child: const Text('Mark as not done')),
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
                    if (ai.isNotEmpty) _views(log.toCheck(ai).length, tags.length),
                    ...switch (_view) {
                      _View.check when ai.isNotEmpty => _check(log, ai),
                      _View.tagged => _rows(log, tags),
                      _ => [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: _side(log, 0)),
                            const SizedBox(width: 8),
                            Expanded(child: _side(log, 1)),
                          ],
                        ),
                      ],
                    },
                    if (_view != _View.tagged) const _Rules(),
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
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          IconButton(tooltip: 'Back 5 seconds', icon: const Icon(Icons.replay_5_rounded), onPressed: () => _skip(-5)),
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
              last?.label ?? '',
              textAlign: TextAlign.end,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
            ),
          ),
          IconButton(
            tooltip: 'Undo',
            icon: const Icon(Icons.undo_rounded),
            onPressed: last == null
                ? null
                : () {
                    setState(_undo.removeLast);
                    last.back();
                  },
          ),
        ],
      ),
    );
  }

  static String _speedLabel(double s) => '${s == s.roundToDouble() ? s.toInt() : s}×';

  Widget _views(int left, int tagged) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: SegmentedButton<_View>(
      showSelectedIcon: false,
      style: _compact,
      segments: [
        ButtonSegment(value: _View.check, label: Text(left == 0 ? 'All checked' : 'To check · $left')),
        const ButtonSegment(value: _View.players, label: Text('Players')),
        ButtonSegment(value: _View.tagged, label: Text('Tagged · $tagged')),
      ],
      selected: {_view},
      onSelectionChanged: (v) => setState(() => _view = v.first),
    ),
  );

  static const _compact = ButtonStyle(
    visualDensity: VisualDensity.compact,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6)),
    textStyle: WidgetStatePropertyAll(TextStyle(fontFamily: bodyFont, fontSize: 12.5, fontWeight: FontWeight.w700)),
  );

  /// One of the AI's plays: watch it, then tap who it was.
  List<Widget> _check(TagLog log, List<AiTag> ai) {
    final cs = Theme.of(context).colorScheme;
    final i = ai.indexWhere((s) => s.id == _current);
    if (i < 0) {
      final left = log.toCheck(ai);
      return [
        const SizedBox(height: 14),
        Text(
          left.isEmpty ? "That's everything the AI saw" : '${left.length} left to check',
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        const SizedBox(height: 4),
        Text(
          left.isEmpty ? 'If it missed one, add it under Players. Then tap Done.' : 'Pick up where you left off.',
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Center(
          child: OutlinedButton(
            onPressed: () => _goTo(left.firstOrNull ?? ai.last),
            child: Text(left.isEmpty ? 'Look back' : 'Carry on'),
          ),
        ),
        const SizedBox(height: 14),
      ];
    }
    final s = ai[i], tag = log.tagsFor(ai)[s.id], out = log.game.aiTagsLeftOut.contains(s.id);
    final type = _type ?? tag?.type ?? s.type;
    return [
      Row(
        children: [
          IconButton(
            tooltip: 'The one before',
            icon: const Icon(Icons.chevron_left_rounded),
            onPressed: i == 0 ? null : () => _goTo(ai[i - 1]),
          ),
          Expanded(
            child: Column(
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: formatVideoTime(s.sec),
                        style: const TextStyle(color: AppColors.orange),
                      ),
                      TextSpan(text: '  ${i + 1} of ${ai.length}'),
                    ],
                  ),
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
                if (s.note case final note?)
                  Text(
                    'AI: $note',
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5, height: 1.2),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'The one after',
            icon: const Icon(Icons.chevron_right_rounded),
            onPressed: i == ai.length - 1 ? null : () => _goTo(ai[i + 1]),
          ),
        ],
      ),
      const SizedBox(height: 4),
      SegmentedButton<EventType>(
        showSelectedIcon: false,
        style: _compact,
        segments: const [
          ButtonSegment(value: EventType.rebound, label: Text('Rebound')),
          ButtonSegment(value: EventType.steal, label: Text('Steal')),
          ButtonSegment(value: EventType.block, label: Text('Block')),
        ],
        selected: {type},
        onSelectionChanged: (t) {
          // Already answered: only what it was changes.
          if (tag?.playerId case final who?) {
            _answer(log, s, playerId: who, type: t.first);
          } else {
            setState(() => _type = t.first);
          }
        },
      ),
      const SizedBox(height: 6),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var t = 0; t < 2; t++) ...[
            if (t > 0) const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _sideName(log.game.teams[t]),
                  for (final id in log.game.teams[t].playerIds)
                    if (_store.player(id) case final p?)
                      _WhoButton(
                        key: ValueKey('who-$id'),
                        player: p,
                        chosen: tag?.playerId == id,
                        guess: s.playerId == id,
                        // The AI's guess stands out until there's an answer.
                        strong: tag != null ? tag.playerId == id : !out && s.playerId == id,
                        onTap: () => _answer(log, s, playerId: id),
                      ),
                ],
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 2),
      Row(
        children: [
          Expanded(
            flex: 3,
            child: OutlinedButton.icon(
              style: _wide,
              icon: const Icon(Icons.replay_rounded, size: 18),
              label: const Text('Watch'),
              onPressed: () => _playFrom(s.part, max(0, s.sec - _lead).toDouble()),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 4,
            child: OutlinedButton.icon(
              style: out ? _wide.merge(_picked) : _wide,
              icon: out ? const Icon(Icons.check_rounded, size: 18) : null,
              label: Text(out ? 'Left out' : "Doesn't count"),
              onPressed: () => _answer(log, s),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            // Moving on without an answer leaves the play unchecked, so it doesn't look like "yes, the AI is right".
            child: tag != null || out
                ? FilledButton(style: _wide, onPressed: () => _next(ai, i), child: const Text('Next'))
                : OutlinedButton(style: _wide, onPressed: () => _next(ai, i), child: const Text('Skip')),
          ),
        ],
      ),
    ];
  }

  static const _wide = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(0, 42)),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 6)),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  /// The answer, like the player who was picked.
  static final _picked = OutlinedButton.styleFrom(
    backgroundColor: AppColors.orange.withValues(alpha: 0.28),
    side: const BorderSide(color: AppColors.orange, width: 1.5),
  );

  Widget _sideName(TeamSide side) => Padding(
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
  );

  Widget _side(TagLog log, int t) {
    final side = log.game.teams[t];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sideName(side),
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
                    g.extrasTagged ? 'Changes count right away' : 'Saved as you go',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            if (!g.extrasTagged)
              FilledButton(style: _small, onPressed: () => _done(log), child: const Text('Done'))
            else
              FilledButton(style: _small, onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        ),
      ),
    );
  }
}

/// Something Undo can take back: what it says, the tag it's about, and how.
typedef _Step = ({String label, String id, VoidCallback back});

/// What counts, so every game is tagged the same way.
class _Rules extends StatelessWidget {
  const _Rules();

  @override
  Widget build(BuildContext context) {
    const bold = TextStyle(fontWeight: FontWeight.w800);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
      child: Text.rich(
        const TextSpan(
          children: [
            TextSpan(text: 'Rebound: ', style: bold),
            TextSpan(
              text:
                  'the first to catch the ball after a miss or a block, on either team. '
                  "Only tapping it doesn't count, and neither does a ball that goes out of bounds.\n",
            ),
            TextSpan(text: 'Steal: ', style: bold),
            TextSpan(text: 'taking a pass or a dribble, not a missed shot.'),
          ],
        ),
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5),
      ),
    );
  }
}

/// A player to pick for one of the AI's plays.
class _WhoButton extends StatelessWidget {
  const _WhoButton({
    super.key,
    required this.player,
    required this.chosen,
    required this.guess,
    required this.strong,
    required this.onTap,
  });
  final Player player;
  final bool chosen;
  final bool guess;
  final bool strong;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        selected: chosen,
        label: '${player.displayName}${guess ? ", the AI's guess" : ''}',
        excludeSemantics: true,
        child: Material(
          color: strong ? AppColors.orange.withValues(alpha: 0.28) : cs.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: strong ? const BorderSide(color: AppColors.orange, width: 1.5) : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: 42,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    PlayerAvatar(player: player, size: 24),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        player.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                    ),
                    if (guess)
                      Text(
                        'AI',
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11, color: cs.onSurfaceVariant),
                      ),
                    if (chosen)
                      const Padding(
                        padding: EdgeInsets.only(left: 4),
                        child: Icon(Icons.check_rounded, size: 18, color: AppColors.orange),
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
