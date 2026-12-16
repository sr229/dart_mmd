import 'package:dart_mmd_parser/dart_mmd_parser.dart';
import 'package:flutter/material.dart';

import '../mmd_animator.dart';

/// Right-hand inspector panel for PMX model info, MMD VMD sequence management,
/// and camera settings.
class InspectorPanel extends StatelessWidget {
  const InspectorPanel({
    super.key,
    required this.pmxModel,
    required this.textureStatus,
    required this.useTextureAlpha,
    required this.physicsEnabled,
    required this.sequence,
    required this.activeSequenceIndex,
    required this.cameraVmd,
    required this.fovDegrees,
    required this.orbitDistance,
    required this.onUploadPmx,
    required this.onToggleTextureAlpha,
    required this.onTogglePhysics,
    required this.onAddVmds,
    required this.onUploadCameraVmd,
    required this.onClearCameraVmd,
    required this.onSelectSequenceItem,
    required this.onAttachAudioToItem,
    required this.onRemoveAudioFromItem,
    required this.onAudioOffsetChanged,
    required this.onMoveSequenceItem,
    required this.onRemoveSequenceItem,
    required this.onClearSequence,
    required this.onFovChanged,
    required this.onResetCamera,
  });

  final PmxModel? pmxModel;
  final String? textureStatus;
  final bool useTextureAlpha;
  final bool physicsEnabled;
  final List<MmdSequenceItem> sequence;
  final int activeSequenceIndex;
  final MmdSequenceItem? cameraVmd;
  final double fovDegrees;
  final double orbitDistance;

  final VoidCallback onUploadPmx;
  final ValueChanged<bool> onToggleTextureAlpha;
  final ValueChanged<bool> onTogglePhysics;
  final VoidCallback onAddVmds;
  final VoidCallback onUploadCameraVmd;
  final VoidCallback onClearCameraVmd;
  final ValueChanged<int> onSelectSequenceItem;
  final ValueChanged<int> onAttachAudioToItem;
  final ValueChanged<int> onRemoveAudioFromItem;
  final void Function(int index, int offsetMs) onAudioOffsetChanged;
  final void Function(int oldIndex, int newIndex) onMoveSequenceItem;
  final ValueChanged<int> onRemoveSequenceItem;
  final VoidCallback onClearSequence;
  final ValueChanged<double> onFovChanged;
  final VoidCallback onResetCamera;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Container(
      width: 320,
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(
          left: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.4)),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _SectionHeader(
            title: 'PMX Model',
            trailing: FilledButton.tonalIcon(
              onPressed: onUploadPmx,
              icon: const Icon(Icons.upload_file, size: 16),
              label: const Text('PMX / ZIP'),
            ),
          ),
          const SizedBox(height: 8),
          if (pmxModel == null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'No PMX model loaded. Upload a .zip bundle (recommended for '
                  'web with textures) or a .pmx file (desktop resolves '
                  'relative textures).',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pmxModel!.name.isNotEmpty
                          ? pmxModel!.name
                          : 'Unnamed PMX',
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        _StatChip('${pmxModel!.vertices.length} verts'),
                        _StatChip('${pmxModel!.faces.length} faces'),
                        _StatChip('${pmxModel!.bones.length} bones'),
                        _StatChip('${pmxModel!.materials.length} mats'),
                        _StatChip('${pmxModel!.morphs.length} morphs'),
                        if (textureStatus != null) _StatChip(textureStatus!),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'Texture Alpha Cutout',
                        style: theme.textTheme.bodySmall,
                      ),
                      value: useTextureAlpha,
                      onChanged: onToggleTextureAlpha,
                    ),
                    if (pmxModel!.rigidBodies.isNotEmpty)
                      SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          'Physics (${pmxModel!.rigidBodies.length} bodies)',
                          style: theme.textTheme.bodySmall,
                        ),
                        value: physicsEnabled,
                        onChanged: onTogglePhysics,
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 16),
          _SectionHeader(
            title: 'MMD Sequence (${sequence.length})',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (sequence.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear sequence',
                    visualDensity: VisualDensity.compact,
                    onPressed: onClearSequence,
                    icon: const Icon(Icons.delete_sweep, size: 18),
                  ),
                FilledButton.tonalIcon(
                  onPressed: onAddVmds,
                  icon: const Icon(Icons.playlist_add, size: 16),
                  label: const Text('Add VMD'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (sequence.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  'No VMD motions queued. Upload one or more .vmd files to '
                  'build an MMD playback sequence.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            for (var i = 0; i < sequence.length; i++)
              _SequenceTile(
                item: sequence[i],
                index: i,
                total: sequence.length,
                isActive: i == activeSequenceIndex,
                onTap: () => onSelectSequenceItem(i),
                onAttachAudio: () => onAttachAudioToItem(i),
                onRemoveAudio: sequence[i].audio != null
                    ? () => onRemoveAudioFromItem(i)
                    : null,
                onMoveUp: i > 0 ? () => onMoveSequenceItem(i, i - 1) : null,
                onMoveDown: i < sequence.length - 1
                    ? () => onMoveSequenceItem(i, i + 1)
                    : null,
                onRemove: () => onRemoveSequenceItem(i),
              ),
          if (activeSequenceIndex >= 0 &&
              activeSequenceIndex < sequence.length &&
              sequence[activeSequenceIndex].audio != null) ...[
            const SizedBox(height: 6),
            _AudioOffsetCard(
              audio: sequence[activeSequenceIndex].audio!,
              onOffsetChanged: (offsetMs) =>
                  onAudioOffsetChanged(activeSequenceIndex, offsetMs),
            ),
          ],
          const SizedBox(height: 16),
          _SectionHeader(
            title: 'Camera',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: onUploadCameraVmd,
                  child: const Text('Cam VMD'),
                ),
                TextButton(
                  onPressed: onResetCamera,
                  child: const Text('Reset'),
                ),
              ],
            ),
          ),
          if (cameraVmd != null)
            Card(
              color: colors.primaryContainer.withValues(alpha: 0.35),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.videocam, size: 18),
                title: Text(
                  cameraVmd!.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${cameraVmd!.maxFrame}f • ${cameraVmd!.durationSeconds.toStringAsFixed(1)}s',
                  style: theme.textTheme.labelSmall,
                ),
                trailing: IconButton(
                  tooltip: 'Clear camera VMD',
                  visualDensity: VisualDensity.compact,
                  onPressed: onClearCameraVmd,
                  icon: const Icon(Icons.close, size: 16),
                ),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Field of View', style: theme.textTheme.bodySmall),
                      Text(
                        '${fovDegrees.round()}°',
                        style: theme.textTheme.labelMedium,
                      ),
                    ],
                  ),
                  Slider(
                    value: fovDegrees.clamp(20.0, 80.0),
                    min: 20.0,
                    max: 80.0,
                    onChanged: onFovChanged,
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Orbit Distance', style: theme.textTheme.bodySmall),
                      Text(
                        orbitDistance.toStringAsFixed(2),
                        style: theme.textTheme.labelMedium,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Drag to orbit • Scroll/pinch to zoom • 2-finger drag to pan',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label, style: Theme.of(context).textTheme.labelSmall),
    );
  }
}

