import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../../data/app_store.dart';
import '../../logic/basket_log.dart';
import '../../logic/scoring.dart';
import '../../logic/youtube.dart';
import '../../models/game.dart';
import '../../models/game_event.dart';
import '../../models/video_link.dart';
import '../../theme/app_theme.dart';
import '../../widgets/basket_editor.dart';
import '../../widgets/common.dart';
import '../../widgets/teams_sheet.dart';
import '../video/video_widgets.dart';
import 'paste_baskets_sheet.dart';

/// Type in a game's baskets by time instead of scoring it live: pause the
/// video on a basket and add it, or paste a whole list. On a finished game
/// it fixes what's there. Every change is saved right away.
class BasketsScreen extends StatefulWidget {
  const BasketsScreen({
    super.key,
    required this.gameId,
    this.videoLinkId,
    this.startSeconds,
    this.showVideo = true,
  });
  final String gameId;

  /// The video to open and how far into it, to carry on from where it was
  /// being watched. The first one from its start by default.
  final String? videoLinkId;
  final double? startSeconds;

  /// Off in widget tests (the YouTube player needs a real web view).
  final bool showVideo;

  @override
  State<BasketsScreen> createState() => _BasketsScreenState();
}

class _BasketsScreenState extends State<BasketsScreen> {
  YoutubePlayerController? _yt;
  StreamSubscription<YoutubePlayerValue>? _player;

  /// The video that's playing; new baskets get their time from it.
  String? _partId;

  /// Where the video opened. It says 0:00 until it's played, so this stands in.
  double? _openedAt;

  /// Seconds of lead-in before a basket, to see it develop.
  static const _leadIn = 5;

  AppStore get _store => context.read<AppStore>();
  Game? get _game => _store.game(widget.gameId);

