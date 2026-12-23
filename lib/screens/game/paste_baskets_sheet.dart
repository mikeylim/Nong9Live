import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../data/app_store.dart';
import '../../logic/basket_list.dart';
import '../../logic/basket_log.dart';
import '../../models/game.dart';
import '../../models/game_event.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/teams_sheet.dart';

/// Reads a whole list of baskets at once ("0:35 Taehan 2 (Dohyun)" per line)
/// and shows what it understood before anything is added. Null if closed.
Future<BasketList?> showPasteBaskets(BuildContext context, String gameId) async {
  var start = '';
  try {
    start = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
  } catch (_) {
    // Not allowed to look at the clipboard: they can still paste it.
  }
  if (!context.mounted) return null;
  return showModalBottomSheet<BasketList>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _PasteSheet(gameId: gameId, clipboard: start),
  );
}

class _PasteSheet extends StatefulWidget {
  const _PasteSheet({required this.gameId, required this.clipboard});
  final String gameId;
  final String clipboard;

  @override
  State<_PasteSheet> createState() => _PasteSheetState();
}

class _PasteSheetState extends State<_PasteSheet> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Only something that looks like a list; people copy all sorts of things.
    final store = context.read<AppStore>();
    final g = store.game(widget.gameId);
    if (g != null && _read(store, g, widget.clipboard).lines.length > 1) _text.text = widget.clipboard.trim();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  BasketList _read(AppStore store, Game g, String text) {
    final log = BasketLog(store, g);
    return BasketList.parse(text, game: g, players: store.players, existing: log.baskets.map(log.editOf).toList());
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final g = store.game(widget.gameId);
    if (g == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final list = _read(store, g, _text.text);
    final count = list.baskets.length;
    Widget note(IconData icon, Color color, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ],
      ),
    );
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 12 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Paste your list', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              'One basket per line: time, who scored, points, and the assist in brackets.',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 10),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _text,
                      minLines: 5,
                      maxLines: 9,
                      keyboardType: TextInputType.multiline,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(hintText: '0:35 Jay 2 (Sam)\n2:35 Chris 3\n4:34 Sam 2'),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 10),
                    for (final w in list.warnings) note(Icons.warning_amber_rounded, AppColors.orange, w),
                    for (final l in list.lines)
                      if (l.problem != null)
                        note(Icons.error_outline_rounded, AppColors.loss, '${l.line}\n${l.problem}')
                      else
                        _basketRow(store, g, l, cs),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 8,
              children: [
                TextButton(onPressed: () => showTeamsSheet(context, g.id), child: const Text('Edit line-ups')),
                FilledButton(
                  onPressed: count > 0 && !list.hasProblems ? () => Navigator.pop(context, list) : null,
                  child: Text(
                    list.hasProblems
                        ? 'Fix the red lines first'
                        : count == 0
                        ? 'Add baskets'
                        : 'Add $count basket${count == 1 ? '' : 's'}',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _basketRow(AppStore store, Game g, ListedBasket l, ColorScheme cs) {
    final b = l.basket!;
    final assist = store.player(b.assistId);
    return Opacity(
      opacity: l.alreadyIn ? 0.5 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(l.alreadyIn ? Icons.remove_rounded : Icons.check_rounded, size: 18, color: AppColors.win),
            const SizedBox(width: 8),
            TeamSwatch(color: g.teams[b.team!].color, size: 14),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text:
                          '${store.player(b.playerId)?.displayName} · '
                          '${b.type == EventType.ftMade ? 'FT' : '${g.rules.pointsFor(b.type)} pts'}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (assist != null) TextSpan(text: '  assist ${assist.displayName}'),
                    if (l.alreadyIn) const TextSpan(text: '  already in'),
                  ],
                ),
              ),
            ),
            Text(l.line.split(RegExp(r'\s+')).first, style: TextStyle(color: cs.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}
