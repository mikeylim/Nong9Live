import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
  // Minutes and seconds have a box each: number keyboards often have no colon.
  final _min = TextEditingController();
  final _sec = TextEditingController();
  final _minFocus = FocusNode();
  final _secFocus = FocusNode();
  String _minBefore = '';
  String? _added;

  static String _format(double? sec) => sec == null ? '' : formatVideoTime(sec.floor());

  @override
  void initState() {
    super.initState();
    _showTime(e.sec?.floor());
  }

  @override
  void dispose() {
    _min.dispose();
    _sec.dispose();
    _minFocus.dispose();
    _secFocus.dispose();
    super.dispose();
  }

  void _showTime(int? sec) {
    _min.text = _minBefore = sec == null ? '' : '${sec ~/ 60}';
    _sec.text = sec == null ? '' : '${sec % 60}'.padLeft(2, '0');
  }

  /// Goes to a box with what's in it selected, so typing replaces it.
  void _goTo(TextEditingController box, FocusNode focus) {
    focus.requestFocus();
    box.selection = TextSelection(baseOffset: 0, extentOffset: box.text.length);
  }

  void _typedMinutes(String text) {
    var next = false;
    if (text.contains(':')) {
      // Typed or pasted as "5:12" on a keyboard that has a colon.
      final whole = parseVideoTime(text);
      whole != null ? _showTime(whole) : _min.text = text.split(':').first;
      next = true;
    } else {
      next = !_minBefore.startsWith(text) && _minutesDone(text); // not while deleting
    }
    _minBefore = _min.text;
    _typedTime();
    if (next) _goTo(_sec, _secFocus);
  }

  /// Whether another digit can't follow: "5" is all of it in an 8-minute video.
  bool _minutesDone(String text) {
    final length = widget.videoLength;
    final min = int.parse(text);
    return min == 0 || text.length > 2 || (length == null ? text.length == 2 : min * 10 * 60 > length);
  }

  void _typedTime() => setState(() {
    final min = int.tryParse(_min.text), sec = int.tryParse(_sec.text);
    e.sec = sec == null || sec > 59 ? null : (min ?? 0) * 60.0 + sec;
  });

  String? get _timeError {
    final length = widget.videoLength;
    if ((int.tryParse(_sec.text) ?? 0) > 59) return 'Seconds only go up to 59.';
    final at = e.sec ?? (int.tryParse(_min.text) ?? 0) * 60;
    if (length != null && at > length + 1) return 'The video is only ${formatVideoTime(length)} long.';
    return null;
  }

  bool get _needsSeconds => _min.text.isNotEmpty && _sec.text.isEmpty;

  bool get _ready =>
      e.team != null && _timeError == null && !_needsSeconds && (e.sec != null || !widget.timeRequired);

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
      _showTime(null);
    });
    _minFocus.requestFocus();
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
    Widget timeBox(String name, TextEditingController box, FocusNode focus) => SizedBox(
      width: 76,
      child: TextField(
        controller: box,
        focusNode: focus,
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        textInputAction: box == _min ? TextInputAction.next : TextInputAction.done,
        inputFormatters: box == _min
            ? [FilteringTextInputFormatter.allow(RegExp('[0-9:]')), LengthLimitingTextInputFormatter(7)]
            : [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
        decoration: InputDecoration(labelText: name, floatingLabelAlignment: FloatingLabelAlignment.center),
        onTap: () => _goTo(box, focus),
        onChanged: box == _min ? _typedMinutes : (_) => _typedTime(),
        onEditingComplete: box == _min ? () => _goTo(_sec, _secFocus) : null,
      ),
    );
    final timeNote = _timeError ?? (_needsSeconds ? 'Now the seconds.' : null);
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
              const SizedBox(height: 12),
              Row(
                children: [
                  timeBox('Min', _min, _minFocus),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text(':', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  ),
                  timeBox('Sec', _sec, _secFocus),
                  const SizedBox(width: 8),
                  if (paused != null && paused.floor() != e.sec?.floor())
                    Flexible(
                      child: TextButton.icon(
                        icon: const Icon(Icons.pause_circle_outline_rounded),
                        label: Text('Use ${_format(paused)}'),
                        onPressed: () => setState(() {
                          _showTime(paused.floor());
                          e.sec = paused;
                        }),
                      ),
                    ),
                ],
              ),
              if (timeNote != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    timeNote,
                    style: TextStyle(fontSize: 13, color: _timeError == null ? cs.onSurfaceVariant : cs.error),
                  ),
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
