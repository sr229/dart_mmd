import 'package:flutter/material.dart';

import '../src/actor_document.dart';
import '../src/studio_theme.dart';
import 'panel_host.dart';

/// Left-side "Actors" panel: the scene document's actor list with selection,
/// role assignment, visibility, physics, and texture-alpha controls.
class ActorPanel extends StatelessWidget {
  const ActorPanel({
    super.key,
    required this.actors,
    required this.selectedId,
    required this.maxActors,
    required this.onAddModel,
    required this.onSelect,
    required this.onRemove,
    required this.onSetRole,
    required this.onSetVisible,
    required this.onSetPhysics,
    required this.onSetTextureAlpha,
  });

  final List<Actor> actors;
  final String? selectedId;
  final int maxActors;

  final VoidCallback onAddModel;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onRemove;
  final void Function(String id, ActorRole role) onSetRole;
  final void Function(String id, bool visible) onSetVisible;
  final void Function(String id, bool enabled) onSetPhysics;
  final void Function(String id, bool enabled) onSetTextureAlpha;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SectionHeader(
          title: 'Actors (${actors.length}/$maxActors)',
          trailing: FilledButton.tonalIcon(
            onPressed: actors.length < maxActors ? onAddModel : null,
            icon: const Icon(Icons.upload_file, size: 16),
            label: const Text('PMX / ZIP'),
          ),
        ),
        const SizedBox(height: 8),
        if (actors.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'No actors in the scene. Load a .pmx or .zip bundle to add '
                'one; add a second as a Backdrop for stage staging.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          )
        else
          for (final actor in actors) ...[
            _ActorTile(
              actor: actor,
              isSelected: actor.id == selectedId,
              onTap: () => onSelect(actor.id),
              onToggleVisible: () => onSetVisible(actor.id, !actor.visible),
            ),
            if (actor.id == selectedId)
              _ActorDetails(
                actor: actor,
                onSetRole: (role) => onSetRole(actor.id, role),
                onSetPhysics: (enabled) => onSetPhysics(actor.id, enabled),
                onSetTextureAlpha: (enabled) =>
                    onSetTextureAlpha(actor.id, enabled),
                onRemove: () => onRemove(actor.id),
              ),
          ],
      ],
    );
  }
}

class _ActorTile extends StatelessWidget {
  const _ActorTile({
    required this.actor,
    required this.isSelected,
    required this.onTap,
    required this.onToggleVisible,
  });

  final Actor actor;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onToggleVisible;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDancer = actor.role == ActorRole.dancer;
    final subtitle = actor.model == null
        ? 'Loading…'
        : '${actor.vertexCount} verts • ${actor.boneCount} bones • '
              '${actor.morphCount} morphs';

    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      color: isSelected
          ? colors.primaryContainer.withValues(alpha: 0.35)
          : colors.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Studio.radius),
        side: BorderSide(
          color: isSelected
              ? Studio.accent.withValues(alpha: 0.5)
              : Studio.hairline,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          dense: true,
          onTap: onTap,
          leading: Icon(
            isDancer ? Icons.person : Icons.landscape,
            size: 18,
            color: isDancer ? null : colors.onSurfaceVariant,
          ),
          title: Text(
            actor.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: actor.visible ? null : colors.onSurfaceVariant,
            ),
          ),
          subtitle: Text(
            '${actor.role.label} • $subtitle',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall,
          ),
          trailing: IconButton(
            tooltip: actor.visible ? 'Hide actor' : 'Show actor',
            visualDensity: VisualDensity.compact,
            onPressed: onToggleVisible,
            icon: Icon(
              actor.visible ? Icons.visibility : Icons.visibility_off,
              size: 16,
            ),
          ),
        ),
      ),
    );
  }
}

class _ActorDetails extends StatelessWidget {
  const _ActorDetails({
    required this.actor,
    required this.onSetRole,
    required this.onSetPhysics,
    required this.onSetTextureAlpha,
    required this.onRemove,
  });

  final Actor actor;
  final ValueChanged<ActorRole> onSetRole;
  final ValueChanged<bool> onSetPhysics;
  final ValueChanged<bool> onSetTextureAlpha;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isBackdrop = actor.role == ActorRole.backdrop;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Studio.radius),
        border: Border.all(color: Studio.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              StatChip('${actor.materialCount} mats'),
              if (actor.hasPhysics) StatChip('${actor.rigidBodyCount} bodies'),
              if (actor.textureStatus != null) StatChip(actor.textureStatus!),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('Role', style: theme.textTheme.labelSmall),
              const SizedBox(width: 8),
              for (final role in ActorRole.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(role.label),
                    selected: actor.role == role,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => onSetRole(role),
                  ),
                ),
            ],
          ),
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                isBackdrop
                    ? 'Physics (off for backdrops)'
                    : 'Physics (${actor.rigidBodyCount} bodies)',
                style: theme.textTheme.bodySmall,
              ),
              value: actor.physicsEnabled,
              onChanged: isBackdrop || !actor.hasPhysics ? null : onSetPhysics,
            ),
          ),
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                'Texture Alpha Cutout',
                style: theme.textTheme.bodySmall,
              ),
              value: actor.useTextureAlpha,
              onChanged: onSetTextureAlpha,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: colors.error,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: onRemove,
              icon: const Icon(Icons.delete_outline, size: 16),
              label: const Text('Remove actor'),
            ),
          ),
        ],
      ),
    );
  }
}
