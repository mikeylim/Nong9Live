import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_store.dart';
import '../../models/game.dart';
import '../../models/team.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// Make or change a set team: name, jersey color and players.
class TeamEditScreen extends StatefulWidget {
  const TeamEditScreen({super.key, this.existing});
  final Team? existing;

  @override
  State<TeamEditScreen> createState() => _TeamEditScreenState();
}

class _TeamEditScreenState extends State<TeamEditScreen> {
  late final TextEditingController _name;
  late int _color;
  late final List<String> _players;

  AppStore get _store => context.read<AppStore>();

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _color = e.colorValue;
      _name = TextEditingController(text: e.name);
      _players = [...e.playerIds];
    } else {
      // Start from a jersey color no current team uses yet.
      final used = _store.teams.map((t) => t.colorValue).toSet();
      final preset = teamColorPresets.firstWhere(
        (c) => !used.contains(c.$2.toARGB32()),
        orElse: () => teamColorPresets.first,
      );
      _color = preset.$2.toARGB32();
      _name = TextEditingController(text: preset.$1);
      _players = [];
    }
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickColor() async {
    final picked = await pickTeamColor(context, current: Color(_color));
    if (picked == null) return;
    setState(() {
      final named = _name.text.trim();
      if (named.isEmpty || teamColorPresets.any((c) => c.$1 == named)) _name.text = picked.$1;
      _color = picked.$2.toARGB32();
    });
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final t = widget.existing ?? Team(id: newId(), name: name, colorValue: _color);
    t
      ..name = name
      ..colorValue = _color
      ..playerIds = [..._players];
    _store.saveTeam(t);
    Navigator.pop(context);
  }

  Future<void> _delete() async {
    final t = widget.existing!;
    final played = _store.teamHasGames(t.id);
    final ok = await confirm(
      context,
      title: played ? 'Retire ${t.name}?' : 'Delete ${t.name}?',
      message: played
          ? 'It has played, so it moves to Past teams with its record. Its players become free to join another team.'
          : 'The team is removed. Its players stay on the roster.',
      confirmLabel: played ? 'Retire' : 'Delete',
      destructive: !played,
    );
    if (!ok || !mounted) return;
    _store.deleteTeam(t.id);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final cs = Theme.of(context).colorScheme;
    final color = Color(_color);
    final onColor = ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : const Color(0xFF15171F);
    final existing = widget.existing;
    // Players on this team first, then everyone else by name.
    final everyone = store.players.toList()
      ..sort((a, b) {
        final ia = _players.contains(a.id) ? 0 : 1, ib = _players.contains(b.id) ? 0 : 1;
        return ia != ib ? ia - ib : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    return Scaffold(
      appBar: AppBar(
        title: Text(existing == null ? 'New team' : 'Edit team'),
        actions: [
          if (existing != null)
            IconButton(
              tooltip: store.teamHasGames(existing.id) ? 'Retire team' : 'Delete team',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: _delete,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
        children: [
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: _pickColor,
                  child: Container(
                    height: 56,
                    color: color,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Icon(Icons.palette_rounded, color: onColor),
                        const SizedBox(width: 10),
                        Text(
                          'Jersey color',
                          style: TextStyle(color: onColor, fontWeight: FontWeight.w800),
                        ),
                        const Spacer(),
                        Text('Change', style: TextStyle(color: onColor.withValues(alpha: 0.8))),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    controller: _name,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Team name', hintText: 'e.g. Black'),
                  ),
                ),
              ],
            ),
          ),
          SectionHeader('Players · ${_players.length}', padding: const EdgeInsets.fromLTRB(4, 20, 0, 6)),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              'A player is on one team at a time. Picking someone from another team moves them here.',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
          ),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final p in everyone)
                  Builder(
                    builder: (context) {
                      final other = store.teamOf(p.id);
                      final elsewhere = other != null && other.id != existing?.id;
                      final picked = _players.contains(p.id);
                      return CheckboxListTile(
                        value: picked,
                        onChanged: (v) => setState(() => v == true ? _players.add(p.id) : _players.remove(p.id)),
                        secondary: PlayerAvatar(player: p, size: 38),
                        title: Text(p.displayName, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: elsewhere
                            ? Row(
                                children: [
                                  TeamSwatch(color: other.color, size: 10),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      picked ? 'Moves from ${other.name}' : 'On ${other.name}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              )
                            : (p.positionLabel.isEmpty ? null : Text(p.positionLabel)),
                        activeColor: AppColors.orange,
                        controlAffinity: ListTileControlAffinity.trailing,
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            icon: const Icon(Icons.check_rounded),
            label: Text(existing == null ? 'Create team' : 'Save'),
            onPressed: _name.text.trim().isEmpty ? null : _save,
          ),
        ),
      ),
    );
  }
}
