import 'package:flutter/material.dart';

/// Camera preset orientations for quick viewport framing.
enum CameraPreset {
  front('Front'),
  back('Back'),
  left('Left'),
  right('Right'),
  top('Top');

  const CameraPreset(this.label);
  final String label;
}

/// Floating HUD overlay for camera presets, zoom, auto-orbit, and VMD camera.
class CameraHud extends StatelessWidget {
  const CameraHud({
    super.key,
    required this.autoOrbit,
    required this.followVmdCamera,
    required this.hasVmdCamera,
    required this.onSelectPreset,
    required this.onResetCamera,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onToggleAutoOrbit,
    required this.onToggleVmdCamera,
  });

  final bool autoOrbit;
  final bool followVmdCamera;
  final bool hasVmdCamera;

  final ValueChanged<CameraPreset> onSelectPreset;
  final VoidCallback onResetCamera;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onToggleAutoOrbit;
  final VoidCallback onToggleVmdCamera;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textStyle = Theme.of(context).textTheme.labelSmall;

    return Card(
      color: colors.surfaceContainerHigh.withValues(alpha: 0.88),
      elevation: 3,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Wrap(
          spacing: 4,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final preset in CameraPreset.values)
              TextButton(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => onSelectPreset(preset),
                child: Text(preset.label, style: textStyle),
              ),
            const SizedBox(
              height: 18,
              child: VerticalDivider(width: 8),
            ),
            IconButton(
              tooltip: 'Reset & frame model',
              visualDensity: VisualDensity.compact,
              onPressed: onResetCamera,
              icon: const Icon(Icons.center_focus_strong, size: 18),
            ),
            IconButton(
              tooltip: 'Zoom in',
              visualDensity: VisualDensity.compact,
              onPressed: onZoomIn,
              icon: const Icon(Icons.zoom_in, size: 18),
            ),
            IconButton(
              tooltip: 'Zoom out',
              visualDensity: VisualDensity.compact,
              onPressed: onZoomOut,
              icon: const Icon(Icons.zoom_out, size: 18),
            ),
            FilterChip(
              label: Text('Orbit', style: textStyle),
              selected: autoOrbit,
              visualDensity: VisualDensity.compact,
              onSelected: (_) => onToggleAutoOrbit(),
            ),
            if (hasVmdCamera)
              FilterChip(
                label: Text('VMD Cam', style: textStyle),
                selected: followVmdCamera,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => onToggleVmdCamera(),
              ),
          ],
        ),
      ),
    );
  }
}
