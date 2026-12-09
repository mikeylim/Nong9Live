import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../cloud/cloud_service.dart';
import '../../cloud/cloud_sync.dart';
import '../../cloud/session.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common.dart';

/// Top of Settings: the crew you're in (or the offer to start sharing).
class CrewSettingsSection extends StatelessWidget {
  const CrewSettingsSection({super.key, required this.session});
  final Session session;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final crew = session.crew;
    if (crew == null) {
      if (!session.cloud.available) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Card(
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            leading: const Icon(Icons.cloud_upload_rounded, color: AppColors.orange, size: 32),
            title: const Text('Share stats with your crew', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: const Text(
              "Right now everything lives on this phone only. Sign in to keep it in the cloud, "
              'so everyone can see stats on their own phone or the web.',
            ),
            onTap: session.goToCloud,
          ),
        ),
      );
    }
    final role = session.role;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader('Crew', padding: EdgeInsets.fromLTRB(4, 8, 0, 8)),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                leading: const CircleAvatar(child: Text('🏀')),
                title: Text(crew.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(
                  '${session.cloud.displayName} · ${role?.label ?? 'joining…'}',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                trailing: session.sync == null ? null : SyncStatusIcon(sync: session.sync!),
              ),
              if (session.isAdmin)
                ListTile(
                  leading: const Icon(Icons.person_add_alt_1_rounded),
                  title: const Text('Invite people', style: TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: const Text('Share a code or a link'),
                  onTap: () => showInviteSheet(context, session),
                ),
              ListTile(
                leading: const Icon(Icons.groups_rounded),
                title: const Text('Members & roles', style: TextStyle(fontWeight: FontWeight.w600)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () =>
                    Navigator.push(context, MaterialPageRoute(builder: (_) => CrewMembersScreen(session: session))),
              ),
              ListTile(
                leading: const Icon(Icons.swap_horiz_rounded),
                title: const Text('Switch crew', style: TextStyle(fontWeight: FontWeight.w600)),
                onTap: () {
                  Navigator.popUntil(context, (r) => r.isFirst);
                  session.switchCrew();
                },
              ),
              ListTile(
                leading: const Icon(Icons.logout_rounded),
                title: const Text('Sign out', style: TextStyle(fontWeight: FontWeight.w600)),
                onTap: () async {
                  if (await confirm(context, title: 'Sign out?', confirmLabel: 'Sign out') && context.mounted) {
                    Navigator.popUntil(context, (r) => r.isFirst);
                    await session.signOut();
                  }
                },
              ),
            ],
          ),
        ),
        if (role == CrewRole.member)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Text(
              "You can see everything. To create runs, keep score or edit players, ask an admin to make you a scorekeeper.",
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
          ),
      ],
    );
  }
}

/// Small cloud icon showing whether the crew's data is live.
class SyncStatusIcon extends StatelessWidget {
  const SyncStatusIcon({super.key, required this.sync, this.size = 22});
  final CloudSync sync;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: sync.status,
      builder: (context, status, _) {
        final (icon, color, tip) = switch (status) {
          SyncStatus.live => (Icons.cloud_done_rounded, AppColors.win, 'Synced'),
          SyncStatus.offline => (
            Icons.cloud_off_rounded,
            Theme.of(context).colorScheme.onSurfaceVariant,
            'Offline: changes are saved and will sync when you reconnect',
          ),
          SyncStatus.connecting => (
            Icons.cloud_sync_rounded,
            Theme.of(context).colorScheme.onSurfaceVariant,
            'Connecting…',
          ),
          SyncStatus.error => (Icons.cloud_off_rounded, AppColors.loss, 'Sync problem: ${sync.lastError ?? 'unknown'}'),
        };
        return Tooltip(
          message: tip,
          triggerMode: TooltipTriggerMode.tap,
          child: Icon(icon, color: color, size: size),
        );
      },
    );
  }
}

Future<void> showInviteSheet(BuildContext context, Session session) {
  final crew = session.crew!;
  return showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => _InviteSheet(session: session, crew: crew),
  );
}

class _InviteSheet extends StatefulWidget {
  const _InviteSheet({required this.session, required this.crew});
  final Session session;
  final CrewRef crew;

  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  late Future<String?> _code = widget.session.cloud.inviteCode(widget.crew.id);

