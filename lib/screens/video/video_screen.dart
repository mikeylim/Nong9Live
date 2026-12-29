import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../../data/app_store.dart';
import '../../logic/play_text.dart';
import '../../logic/stats.dart';
import '../../logic/tag_log.dart';
import '../../logic/youtube.dart';
import '../../models/game.dart';
import '../../models/game_day.dart';
import '../../models/game_event.dart';
import '../../models/player.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/game_widgets.dart';
import '../game/baskets_screen.dart';
import '../game/tag_screen.dart';
import '../review/edit_teams.dart';
import 'video_widgets.dart';

/// Watches a game's YouTube recording (or an older run-level one). Once
/// synced, every logged play becomes a jump-to moment in the video.
class VideoScreen extends StatefulWidget {
  const VideoScreen({
    super.key,
    required this.dayId,
    required this.videoLinkId,
    this.gameId,
    this.startAt,
    this.focusGameId,
    this.playId,
    this.allPlays = false,
  });
  final String dayId;
  final String videoLinkId;

  /// The game the video belongs to; null for an older run-level video.
  final String? gameId;

  /// Wall-clock moment to jump to (works once the video is synced).
  final DateTime? startAt;
  final String? focusGameId;

  /// The play that was tapped to get here: the list opens on it.
  final String? playId;

  /// Starts with every play listed instead of the baskets only, like the list it was opened from.
  final bool allPlays;

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  late final YoutubePlayerController _yt;
  StreamSubscription<YoutubePlayerValue>? _player;
  String? _gameFilter;
  String? _playerFilter;
  late bool _allPlays = widget.allPlays;

  /// The play the video last jumped to. It's marked in the list.
  late String? _current = widget.playId;
  final _currentRow = GlobalKey();

  AppStore get _store => context.read<AppStore>();

  @override
  void initState() {
    super.initState();
    final video = _video!;
    _gameFilter = widget.focusGameId;
    final s = widget.startAt == null ? null : video.secondsAt(widget.startAt!);
    final play = [
      for (final g in _gamesShown(_store)) ..._store.eventsFor(g.id),
    ].where((e) => e.id == widget.playId).firstOrNull;
    _yt = YoutubePlayerController.fromVideoId(
      videoId: video.videoId,
      autoPlay: true,
      startSeconds: s == null ? null : max(0, s - leadIn(play?.type ?? EventType.insideMade)).toDouble(),
      params: const YoutubePlayerParams(showFullscreenButton: true, strictRelatedVideos: true),
    );
    _player = _yt.listen(_onPlayer);
    _showCurrent();
  }

