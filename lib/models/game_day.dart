import 'video_link.dart';

export 'video_link.dart';

/// One run / session: a date, who showed up, the games played and videos.
class GameDay {
  GameDay({
    required this.id,
    required this.date,
    this.location,
    this.notes,
    List<String>? attendeeIds,
    List<VideoLink>? videos,
    DateTime? createdAt,
  })  : attendeeIds = attendeeIds ?? <String>[],
        videos = videos ?? <VideoLink>[],
        createdAt = createdAt ?? DateTime.now();

  final String id;
  DateTime date;
  String? location;
  String? notes;
  List<String> attendeeIds;
  List<VideoLink> videos;
  final DateTime createdAt;

  /// The synced video that best covers [moment]: the latest one whose
  /// recording started at or before it.
  VideoLink? videoFor(DateTime moment) {
    VideoLink? best;
    for (final v in videos) {
      final s = v.secondsAt(moment);
      if (s == null) continue;
      if (best == null || v.anchorMs! > best.anchorMs!) best = v;
    }
    return best;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date.toIso8601String(),
        'location': location,
        'notes': notes,
        'attendeeIds': attendeeIds,
        'videos': videos.map((v) => v.toJson()).toList(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory GameDay.fromJson(Map<String, dynamic> j) => GameDay(
        id: j['id'] as String,
        date: DateTime.parse(j['date'] as String),
        location: j['location'] as String?,
        notes: j['notes'] as String?,
        attendeeIds: ((j['attendeeIds'] as List?) ?? []).cast<String>(),
        videos: ((j['videos'] as List?) ?? [])
            .map((v) => VideoLink.fromJson((v as Map).cast<String, dynamic>()))
            .toList(),
        createdAt: DateTime.tryParse(j['createdAt'] as String? ?? ''),
      );
}
