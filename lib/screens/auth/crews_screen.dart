import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../cloud/cloud_service.dart';
import '../../cloud/session.dart';
import '../../data/backup_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';
import '../settings/crew_settings.dart';

/// Signed in: open one of your crews, join one with a code, or start one.
class CrewsScreen extends StatefulWidget {
  const CrewsScreen({super.key, required this.session});
  final Session session;

  @override
  State<CrewsScreen> createState() => _CrewsScreenState();
}

class _CrewsScreenState extends State<CrewsScreen> {
  late Future<List<CrewRef>> _crews;
  late final TextEditingController _code;
  final _crewName = TextEditingController(text: 'Nong9 Live');
  bool _hasPhoneData = false;
  bool _bringPhoneData = true;
  bool _busy = false;
  String? _error;

  Session get _session => widget.session;
  CloudService get _cloud => _session.cloud;

  @override
  void initState() {
    super.initState();
    _code = TextEditingController(text: _session.pendingJoinCode ?? '');
    _crews = _cloud.myCrews();
    _session.localStore().then((s) {
      if (mounted) setState(() => _hasPhoneData = !s.isEmpty);
    });
  }

  @override
  void dispose() {
    _code.dispose();
    _crewName.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on CrewException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on FirebaseException catch (e) {
      final msg = switch (e.code) {
        'permission-denied' => "That didn't work: the code may be old. Ask your crew's admin for the current one.",
        'unavailable' => 'No connection right now. Try again when you have signal.',
        _ => e.message ?? e.code,
      };
      if (mounted) setState(() => _error = msg);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _join() {
    if (_code.text.trim().length < 6) {
      setState(() => _error = 'Invite codes are 6 characters.');
      return;
    }
    _run(() async {
      final crew = await _cloud.joinCrew(_code.text);
      await _session.openCrew(crew, joinedWith: _code.text);
    });
  }

  void _create() {
    final name = _crewName.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give your crew a name.');
      return;
    }
    _run(() async {
      final seed = _hasPhoneData && _bringPhoneData
          ? await BackupService.buildBackup(await _session.localStore())
          : null;
      final crew = await _cloud.createCrew(name);
      await _session.openCrew(crew, seed: seed);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final invited = _session.pendingJoinCode != null;
    final joinCard = _JoinCard(code: _code, busy: _busy, onJoin: _join, highlighted: invited);
    return Scaffold(
      appBar: AppBar(
        title: Text('Hi, ${_cloud.displayName.split(' ').first}'),
        actions: [
          TextButton(onPressed: _busy ? null : () => confirmSignOut(context, _session), child: const Text('Sign out')),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
            children: [
              if (_session.notice != null)
                Card(
                  color: AppColors.foul.withValues(alpha: 0.15),
                  child: ListTile(leading: const Icon(Icons.info_outline_rounded), title: Text(_session.notice!)),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Card(
                    color: AppColors.loss.withValues(alpha: 0.12),
                    child: ListTile(
                      leading: const Icon(Icons.error_outline_rounded, color: AppColors.loss),
                      title: Text(_error!),
                    ),
                  ),
                ),
              if (invited) ...[const SectionHeader('Join your crew'), joinCard],
              FutureBuilder<List<CrewRef>>(
                future: _crews,
                builder: (context, snap) {
                  final crews = snap.data ?? const <CrewRef>[];
                  if (snap.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (crews.isEmpty) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SectionHeader('Your crews'),
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (final c in crews)
                              ListTile(
                                leading: const CircleAvatar(child: Text('🏀')),
                                title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                trailing: const Icon(Icons.chevron_right_rounded),
                                onTap: _busy ? null : () => _run(() => _session.openCrew(c)),
                              ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
              if (!invited) ...[const SectionHeader('Join a crew'), joinCard],
              if (!_cloud.isGuest) ...[
                const SectionHeader('Start a new crew'),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          "You'll be the admin: you invite people and choose who can keep score.",
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _crewName,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(hintText: 'Crew name'),
                        ),
                        if (_hasPhoneData)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: _bringPhoneData,
                            onChanged: (v) => setState(() => _bringPhoneData = v ?? false),
                            title: const Text(
                              'Bring the players and games already on this phone',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: _busy ? null : _create,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Create crew'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (_busy)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                ),
              const SizedBox(height: 16),
              Center(
                child: TextButton(
                  onPressed: _busy ? null : _session.useLocal,
                  child: const Text('Use on this phone only instead'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _JoinCard extends StatelessWidget {
  const _JoinCard({required this.code, required this.busy, required this.onJoin, required this.highlighted});
  final TextEditingController code;
  final bool busy;
  final VoidCallback onJoin;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      shape: highlighted
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: AppColors.orange, width: 2),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Got an invite code from your crew?', style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 12),
            TextField(
              controller: code,
              textCapitalization: TextCapitalization.characters,
              textAlign: TextAlign.center,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9]'))],
              style: const TextStyle(
                fontFamily: displayFont,
                fontWeight: FontWeight.w800,
                fontSize: 28,
                letterSpacing: 6,
              ),
              decoration: const InputDecoration(hintText: 'ABC234', counterText: ''),
              onSubmitted: (_) => onJoin(),
            ),
            const SizedBox(height: 8),
            FilledButton(onPressed: busy ? null : onJoin, child: const Text('Join crew')),
          ],
        ),
      ),
    );
  }
}
