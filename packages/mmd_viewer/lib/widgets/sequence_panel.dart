import 'package:flutter/material.dart';

import '../mmd_animator.dart';
import 'panel_host.dart';

/// "Sequence" panel: the VMD motion playlist with audio attach/sync controls.
class SequencePanel extends StatelessWidget {
  const SequencePanel({
    super.key,
    required this.sequence,
    required this.activeSequenceIndex,
    required this.onAddVmds,
    required this.onSelectSequenceItem,
    required this.onAttachAudioToItem,
    required this.onRemoveAudioFromItem,
    required this.onAudioOffsetChanged,
    required this.onMoveSequenceItem,
    required this.onRemoveSequenceItem,
    required this.onClearSequence,
  });

  final List<MmdSequenceItem> sequence;
  final int activeSequenceIndex;

  final VoidCallback onAddVmds;
  final ValueChanged<int> onSelectSequenceItem;
  final ValueChanged<int> onAttachAudioToItem;
  final ValueChanged<int> onRemoveAudioFromItem;
  final void Function(int index, int offsetMs) onAudioOffsetChanged;
  final void Function(int oldIndex, int newIndex) onMoveSequenceItem;
  final ValueChanged<int> onRemoveSequenceItem;
  final VoidCallback onClearSequence;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SectionHeader(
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
      ],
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
      child: Material(
        type: MaterialType.transparency,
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
