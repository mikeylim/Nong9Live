import 'game_event.dart';

/// A YouTube recording of a game (older runs may still have run-level ones).
class VideoLink {
  VideoLink({
    required this.id,
    required this.url,
    required this.videoId,
    this.title,
    this.anchorMs,
    this.durationSec,
  });

  final String id;
  String url;
  String videoId;
  String? title;

  /// Wall-clock time (epoch ms) that corresponds to 0:00 in the video.
  /// Set by "syncing" the video to a game: once known, every play logged in
  /// the app can jump to its exact moment in the recording.
  int? anchorMs;

  /// Length in seconds, once a player has loaded the video.
  int? durationSec;

  bool get isSynced => anchorMs != null;

  /// Seconds into the video for a wall-clock moment, or null if not synced
  /// or the moment falls outside the recording.
  int? secondsAt(DateTime moment) {
    if (anchorMs == null) return null;
    final s = (moment.millisecondsSinceEpoch - anchorMs!) ~/ 1000;
    if (s < 0 || (durationSec != null && s > durationSec!)) return null;
    return s;
  }

  /// Where [e] is in the video, or null if it has no trustworthy time.
  int? secondsFor(GameEvent e) => e.untimed ? null : secondsAt(e.at);

  /// The wall-clock moment shown [seconds] into the video (needs a sync).
  DateTime momentAt(double seconds) =>
      DateTime.fromMillisecondsSinceEpoch(anchorMs! + (seconds * 1000).round());

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'videoId': videoId,
        'title': title,
        'anchorMs': anchorMs,
        if (durationSec != null) 'durationSec': durationSec,
      };

  factory VideoLink.fromJson(Map<String, dynamic> j) => VideoLink(
        id: j['id'] as String,
        url: j['url'] as String,
        videoId: j['videoId'] as String,
        title: j['title'] as String?,
        anchorMs: (j['anchorMs'] as num?)?.toInt(),
        durationSec: (j['durationSec'] as num?)?.toInt(),
      );
}

/// The synced video among [videos] that covers [moment]: the latest one whose
/// recording started at or before it (and hadn't ended).
VideoLink? videoCovering(Iterable<VideoLink> videos, DateTime moment) {
  VideoLink? best;
  for (final v in videos) {
    if (v.secondsAt(moment) == null) continue;
    if (best == null || v.anchorMs! > best.anchorMs!) best = v;
  }
  return best;
}