  /// Scrolls the list so the marked play is in the middle, if it's listed.
  void _showCurrent() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final row = _currentRow.currentContext;
    if (row != null) unawaited(Scrollable.ensureVisible(row, alignment: 0.5));
  });

  @override
  void dispose() {
    _player?.cancel();
    _yt.close();
    super.dispose();
  }

  /// Learns the video's length once it plays, so no play points past its end.
  void _onPlayer(YoutubePlayerValue value) {
    final length = value.metaData.duration.inSeconds;
    final v = _video;
    if (length <= 0 || v == null || v.durationSec == length || !mounted) return;
    v.durationSec = length;
    _store.canEdit ? _saveVideo() : setState(() {});
  }

  GameDay? get _day => _store.gameDay(widget.dayId);
  Game? get _owner => widget.gameId == null ? null : _store.game(widget.gameId!);

  /// The videos this one sits among: its game's parts, or the run's videos.
  List<VideoLink> get _siblings => widget.gameId != null ? (_owner?.videos ?? const []) : (_day?.videos ?? const []);
  VideoLink? get _video => _siblings.where((v) => v.id == widget.videoLinkId).firstOrNull;

  /// The games whose plays this video can show.
  List<Game> _gamesShown(AppStore store) {
    final owner = _owner;
    return owner != null ? [owner] : store.gamesFor(widget.dayId);
  }

  void _saveVideo() {
    final owner = _owner;
    owner != null ? _store.saveGame(owner) : _store.saveGameDay(_day!);
  }

  Future<void> _seek(int seconds, EventType type) async {
    try {
      await _yt.jumpTo(max(0, seconds - leadIn(type)).toDouble());
      await _yt.playVideo();
    } on TimeoutException {
      // The video can't load. The player says so itself.
    }
  }

  void _setAnchor(DateTime moment, double videoSeconds) {
    final v = _video!;
    v.anchorMs = moment.millisecondsSinceEpoch - (videoSeconds * 1000).round();
    _saveVideo();
    toast(context, 'Synced! Tap any play to jump to it.');
  }

  String _noSpot(VideoLink video) {
    if (!video.isSynced) return 'Sync the video first to jump to plays.';
    if (_store.canEdit) return 'Not in the video yet. Pause where it happens, then press and hold this play.';
    return "This play isn't in the video.";
  }

  /// Press and hold a play: put just it, or the whole video, at the paused moment.
  Future<void> _placePlay(Game g, GameEvent e, String text) async {
    await _yt.pauseVideo();
    final t = await _yt.currentTime;
    if (!mounted) return;
    final video = _video!;
    if (!video.isSynced && e.untimed) {
      toast(context, 'Sync the video first (on another play or the tip-off), then set this one.');
      return;
    }
    final at = formatVideoTime(t.floor());
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(text, style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text('The video is paused at $at.'),
            ),
            if (video.isSynced)
              ListTile(
                leading: const Icon(Icons.push_pin_rounded),
                title: Text('This play happens at $at'),
                subtitle: const Text('Moves just this play.'),
                onTap: () => Navigator.pop(ctx, 'play'),
              ),
            if (!e.untimed)
              ListTile(
                leading: const Icon(Icons.sync_rounded),
                title: Text(video.isSynced ? 'Re-sync the whole video here' : 'Sync the video here'),
                subtitle: const Text('Moves every play by the same amount.'),
                onTap: () => Navigator.pop(ctx, 'all'),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'play') {
      _store.retimeEvent(e, video.momentAt(t));
      toast(context, 'Moved to $at');
    } else if (choice == 'all') {
      _setAnchor(e.at, t);
    }
  }

  /// "What is happening right now in the video?" → anchor.
  Future<void> _sync() async {
    await _yt.pauseVideo();
    final now = await _yt.currentTime;
    if (!mounted) return;
    final games = _gamesShown(_store).where((g) => g.startedAt != null).toList();
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SyncSheet(videoSeconds: now, games: games, store: _store),
    );
    if (picked != null) _setAnchor(picked, now);
  }

  /// The one game on screen. Null while a run-level video shows several.
  Game? _gameOnScreen(List<Game> games) =>
      games.length == 1 ? games.first : games.where((g) => g.id == _gameFilter).firstOrNull;

  /// A finished game, or one already being typed in. An AI draft has its own review.
  bool _canEditBaskets(Game g) => g.isFinished || (g.isDraft && g.aiDraft == null && _store.eventsFor(g.id).isNotEmpty);

  /// Opens another screen with the video where it is paused here.
  Future<void> _continueIn(Widget Function(double? at) screen) async {
    double? at;
    try {
      const wait = Duration(seconds: 2);
      await _yt.pauseVideo().timeout(wait);
      at = await _yt.currentTime.timeout(wait);
    } catch (_) {
      // The video can't load: the baskets can still be fixed without it.
    }
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen(at)));
  }

  Future<void> _editBaskets(Game g) =>
      _continueIn((at) => BasketsScreen(gameId: g.id, videoLinkId: widget.videoLinkId, startSeconds: at));

  /// From the start of the video it carries on after the last tag instead.
  Future<void> _tagExtras(Game g) => _continueIn((at) {
    final watching = at != null && at > 10;
    return TagScreen(
      gameId: g.id,
      videoLinkId: watching ? widget.videoLinkId : null,
      startSeconds: watching ? at : null,
    );
  });

  Future<void> _editTeams(Game g) async {
    unawaited(_yt.pauseVideo());
    await editTeamsAndShirts(context, _store, g);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final day = store.gameDay(widget.dayId);
    final video = _video;
    if (day == null || video == null) return const Scaffold(body: SizedBox.shrink());
    final games = _gamesShown(store);
    final siblings = _siblings;
    final owner = _owner;
    final game = _gameOnScreen(games);
    final menu = <PopupMenuEntry<VoidCallback>>[
      if (game != null && _canEditBaskets(game))
        PopupMenuItem(value: () => _editBaskets(game), child: const Text('Edit baskets & times')),
      if (game != null && TagLog.canTag(game))
        PopupMenuItem(value: () => _tagExtras(game), child: const Text('Tag rebounds, steals & blocks')),
      if (game != null && !game.isLive)
        PopupMenuItem(value: () => _editTeams(game), child: const Text('Edit teams & shirts')),
      if (video.isSynced) PopupMenuItem(value: _sync, child: const Text('Re-sync video')),
    ];
    final cs = Theme.of(context).colorScheme;
    final players = {for (final g in games) ...g.allPlayerIds}.map(store.player).whereType<Player>().toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));

    return Scaffold(
      appBar: AppBar(
        title: Text(video.title ?? owner?.title ?? 'Game footage', overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Open in YouTube',
            icon: const Icon(Icons.open_in_new_rounded),
            onPressed: () async {
              final t = await _yt.currentTime;
              await launchUrl(
                Uri.parse(youtubeWatchUrl(video.videoId, seconds: t.floor())),
                mode: LaunchMode.externalApplication,
              );
            },
          ),
          if (store.canEdit && menu.isNotEmpty)
            PopupMenuButton<VoidCallback>(onSelected: (go) => go(), itemBuilder: (_) => menu),
        ],
      ),
      body: Column(
        children: [
          GameVideoPlayer(controller: _yt),
          Expanded(
            // Not a ListView: that only builds what's on screen, so it can't scroll to a play further down.
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (siblings.length > 1) ...[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final v in siblings)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                avatar: const Icon(Icons.smart_display_rounded, size: 18),
                                label: Text(
                                  v.title ?? '${owner == null ? 'Video' : 'Part'} ${siblings.indexOf(v) + 1}',
                                ),
                                selected: v.id == video.id,
                                onSelected: (_) => Navigator.pushReplacement(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => VideoScreen(
                                      dayId: day.id,
                                      videoLinkId: v.id,
                                      gameId: widget.gameId,
                                      allPlays: _allPlays,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (!video.isSynced) ...[_syncCard(cs), const SizedBox(height: 8)],
                  if (games.any(
                    (g) =>
                        (_gameFilter == null || _gameFilter == g.id) &&
                        hasMoreThanScoring(store.eventsFor(g.id), extras: _extras(g)),
                  ))
                    PlayFilter(
                      all: _allPlays,
                      onChanged: (all) {
                        setState(() => _allPlays = all);
                        _showCurrent();
                      },
                    ),
                  if (games.length > 1)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('All games'),
                            selected: _gameFilter == null,
                            onSelected: (_) => setState(() => _gameFilter = null),
                          ),
                          for (final g in games) ...[
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: Text(g.title),
                              selected: _gameFilter == g.id,
                              onSelected: (_) => setState(() => _gameFilter = g.id),
                            ),
                          ],
                        ],
                      ),
                    ),
                  if (players.isNotEmpty)
                    SizedBox(
                      height: 58,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(top: 8),
                        children: [
                          for (final p in players)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: FilterChip(
                                avatar: PlayerAvatar(player: p, size: 24),
                                label: Text(p.displayName),
                                selected: _playerFilter == p.id,
                                onSelected: (v) => setState(() => _playerFilter = v ? p.id : null),
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                  for (final g in games)
                    if (_gameFilter == null || _gameFilter == g.id) ..._moments(g, video, cs),
                  if (video.isSynced && store.canEdit)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                      child: Text(
                        'Is a play off? Pause where it really happens, then press and hold the play.',
                        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Only for a video that isn't synced yet; after that, Re-sync is in the menu.
  Widget _syncCard(ColorScheme cs) {
    if (!_store.canEdit) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.link_off_rounded),
          title: const Text('Not synced yet', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Once a scorekeeper syncs this video, every play below jumps to its moment.'),
        ),
      );
    }
    return Card(
      color: AppColors.orange.withValues(alpha: 0.12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('🔗 Sync the video to your stats', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(height: 4),
            Text(
              'Scrub the video to any basket you logged (or the tip-off), then tap Sync. '
              'After that, every play below jumps straight to its moment.',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(onPressed: _sync, icon: const Icon(Icons.sync_rounded), label: const Text('Sync now')),
          ],
        ),
      ),
    );
  }

  /// Whether rebounds, steals and blocks count for [g], so they're listed.
  bool _extras(Game g) => context.read<StatsEngine>().boxScore(g).extras;

  List<Widget> _moments(Game g, VideoLink video, ColorScheme cs) {
    final store = _store;
    final events = store.eventsFor(g.id);
    final running = runningScores(events);
    final extras = _extras(g);
    final out = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
        child: Row(
          children: [
            TeamSwatch(color: g.teams[0].color, size: 12),
            const SizedBox(width: 4),
            TeamSwatch(color: g.teams[1].color, size: 12),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                g.title.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: displayFont,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    ];
    var shown = 0;
    for (final (i, e) in playsToList(events, all: _allPlays, extras: extras)) {
      if (_playerFilter != null && e.playerId != _playerFilter) {
        // keep assists by the filtered player visible through their shot
        final assist = events.where(
          (x) => x.linkedId == e.id && x.type == EventType.assist && x.playerId == _playerFilter,
        );
        if (assist.isEmpty) continue;
      }
      final assist = events.where((x) => x.linkedId == e.id && x.type == EventType.assist).firstOrNull;
      final sec = video.secondsFor(e);
      final text = playText(e, g, store.player(e.playerId), assist: store.player(assist?.playerId));
      shown++;
      out.add(
        Card(
          key: e.id == _current ? _currentRow : null,
          margin: const EdgeInsets.only(bottom: 6),
          color: e.id == _current
              ? Color.alphaBlend(AppColors.orange.withValues(alpha: 0.2), cs.surfaceContainer)
              : null,
          shape: e.id == _current
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: const BorderSide(color: AppColors.orange, width: 1.5),
                )
              : null,
          child: ListTile(
            dense: true,
            leading: Container(
              width: 6,
              height: 28,
              decoration: BoxDecoration(
                color: visibleTeamColorIn(context, g.teams[e.team].color),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            title: Text(
              text,
              style: TextStyle(fontWeight: e.points > 0 ? FontWeight.w700 : FontWeight.w500, fontSize: 14),
            ),
            subtitle: Text(
              '${running[i][0]}-${running[i][1]}'
              '${sec == null && video.isSynced ? ' · not in the video' : ''}',
            ),
            trailing: sec == null
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        formatVideoTime(sec),
                        style: const TextStyle(color: AppColors.orange, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.play_circle_fill_rounded, color: AppColors.orange),
                    ],
                  ),
            onTap: () {
              if (sec == null) return toast(context, _noSpot(video));
              setState(() => _current = e.id);
              _seek(sec, e.type);
            },
            onLongPress: _store.canEdit ? () => _placePlay(g, e, text) : null,
          ),
        ),
      );
    }
    if (shown == 0) {
      out.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text('No matching plays.', style: TextStyle(color: cs.onSurfaceVariant)),
        ),
      );
    }
    return out;
  }
}