  @override
  void initState() {
    super.initState();
    final g = _game;
    if (g == null) return;
    // Saving tells the other screens, which can't happen while they build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) BasketLog(_store, g).lineUpVideo();
    });
    final parts = BasketLog(_store, g).parts;
    final videos = parts.isEmpty ? g.videos : parts;
    final asked = videos.where((v) => v.id == widget.videoLinkId).firstOrNull;
    final v = asked ?? videos.firstOrNull;
    if (v != null) _open(v, at: asked == null ? null : widget.startSeconds);
  }

  @override
  void dispose() {
    _player?.cancel();
    _yt?.close();
    super.dispose();
  }

  void _open(VideoLink v, {double? at}) {
    _partId = v.id;
    _openedAt = at;
    if (!widget.showVideo) return;
    if (_yt case final yt?) {
      yt.cueVideoById(videoId: v.videoId);
      return;
    }
    final yt = _yt = YoutubePlayerController.fromVideoId(
      videoId: v.videoId,
      autoPlay: false,
      startSeconds: at,
      params: const YoutubePlayerParams(showFullscreenButton: true, strictRelatedVideos: true),
    );
    _player = yt.listen(_learnLength);
  }

  /// Learns the video's length, so no basket can be put past its end.
  void _learnLength(YoutubePlayerValue value) {
    final g = mounted ? _game : null;
    final length = value.metaData.duration.inSeconds;
    final v = g?.videos.where((v) => v.id == _partId && v.videoId == value.metaData.videoId).firstOrNull;
    if (g == null || v == null || length <= 0 || v.durationSec == length) return;
    v.durationSec = length;
    _store.saveGame(g);
  }

  Future<void> _watch(BasketLog log, GameEvent shot) async {
    final part = log.partOf(shot), sec = log.secondsOf(shot), yt = _yt;
    if (part == null || sec == null || yt == null) return;
    final from = (sec - _leadIn).clamp(0, 1 << 30).toDouble();
    if (part.id != _partId) {
      setState(() => _partId = part.id);
      await yt.loadVideoById(videoId: part.videoId, startSeconds: from);
      return;
    }
    await yt.seekTo(seconds: from, allowSeekAhead: true);
    await yt.playVideo();
  }

  /// Pauses the video and says where. Null if it hasn't started, or can't
  /// load: typing in a game must work without it.
  Future<double?> _pausedAt() async {
    final yt = _yt;
    if (yt == null) return null;
    try {
      const wait = Duration(seconds: 2);
      await yt.pauseVideo().timeout(wait);
      final at = await yt.currentTime.timeout(wait);
      if (at > 0) return at;
      return (_openedAt ?? 0) > 0 ? _openedAt : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _add(BasketLog log) async {
    final paused = await _pausedAt();
    if (!mounted) return;
    final part = log.parts.where((v) => v.id == _partId).firstOrNull;
    final answer = await showBasketEditor(
      context,
      game: log.game,
      store: _store,
      start: BasketEdit(sec: part == null ? null : paused),
      pausedAt: part == null ? null : paused,
      videoLength: part?.durationSec,
      saveLabel: 'Add it',
      onAddAnother: (b) => log.add(b, part: part),
    );
    if (answer?.basket case final b?) log.add(b, part: part);
  }

  Future<void> _edit(BasketLog log, GameEvent shot) async {
    final part = log.partOf(shot);
    final paused = await _pausedAt();
    if (!mounted) return;
    final answer = await showBasketEditor(
      context,
      game: log.game,
      store: _store,
      start: log.editOf(shot),
      pausedAt: part?.id == _partId ? paused : null,
      videoLength: part?.durationSec,
      saveLabel: 'Save',
      removeLabel: 'Delete basket',
    );
    if (answer == null) return;
    answer.basket == null ? log.remove(shot) : log.update(shot, answer.basket!);
  }

  Future<void> _paste(BasketLog log) async {
    await _pausedAt();
    if (!mounted) return;
    final list = await showPasteBaskets(context, widget.gameId);
    if (list == null || !mounted) return;
    final url = list.videoUrl;
    if (url != null && log.game.videos.isEmpty && log.game.isDraft) {
      _attach(log, VideoLink(id: newId(), url: url, videoId: parseYoutubeId(url)!));
    }
    log.addAll(list.baskets, part: log.parts.where((v) => v.id == _partId).firstOrNull);
    toast(context, 'Added ${list.baskets.length} basket${list.baskets.length == 1 ? '' : 's'}.');
  }

  void _attach(BasketLog log, VideoLink v) {
    log.game.videos.add(v);
    log.lineUpVideo();
    setState(() => _open(v));
  }

  Future<void> _addVideo(BasketLog log) async {
    final v = await promptVideoLink(context);
    if (v != null && mounted) _attach(log, v);
  }

  Future<void> _finish(BasketLog log) async {
    final g = log.game;
    final s = teamScores(_store.eventsFor(g.id));
    final ok = await confirm(
      context,
      title: 'Finish ${g.title}?',
      message: [
        '${g.teams[0].name} ${s[0]} – ${s[1]} ${g.teams[1].name}. It counts in the stats from now on.',
        ...log.doubts.map((d) => 'Worth a check: $d'),
      ].join('\n\n'),
      confirmLabel: 'Finish',
      cancelLabel: 'Not yet',
    );
    if (!ok || !mounted) return;
    log.finish();
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final g = _game;
    if (g == null) return const Scaffold(body: SizedBox.shrink());
    final log = BasketLog(store, g);
    final shots = log.baskets;
    final parts = log.parts;
    final cs = Theme.of(context).colorScheme;
    final score = [0, 0];
    return Scaffold(
      appBar: AppBar(
        title: Text('Baskets · ${g.title}'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (_) => showTeamsSheet(context, g.id),
            itemBuilder: (_) => const [PopupMenuItem(value: 'teams', child: Text('Edit teams & shirts'))],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_yt != null) GameVideoPlayer(controller: _yt!),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
              children: [
                if (parts.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: [
                        for (final (i, v) in parts.indexed) ButtonSegment(value: v.id, label: Text('Part ${i + 1}')),
                      ],
                      selected: {parts.any((v) => v.id == _partId) ? _partId! : parts.first.id},
                      onSelectionChanged: (s) => setState(() => _open(parts.firstWhere((v) => v.id == s.first))),
                    ),
                  ),
                if (g.videos.isEmpty && g.isDraft)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: AddVideoPlaceholder(
                      title: "Add this game's video",
                      subtitle: 'Optional. Then pausing it fills in the time, and every basket is tap-to-watch.',
                      onTap: () => _addVideo(log),
                    ),
                  ),
                _header(g, shots.length, cs, log),
                for (final e in shots) ...[
                  () {
                    score[e.team] += e.points;
                    return _row(log, e, [...score], cs);
                  }(),
                ],
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: g.isDraft
                    ? OutlinedButton.icon(
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Add a basket'),
                        onPressed: () => _add(log),
                      )
                    : FilledButton.icon(
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Add a basket'),
                        onPressed: () => _add(log),
                      ),
              ),
              if (g.isDraft) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: shots.isEmpty ? null : () => _finish(log),
                    child: const Text('Finish game'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(Game g, int count, ColorScheme cs, BasketLog log) {
    final s = teamScores(_store.eventsFor(g.id));
    Widget team(int t) => Expanded(
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TeamSwatch(color: g.teams[t].color, size: 14),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  sideShortName(g.teams[t]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          Text('${s[t]}', style: scoreStyle(38, weight: FontWeight.w800)),
        ],
      ),
    );
    // A live-scored game whose video isn't synced: nothing ties plays to it yet.
    final sinceTipOff = log.parts.isEmpty && !g.isDraft && count > 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        child: Column(
          children: [
            Row(
              children: [
                team(0),
                Text('–', style: TextStyle(color: cs.onSurfaceVariant)),
                team(1),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
              child: Text(
                count == 0
                    ? '${_yt == null ? 'Tap' : 'Pause the video on a basket and tap'} Add a basket, or paste a list '
                          'like "0:35 Jay 2 (Sam)" to add them all at once.'
                    : '${g.isDraft ? "It isn't in the stats until you finish. " : ''}Tap a basket to fix or delete it.'
                          '${sinceTipOff ? " Times count from the start of the game, because the video isn't synced." : ''}',
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.content_paste_rounded),
              label: const Text('Paste a list'),
              onPressed: () => _paste(log),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BasketLog log, GameEvent e, List<int> score, ColorScheme cs) {
    final g = log.game;
    final sec = log.secondsOf(e);
    final canWatch = _yt != null && sec != null && log.partOf(e) != null;
    final assist = _store.player(log.assistOf(e)?.playerId);
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _edit(log, e),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 14, 8),
          child: Row(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: canWatch ? () => _watch(log, e) : null,
                child: SizedBox(
                  width: 54,
                  child: Column(
                    children: [
                      if (canWatch) const Icon(Icons.play_circle_fill_rounded, color: AppColors.orange),
                      Text(
                        sec == null ? 'no time' : formatVideoTime(sec),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: sec == null ? cs.onSurfaceVariant : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                width: 5,
                height: 36,
                margin: const EdgeInsets.only(right: 10, left: 4),
                decoration: BoxDecoration(
                  color: visibleTeamColorIn(context, g.teams[e.team].color),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_store.player(e.playerId)?.displayName ?? g.teams[e.team].name} · '
                      '${e.type == EventType.ftMade ? 'FT' : '${e.points} pts'}',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                    if (assist != null)
                      Text(
                        'assist ${assist.displayName}',
                        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                      ),
                  ],
                ),
              ),
              Text('${score[0]}–${score[1]}', style: scoreStyle(18, weight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}
