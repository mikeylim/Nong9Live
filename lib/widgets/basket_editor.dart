import 'package:flutter/material.dart';

import '../data/app_store.dart';
import '../logic/basket_log.dart';
import '../logic/youtube.dart';
import '../models/game.dart';
import '../models/game_event.dart';
import '../models/player.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// What came out of [showBasketEditor]: the basket, or "take it out".
class BasketAnswer {
  const BasketAnswer.save(BasketEdit this.basket);
  const BasketAnswer.remove() : basket = null;
  final BasketEdit? basket;
}

/// One basket: when, who scored, 2 or 3, and the assist. Null if closed.
///
/// [pausedAt] is where the video is paused, offered as the time. With
/// [onAddAnother], a new basket can be added without closing the sheet.
Future<BasketAnswer?> showBasketEditor(
  BuildContext context, {
  required Game game,
  required AppStore store,
  required BasketEdit start,
  required String saveLabel,
  String? removeLabel,
  double? pausedAt,
  int? videoLength,
  bool timeRequired = false,
  void Function(BasketEdit)? onAddAnother,
}) => showModalBottomSheet<BasketAnswer>(
  context: context,
  isScrollControlled: true,
  builder: (_) => _BasketEditor(
    game: game,
    store: store,
    start: start,
    saveLabel: saveLabel,
    removeLabel: removeLabel,
    pausedAt: pausedAt,
    videoLength: videoLength,
    timeRequired: timeRequired,
    onAddAnother: onAddAnother,
  ),
);

class _BasketEditor extends StatefulWidget {
  const _BasketEditor({
    required this.game,
    required this.store,
    required this.start,
    required this.saveLabel,
    required this.removeLabel,
    required this.pausedAt,
    required this.videoLength,
    required this.timeRequired,
    required this.onAddAnother,
  });
  final Game game;
  final AppStore store;
  final BasketEdit start;
  final String saveLabel;
  final String? removeLabel;
  final double? pausedAt;
  final int? videoLength;
  final bool timeRequired;
  final void Function(BasketEdit)? onAddAnother;

  @override
  State<_BasketEditor> createState() => _BasketEditorState();
}

class _BasketEditorState extends State<_BasketEditor> {
  late BasketEdit e = widget.start.copy();
  late final _time = TextEditingController(text: _format(e.sec));
  final _timeFocus = FocusNode();
  bool _badTime = false;
  String? _added;

  static String _format(double? sec) => sec == null ? '' : formatVideoTime(sec.floor());

  @override
  void dispose() {
    _time.dispose();
    _timeFocus.dispose();
    super.dispose();
  }

  void _typedTime(String text) => setState(() {
    final sec = parseVideoTime(text);
    _badTime = text.trim().isNotEmpty && sec == null;
    e.sec = sec?.toDouble();
  });

  String? get _timeError {
    if (_badTime) return 'Like 5:12';
    final length = widget.videoLength;
    if (length != null && e.sec != null && e.sec! > length + 1) return 'Video is ${formatVideoTime(length)}';
    return null;
  }

  bool get _ready => e.team != null && _timeError == null && (e.sec != null || !widget.timeRequired);

  void _pick(int team, String? playerId) => setState(() {
    if (e.team != team || e.assistId == playerId) e.assistId = null;
    e
      ..team = team
      ..playerId = playerId;
  });

  void _another() {
    widget.onAddAnother!(e);
    final who = widget.store.player(e.playerId)?.displayName ?? widget.game.teams[e.team!].name;
    setState(() {
      _added = 'Added: $who, ${widget.game.rules.pointsFor(e.type)}${e.sec == null ? '' : ' at ${_format(e.sec)}'}';
      e = BasketEdit();
      _time.clear();
    });
    _timeFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.game;
    final cs = Theme.of(context).colorScheme;
    final paused = widget.pausedAt;
    List<Player> side(int t) => g.teams[t].playerIds.map(widget.store.player).whereType<Player>().toList();
    Widget label(String s) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(
        s,
        style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
      ),
    );
    Widget chips(List<Widget> children) => Wrap(spacing: 6, runSpacing: 6, children: children);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.timeRequired ? 'Time' : 'Time (blank if you don\'t know)',
                style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 132,
                    child: TextField(
                      controller: _time,
                      focusNode: _timeFocus,
                      keyboardType: TextInputType.datetime,
                      decoration: InputDecoration(hintText: '0:35', errorText: _timeError),
                      onChanged: _typedTime,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (paused != null && paused.floor() != e.sec?.floor())
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: TextButton.icon(
                        icon: const Icon(Icons.pause_circle_outline_rounded),
                        label: Text('Use ${_format(paused)}'),
                        onPressed: () => setState(() {
                          _time.text = _format(paused);
                          _badTime = false;
                          e.sec = paused;
                        }),
                      ),
                    ),
                ],
              ),
              if (_added != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '✓ $_added',
                    style: const TextStyle(color: AppColors.win, fontWeight: FontWeight.w700),
                  ),
                ),
              label('Who scored'),
              for (var t = 0; t < 2; t++) ...[
                if (t == 1) const SizedBox(height: 10),
                Row(
                  children: [
                    TeamSwatch(color: g.teams[t].color, size: 14),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        g.teams[t].name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                chips([
                  for (final p in side(t))
                    ChoiceChip(
                      avatar: PlayerAvatar(player: p, size: 22),
                      label: Text(p.displayName),
                      selected: e.playerId == p.id,
                      onSelected: (_) => _pick(t, p.id),
                    ),
                  ChoiceChip(
                    label: const Text('Not sure'),
                    selected: e.team == t && e.playerId == null,
                    onSelected: (_) => _pick(t, null),
                  ),
                ]),
              ],
              label('Points'),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<EventType>(
                  segments: [
                    ButtonSegment(value: EventType.insideMade, label: Text('${g.rules.scoring.insidePoints} pts')),
                    ButtonSegment(value: EventType.outsideMade, label: Text('${g.rules.scoring.outsidePoints} pts')),
                    const ButtonSegment(value: EventType.ftMade, label: Text('FT')),
                  ],
                  selected: {e.type},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => e.type = s.first),
                ),
              ),
              if (e.team case final team?) ...[
                label('Assist'),
                chips([
                  for (final p in side(team).where((p) => p.id != e.playerId))
                    ChoiceChip(
                      avatar: PlayerAvatar(player: p, size: 22),
                      label: Text(p.displayName),
                      selected: e.assistId == p.id,
                      onSelected: (_) => setState(() => e.assistId = p.id),
                    ),
                  ChoiceChip(
                    label: const Text('No assist'),
                    selected: e.assistId == null,
                    onSelected: (_) => setState(() => e.assistId = null),
                  ),
                ]),
              ],
              const SizedBox(height: 18),
              OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                children: [
                  if (widget.removeLabel != null)
                    TextButton(
                      onPressed: () => Navigator.pop(context, const BasketAnswer.remove()),
                      child: Text(widget.removeLabel!),
                    ),
                  if (widget.onAddAnother != null)
                    TextButton(onPressed: _ready ? _another : null, child: const Text('Add & next')),
                  FilledButton.icon(
                    icon: const Icon(Icons.check_rounded),
                    label: Text(widget.saveLabel),
                    onPressed: _ready ? () => Navigator.pop(context, BasketAnswer.save(e)) : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