/// Pick the play the paused video shows, to sync the video on it.
@visibleForTesting
class SyncSheet extends StatelessWidget {
  const SyncSheet({super.key, required this.videoSeconds, required this.games, required this.store});
  final double videoSeconds;
  final List<Game> games;
  final AppStore store;

  /// [g]'s baskets with a known time, each with the score it made.
  Iterable<(GameEvent, List<int>)> _baskets(Game g) {
    final events = store.eventsFor(g.id);
    final running = runningScores(events);
    return [
      for (final (i, e) in events.indexed)
        if (e.points > 0 && !e.untimed) (e, running[i]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.65,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(
              'What happens at ${formatVideoTime(videoSeconds.floor())}?',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 4),
            Text('Pick the moment the video is paused on.', style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 12),
            for (final g in games) ...[
              Card(
                child: ListTile(
                  leading: const Text('🏀', style: TextStyle(fontSize: 22)),
                  title: Text('${g.title} tip-off', style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text('${g.teams[0].name} vs ${g.teams[1].name}'),
                  onTap: () => Navigator.pop(context, g.startedAt),
                ),
              ),
              for (final (e, score) in _baskets(g).take(6))
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.only(left: 32, right: 8),
                  title: Text(playText(e, g, store.player(e.playerId))),
                  subtitle: Text('${score[0]}-${score[1]}'),
                  onTap: () => Navigator.pop(context, e.at),
                ),
              const SizedBox(height: 6),
            ],
          ],
        ),
      ),
    );
  }
}
