import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../cloud/checkins.dart';
import '../../data/app_store.dart';
import '../../logic/format.dart';
import '../../models/player.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// Returns photo bytes, or null if cancelled.
typedef PhotoSource = Future<Uint8List?> Function(ImageSource source);

Future<Uint8List?> _pickWithImagePicker(ImageSource source) async {
  final x = await ImagePicker().pickImage(
    source: source,
    maxWidth: 1600,
    maxHeight: 1600,
    imageQuality: 90,
    preferredCameraDevice: CameraDevice.rear,
  );
  return x?.readAsBytes();
}

/// Game-day photos of everyone at a run (front and back), for the AI that
/// reads game videos. Admins and scorekeepers only.
class CheckinScreen extends StatefulWidget {
  const CheckinScreen({super.key, required this.dayId, required this.service, this.photoSource});
  final String dayId;
  final CheckinService service;

  /// For tests; defaults to the camera / gallery.
  final PhotoSource? photoSource;

  @override
  State<CheckinScreen> createState() => _CheckinScreenState();
}

class _CheckinScreenState extends State<CheckinScreen> {
  late final Stream<Map<String, CheckinPhoto>> _photos = widget.service.watchDay(widget.dayId);
  final _busy = <String>{};

  PhotoSource get _source => widget.photoSource ?? _pickWithImagePicker;

