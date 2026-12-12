/// A YouTube recording of a game (older runs may still have run-level ones).
class VideoLink {
  VideoLink({
    required this.id,
    required this.url,
    required this.videoId,
    this.title,
    this.anchorMs,
  });

  final String id;
  String url;
  String videoId;
  String? title;

  /// Wall-clock time (epoch ms) that corresponds to 0:00 in the video.
  /// Set by "syncing" the video to a game: once known, every play logged in
  /// the app can jump to its exact moment in the recording.
  int? anchorMs;

  bool get isSynced => anchorMs != null;

  /// Seconds into the video for a wall-clock moment, or null if not synced
  /// or the moment is before the recording started.
  int? secondsAt(DateTime moment) {
    if (anchorMs == null) return null;
    final s = (moment.millisecondsSinceEpoch - anchorMs!) ~/ 1000;
    return s < 0 ? null : s;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'videoId': videoId,
        'title': title,
        'anchorMs': anchorMs,
      };

  factory VideoLink.fromJson(Map<String, dynamic> j) => VideoLink(
        id: j['id'] as String,
        url: j['url'] as String,
        videoId: j['videoId'] as String,
        title: j['title'] as String?,
        anchorMs: (j['anchorMs'] as num?)?.toInt(),
      );
}