class _SequenceTile extends StatelessWidget {
  const _SequenceTile({
    required this.item,
    required this.index,
    required this.total,
    required this.isActive,
    required this.onTap,
    required this.onAttachAudio,
    required this.onRemoveAudio,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
  });

  final MmdSequenceItem item;
  final int index;
  final int total;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback onAttachAudio;
  final VoidCallback? onRemoveAudio;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tags = <String>[
      '${item.maxFrame}f',
      '${item.durationSeconds.toStringAsFixed(1)}s',
      if (item.hasBones) 'Bones',
      if (item.hasCamera) 'Cam',
      if (item.hasMorphs) 'Morph',
      if (item.audio != null) '♪ ${item.audio!.name}',
    ];

    return Card(
      color: isActive
          ? colors.primaryContainer.withValues(alpha: 0.45)
          : colors.surfaceContainer,
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        onTap: onTap,
        leading: CircleAvatar(
          radius: 12,
          backgroundColor: isActive
              ? colors.primary
              : colors.surfaceContainerHighest,
          child: Text(
            '${index + 1}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: isActive ? colors.onPrimary : colors.onSurface,
            ),
          ),
        ),
        title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          tags.join(' • '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall,
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: item.audio == null ? 'Attach audio' : 'Replace audio',
              visualDensity: VisualDensity.compact,
              onPressed: onAttachAudio,
              color: item.audio != null ? colors.primary : null,
              icon: Icon(
                item.audio != null
                    ? Icons.music_note
                    : Icons.music_note_outlined,
                size: 16,
              ),
            ),
            if (onRemoveAudio != null)
              IconButton(
                tooltip: 'Detach audio',
                visualDensity: VisualDensity.compact,
                onPressed: onRemoveAudio,
                icon: const Icon(Icons.music_off, size: 16),
              ),
            IconButton(
              tooltip: 'Move up',
              visualDensity: VisualDensity.compact,
              onPressed: onMoveUp,
              icon: const Icon(Icons.arrow_upward, size: 16),
            ),
            IconButton(
              tooltip: 'Move down',
              visualDensity: VisualDensity.compact,
              onPressed: onMoveDown,
              icon: const Icon(Icons.arrow_downward, size: 16),
            ),
            IconButton(
              tooltip: 'Remove',
              visualDensity: VisualDensity.compact,
              onPressed: onRemove,
              icon: const Icon(Icons.close, size: 16),
            ),
          ],
        ),
      ),
    );
  }
}

class _AudioOffsetCard extends StatelessWidget {
  const _AudioOffsetCard({required this.audio, required this.onOffsetChanged});

  final MmdAudioTrack audio;
  final ValueChanged<int> onOffsetChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    'Audio Sync: ${audio.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium,
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size(0, 24),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: audio.offsetMs != 0
                      ? () => onOffsetChanged(0)
                      : null,
                  child: Text('${audio.offsetMs} ms'),
                ),
              ],
            ),
            Slider(
              value: audio.offsetMs.toDouble().clamp(-2000.0, 2000.0),
              min: -2000.0,
              max: 2000.0,
              divisions: 80,
              onChanged: (v) => onOffsetChanged(v.round()),
            ),
          ],
        ),
      ),
    );
  }
}