  Future<void> _capture(Player p, CheckinView view, ImageSource source) async {
    final id = checkinId(widget.dayId, p.id, view);
    try {
      final bytes = await _source(source);
      if (bytes == null) return;
      setState(() => _busy.add(id));
      await widget.service.add(gameDayId: widget.dayId, playerId: p.id, view: view, photo: bytes);
    } catch (e) {
      if (mounted) toast(context, 'Could not save that photo: $e');
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _open(Player p, CheckinPhoto photo) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PhotoSheet(player: p, photo: photo, service: widget.service),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'retake':
        await _capture(p, photo.view, ImageSource.camera);
      case 'gallery':
        await _capture(p, photo.view, ImageSource.gallery);
      case 'delete':
        await widget.service.delete(photo);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final day = store.gameDay(widget.dayId);
    final cs = Theme.of(context).colorScheme;
    if (day == null) return const Scaffold(body: EmptyState(emoji: '🤷', title: 'Run not found'));
    // Team by team (handy for lining a team up), then by name.
    final teams = store.teams;
    int teamIndex(Player p) {
      final i = teams.indexWhere((t) => t.playerIds.contains(p.id));
      return i < 0 ? teams.length : i;
    }

    final players = day.attendeeIds.map(store.player).whereType<Player>().toList()
      ..sort((a, b) {
        final c = teamIndex(a).compareTo(teamIndex(b));
        return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    return Scaffold(
      appBar: AppBar(title: const Text('Check-in photos')),
      body: StreamBuilder<Map<String, CheckinPhoto>>(
        stream: _photos,
        builder: (context, snap) {
          if (snap.hasError) {
            return EmptyState(emoji: '⚠️', title: 'Could not load photos', message: '${snap.error}');
          }
          final photos = snap.data ?? const <String, CheckinPhoto>{};
          CheckinPhoto? photoOf(Player p, CheckinView v) => photos[checkinId(day.id, p.id, v)];
          final done = players.where((p) => CheckinView.values.every((v) => photoOf(p, v) != null)).length;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.photo_camera_rounded, color: AppColors.orange),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Before the first game, take a full-body photo of each player from the front and '
                          'the back, shoes visible. It helps the AI tell players apart in game videos.\n'
                          'Only admins and scorekeepers can see these. They are deleted after '
                          '${CheckinService.keepFor.inDays} days. Long-press a box to use a photo you already took.',
                          style: TextStyle(color: cs.onSurfaceVariant, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (players.isEmpty)
                const EmptyState(
                  emoji: '🧍',
                  title: 'No players at this run yet',
                  message: "Add who's here first (tap the players on the run's page).",
                )
              else ...[
                Row(
                  children: [
                    Text(
                      '$done of ${players.length} players done',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                    ),
                    const Spacer(),
                    if (done == players.length) const Icon(Icons.check_circle_rounded, color: AppColors.win),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(value: done / players.length, minHeight: 8),
                ),
                const SizedBox(height: 12),
                for (final (i, p) in players.indexed) ...[
                  if (teams.isNotEmpty && (i == 0 || teamIndex(players[i - 1]) != teamIndex(p)))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
                      child: Row(
                        children: [
                          if (teamIndex(p) < teams.length) ...[
                            TeamSwatch(color: teams[teamIndex(p)].color, size: 14),
                            const SizedBox(width: 8),
                          ],
                          Text(
                            teamIndex(p) < teams.length ? teams[teamIndex(p)].name : 'No team',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                    ),
                  _PlayerRow(
                    player: p,
                    slots: [
                      for (final v in CheckinView.values)
                        _Slot(
                          view: v,
                          photo: photoOf(p, v),
                          busy: _busy.contains(checkinId(day.id, p.id, v)),
                          onTap: () {
                            final photo = photoOf(p, v);
                            photo == null ? _capture(p, v, ImageSource.camera) : _open(p, photo);
                          },
                          onLongPress: () => _capture(p, v, ImageSource.gallery),
                        ),
                    ],
                  ),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}

class _PlayerRow extends StatelessWidget {
  const _PlayerRow({required this.player, required this.slots});
  final Player player;
  final List<_Slot> slots;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final missing = [for (final s in slots) if (s.photo == null) s.view.label.toLowerCase()];
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          children: [
            PlayerAvatar(player: player, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(player.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  const SizedBox(height: 2),
                  missing.isEmpty
                      ? const Text('Done', style: TextStyle(color: AppColors.win, fontWeight: FontWeight.w700))
                      : Text('Needs ${missing.join(' & ')}', style: TextStyle(color: cs.onSurfaceVariant)),
                ],
              ),
            ),
            for (final s in slots) ...[const SizedBox(width: 8), s],
          ],
        ),
      ),
    );
  }
}

class _Slot extends StatelessWidget {
  const _Slot({
    required this.view,
    required this.photo,
    required this.busy,
    required this.onTap,
    required this.onLongPress,
  });
  final CheckinView view;
  final CheckinPhoto? photo;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = photo;
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: '${view.label} photo${p == null ? ', not taken' : ''}',
      onTap: busy ? null : onTap,
      onLongPress: busy ? null : onLongPress,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: busy ? null : onTap,
        onLongPress: busy ? null : onLongPress,
        child: SizedBox(
          width: 58,
          height: 78,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (p != null)
                  Image.memory(p.thumb, fit: BoxFit.cover, gaplessPlayback: true)
                else
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: cs.outlineVariant, width: 1.5),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add_a_photo_rounded, size: 20, color: cs.onSurfaceVariant),
                        const SizedBox(height: 4),
                        Text(view.label, style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                      ],
                    ),
                  ),
                if (p != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      color: Colors.black54,
                      padding: const EdgeInsets.symmetric(vertical: 1),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(view.label, style: const TextStyle(color: Colors.white, fontSize: 10)),
                          if (p.uploading) ...[
                            const SizedBox(width: 3),
                            const Icon(Icons.cloud_upload_outlined, size: 11, color: Colors.white),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (busy)
                  const ColoredBox(
                    color: Colors.black38,
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                      ),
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

/// A taken photo: big preview, then retake / replace / delete.
class _PhotoSheet extends StatelessWidget {
  const _PhotoSheet({required this.player, required this.photo, required this.service});
  final Player player;
  final CheckinPhoto photo;
  final CheckinService service;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${player.name} · ${photo.view.label}', style: Theme.of(context).textTheme.titleLarge),
            Text(
              photo.uploading
                  ? 'Saved on this phone. Uploads when there is signal.'
                  : 'Taken ${formatTime(photo.takenAt.toLocal())}',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: FutureBuilder<Uint8List?>(
                  future: service.full(photo),
                  builder: (context, snap) => Image.memory(
                    snap.data ?? photo.thumb,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    icon: const Icon(Icons.photo_camera_rounded),
                    label: const Text('Retake'),
                    onPressed: () => Navigator.pop(context, 'retake'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.photo_library_rounded),
                    label: const Text('Gallery'),
                    onPressed: () => Navigator.pop(context, 'gallery'),
                  ),
                ),
              ],
            ),
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: AppColors.loss),
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('Delete photo'),
              onPressed: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The entry on a run's page: how many players have check-in photos.
class CheckinTile extends StatelessWidget {
  const CheckinTile({super.key, required this.dayId, required this.attendees, required this.service});
  final String dayId;
  final int attendees;
  final CheckinService service;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Map<String, CheckinPhoto>>(
      stream: service.watchDay(dayId),
      builder: (context, snap) {
        final photos = snap.data?.values ?? const <CheckinPhoto>[];
        final byPlayer = <String, int>{};
        for (final p in photos) {
          byPlayer[p.playerId] = (byPlayer[p.playerId] ?? 0) + 1;
        }
        final done = byPlayer.values.where((n) => n >= CheckinView.values.length).length;
        return Card(
          child: ListTile(
            leading: const Icon(Icons.photo_camera_front_rounded, color: AppColors.orange),
            title: const Text('Check-in photos', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(
              snap.hasData ? '$done of $attendees players · helps the AI read game videos' : 'For the AI that reads game videos',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => CheckinScreen(dayId: dayId, service: service)),
            ),
          ),
        );
      },
    );
  }
}
