import 'package:flutter/material.dart';

import '../mmd_animator.dart';
import 'panel_host.dart';

/// "Camera" panel: camera VMD slot, field of view, orbit distance, and
/// viewport gesture help.
class CameraPanel extends StatelessWidget {
  const CameraPanel({
    super.key,
    required this.cameraVmd,
    required this.fovDegrees,
    required this.orbitDistance,
    required this.onUploadCameraVmd,
    required this.onClearCameraVmd,
    required this.onResetCamera,
    required this.onFovChanged,
  });

  final MmdSequenceItem? cameraVmd;
  final double fovDegrees;
  final double orbitDistance;

  final VoidCallback onUploadCameraVmd;
  final VoidCallback onClearCameraVmd;
  final VoidCallback onResetCamera;
  final ValueChanged<double> onFovChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        SectionHeader(
          title: 'Camera',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: onUploadCameraVmd,
                child: const Text('Cam VMD'),
              ),
              TextButton(onPressed: onResetCamera, child: const Text('Reset')),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (cameraVmd != null)
          Card(
            color: colors.primaryContainer.withValues(alpha: 0.35),
            child: Material(
              type: MaterialType.transparency,
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.videocam, size: 18),
                title: Text(
                  cameraVmd!.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${cameraVmd!.maxFrame}f • '
                  '${cameraVmd!.durationSeconds.toStringAsFixed(1)}s',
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
          )
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'No camera VMD loaded. A camera-only VMD drives the viewport '
                'camera while playing.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
        const SizedBox(height: 12),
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
    );
  }
}
