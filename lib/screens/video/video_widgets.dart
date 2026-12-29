import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../../data/app_store.dart' show newId;
import '../../logic/youtube.dart';
import '../../models/video_link.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// The YouTube player. In a browser it takes every tap on its spot, even one
/// meant for a menu or sheet in front of it, so it's shielded while one is open.
class GameVideoPlayer extends StatelessWidget {
  const GameVideoPlayer({super.key, required this.controller});
  final YoutubePlayerController controller;

  @override
  Widget build(BuildContext context) {
    final covered = !(ModalRoute.isCurrentOf(context) ?? true);
    return Stack(
      children: [
        YoutubePlayer(controller: controller, aspectRatio: 16 / 9),
        if (kIsWeb && covered) Positioned.fill(child: PointerInterceptor(child: const SizedBox.expand())),
      ],
    );
  }
}

extension VideoJump on YoutubePlayerController {
  /// Goes to [seconds]. Use this, not `seekTo`: in a browser the package (6.0.2 to 6.0.4, its last) can't pass on a
  /// command with two values, and drops it without a word.
  Future<void> jumpTo(double seconds) async {
    if (!kIsWeb) return seekTo(seconds: seconds, allowSeekAhead: true);
    await currentTime; // waits until the player can take commands
    await webViewController.runJavaScript('player.seekTo($seconds)');
  }
}

/// Asks for a YouTube link (prefilled from the clipboard). Null if cancelled.
Future<VideoLink?> promptVideoLink(BuildContext context, {String titleHint = 'Title (optional)'}) async {
  final urlC = TextEditingController();
  final titleC = TextEditingController();
  final clip = await Clipboard.getData(Clipboard.kTextPlain);
  if (clip?.text != null && parseYoutubeId(clip!.text!) != null) urlC.text = clip.text!.trim();
  if (!context.mounted) return null;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final id = parseYoutubeId(urlC.text);
        return AlertDialog(
          title: const Text('Add YouTube video'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlC,
                autofocus: urlC.text.isEmpty,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  hintText: 'https://youtu.be/...',
                  prefixIcon: const Icon(Icons.link_rounded),
                  errorText: urlC.text.isNotEmpty && id == null ? "That doesn't look like a YouTube link" : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: titleC,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(hintText: titleHint),
              ),
              if (id != null) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Image.network(
                      youtubeThumbnail(id),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const ColoredBox(color: Colors.black26),
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: id == null ? null : () => Navigator.pop(ctx, true), child: const Text('Add')),
          ],
        );
      },
    ),
  );
  if (ok != true) return null;
  return VideoLink(
    id: newId(),
    url: urlC.text.trim(),
    videoId: parseYoutubeId(urlC.text)!,
    title: titleC.text.trim().isEmpty ? null : titleC.text.trim(),
  );
}

/// Dashed-feel prompt to add a video.
class AddVideoPlaceholder extends StatelessWidget {
  const AddVideoPlaceholder({super.key, required this.onTap, required this.title, required this.subtitle});
  final VoidCallback onTap;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: cs.outline, width: 1.2),
        ),
        child: Row(
          children: [
            const Icon(Icons.smart_display_rounded, color: Color(0xFFFF0033), size: 34),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A video with its thumbnail, sync state and a menu (open in YouTube, and
/// for scorekeepers rename / remove / [extraActions]).
class VideoCard extends StatelessWidget {
  const VideoCard({
    super.key,
    required this.video,
    required this.onWatch,
    required this.canEdit,
    required this.onRename,
    required this.onRemove,
    this.fallbackTitle = 'Game video',
    this.extraActions = const [],
  });

  final VideoLink video;
  final VoidCallback onWatch;
  final bool canEdit;
  final ValueChanged<String?> onRename;
  final VoidCallback onRemove;
  final String fallbackTitle;
  final List<(String label, VoidCallback action)> extraActions;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onWatch,
        child: Row(
          children: [
            SizedBox(
              width: 136,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.network(
                      youtubeThumbnail(video.videoId),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        color: Colors.black,
                        alignment: Alignment.center,
                        child: const Icon(Icons.smart_display_rounded, color: Colors.white38),
                      ),
                    ),
                    const Center(child: Icon(Icons.play_circle_fill_rounded, size: 40, color: Colors.white)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    video.title ?? fallbackTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                  const SizedBox(height: 4),
                  video.isSynced
                      ? const Pill('SYNCED', color: AppColors.win, icon: Icons.link_rounded)
                      : Pill('NOT SYNCED', color: cs.onSurfaceVariant),
                ],
              ),
            ),
            PopupMenuButton<int>(
              icon: Icon(Icons.more_vert_rounded, color: cs.onSurfaceVariant),
              onSelected: (i) async {
                switch (i) {
                  case 0:
                    await launchUrl(Uri.parse(youtubeWatchUrl(video.videoId)), mode: LaunchMode.externalApplication);
                  case 1:
                    final c = TextEditingController(text: video.title ?? '');
                    final t = await showDialog<String>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Video title'),
                        content: TextField(controller: c, autofocus: true),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
                        ],
                      ),
                    );
                    if (t != null) onRename(t.trim().isEmpty ? null : t.trim());
                  case 2:
                    if (context.mounted &&
                        await confirm(context, title: 'Remove video?', confirmLabel: 'Remove', destructive: true)) {
                      onRemove();
                    }
                  default:
                    extraActions[i - 3].$2();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 0, child: Text('Open in YouTube')),
                if (canEdit) ...[
                  for (var i = 0; i < extraActions.length; i++)
                    PopupMenuItem(value: i + 3, child: Text(extraActions[i].$1)),
                  const PopupMenuItem(value: 1, child: Text('Rename')),
                  const PopupMenuItem(value: 2, child: Text('Remove')),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