  @override
  Widget build(BuildContext context) {
    final cloud = widget.session.cloud;
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: FutureBuilder<String?>(
          future: _code,
          builder: (context, snap) {
            final code = snap.data;
            if (snap.connectionState != ConnectionState.done) {
              return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
            }
            if (code == null) {
              return Text(snap.hasError ? 'Could not load the invite code: ${snap.error}' : 'No invite code yet.');
            }
            final link = cloud.inviteLink(code);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Invite to ${widget.crew.name}', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                Text(
                  'Anyone with this code or link can join as a member (view only). '
                  'You can make them a scorekeeper afterwards.',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                Center(
                  child: SelectableText(
                    code,
                    style: const TextStyle(
                      fontFamily: displayFont,
                      fontWeight: FontWeight.w900,
                      fontSize: 44,
                      letterSpacing: 8,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Share invite link'),
                  onPressed: () => SharePlus.instance.share(
                    ShareParams(
                      text: 'Join ${widget.crew.name} on Nong9 Live 🏀\n$link\n(or enter code $code in the app)',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Copy code'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    toast(context, 'Code copied');
                  },
                ),
                TextButton(
                  onPressed: () async {
                    final ok = await confirm(
                      context,
                      title: 'Make a new code?',
                      message: 'The current code and link stop working. People already in the crew stay in.',
                      confirmLabel: 'New code',
                    );
                    if (ok) setState(() => _code = cloud.resetInvite(widget.crew.id, widget.crew.name));
                  },
                  child: const Text('Make a new code'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class CrewMembersScreen extends StatelessWidget {
  const CrewMembersScreen({super.key, required this.session});
  final Session session;

  @override
  Widget build(BuildContext context) {
    final crew = session.crew!;
    final cloud = session.cloud;
    final me = cloud.user?.uid;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Members')),
      body: StreamBuilder<List<CrewMember>>(
        stream: cloud.members(crew.id),
        builder: (context, snap) {
          if (snap.hasError) return EmptyState(emoji: '⚠️', title: 'Could not load members', message: '${snap.error}');
          final members = snap.data;
          if (members == null) return const Center(child: CircularProgressIndicator());
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
            children: [
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (final m in members)
                      ListTile(
                        leading: CircleAvatar(child: Text(m.name.characters.first.toUpperCase())),
                        title: Text(
                          m.uid == me ? '${m.name} (you)' : m.name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: m.email == null ? null : Text(m.email!),
                        trailing: session.isAdmin && m.uid != me
                            ? PopupMenuButton<Object>(
                                tooltip: 'Change role',
                                onSelected: (v) async {
                                  try {
                                    if (v is CrewRole) {
                                      await cloud.setRole(crew.id, m.uid, v);
                                    } else if (v == 'remove' && context.mounted) {
                                      final ok = await confirm(
                                        context,
                                        title: 'Remove ${m.name}?',
                                        message: 'They lose access. Their stats stay.',
                                        confirmLabel: 'Remove',
                                        destructive: true,
                                      );
                                      if (ok) await cloud.removeMember(crew.id, m.uid);
                                    }
                                  } catch (e) {
                                    if (context.mounted) toast(context, 'Could not change that: $e');
                                  }
                                },
                                itemBuilder: (_) => [
                                  for (final r in CrewRole.values)
                                    CheckedPopupMenuItem(value: r, checked: m.role == r, child: Text(r.label)),
                                  const PopupMenuDivider(),
                                  const PopupMenuItem(value: 'remove', child: Text('Remove from crew')),
                                ],
                                child: _RolePill(role: m.role, editable: true),
                              )
                            : _RolePill(role: m.role),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              for (final r in CrewRole.values)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${r.label}: ',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        TextSpan(text: r.description),
                      ],
                    ),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _RolePill extends StatelessWidget {
  const _RolePill({required this.role, this.editable = false});
  final CrewRole role;
  final bool editable;

  @override
  Widget build(BuildContext context) {
    final color = switch (role) {
      CrewRole.admin => AppColors.orange,
      CrewRole.scorer => AppColors.win,
      CrewRole.member => Theme.of(context).colorScheme.onSurfaceVariant,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Pill(role.label.toUpperCase(), color: color),
        if (editable) Icon(Icons.arrow_drop_down_rounded, color: color),
      ],
    );
  }
}
