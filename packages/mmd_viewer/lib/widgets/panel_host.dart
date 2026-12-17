import 'package:flutter/material.dart';

import '../src/studio_theme.dart';

/// The side panels available from the studio rail.
enum StudioPanelKind {
  actors('Actors', Icons.groups),
  sequence('Sequence', Icons.queue_music),
  camera('Camera', Icons.videocam);

  const StudioPanelKind(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Compact floating upload toolbar shown top-left over the viewport.
class StudioToolbar extends StatelessWidget {
  const StudioToolbar({
    super.key,
    required this.actorCount,
    required this.actorCap,
    required this.onPickAny,
    required this.onPickModel,
    required this.onPickVmd,
    required this.onPickCameraVmd,
  });

  final int actorCount;
  final int actorCap;
  final VoidCallback onPickAny;
  final VoidCallback onPickModel;
  final VoidCallback onPickVmd;
  final VoidCallback onPickCameraVmd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: Studio.panel,
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Studio.radius),
        side: const BorderSide(color: Studio.hairline),
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 2, right: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PopupMenuButton<_UploadChoice>(
              tooltip: 'Upload…',
              icon: const Icon(Icons.upload_file, size: 18),
              onSelected: (choice) {
                switch (choice) {
                  case _UploadChoice.any:
                    onPickAny();
                  case _UploadChoice.model:
                    onPickModel();
                  case _UploadChoice.motion:
                    onPickVmd();
                  case _UploadChoice.camera:
                    onPickCameraVmd();
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: _UploadChoice.any,
                  child: Text('All MMD files…'),
                ),
                PopupMenuItem(
                  value: _UploadChoice.model,
                  child: Text('PMX / ZIP model…'),
                ),
                PopupMenuItem(
                  value: _UploadChoice.motion,
                  child: Text('VMD motion…'),
                ),
                PopupMenuItem(
                  value: _UploadChoice.camera,
                  child: Text('Camera VMD…'),
                ),
              ],
            ),
            const SizedBox(width: 6),
            Text('MMD Studio Viewer', style: theme.textTheme.labelLarge),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '$actorCount/$actorCap actors',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _UploadChoice { any, model, motion, camera }

/// Vertical floating rail that toggles the side panels.
class StudioRail extends StatelessWidget {
  const StudioRail({
    super.key,
    required this.activeKind,
    required this.onToggle,
  });

  /// Currently open panel, if any.
  final StudioPanelKind? activeKind;
  final ValueChanged<StudioPanelKind> onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: Studio.panel,
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Studio.radius),
        side: const BorderSide(color: Studio.hairline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final kind in StudioPanelKind.values)
            IconButton(
              tooltip: kind.label,
              onPressed: () => onToggle(kind),
              isSelected: activeKind == kind,
              style: IconButton.styleFrom(
                foregroundColor: activeKind == kind
                    ? Studio.accent
                    : colors.onSurface,
                backgroundColor: activeKind == kind
                    ? colors.primary.withValues(alpha: 0.18)
                    : null,
              ),
              icon: Icon(kind.icon, size: 20),
            ),
        ],
      ),
    );
  }
}

/// Resizable docked panel host: header with close button, hairline border,
/// and a drag handle on the leading edge to resize.
class StudioPanelHost extends StatelessWidget {
  const StudioPanelHost({
    super.key,
    required this.kind,
    required this.width,
    required this.onWidthChanged,
    required this.onClose,
    required this.child,
  });

  final StudioPanelKind kind;
  final double width;
  final ValueChanged<double> onWidthChanged;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: width,
      child: Stack(
        children: [
          Container(
            decoration: Studio.panelHostDecoration(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  child: Row(
                    children: [
                      Icon(kind.icon, size: 16, color: Studio.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          kind.label,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close panel',
                        visualDensity: VisualDensity.compact,
                        onPressed: onClose,
                        icon: const Icon(Icons.close, size: 16),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, thickness: 1),
                Expanded(child: child),
              ],
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 6,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: GestureDetector(
                onHorizontalDragUpdate: (details) {
                  // Dragging left widens the right-docked panel.
                  onWidthChanged(width - details.delta.dx);
                },
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared panel section header with an optional trailing widget row.
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.trailing});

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

/// Small dense stat chip used inside panels (vertex counts, texture status).
class StatChip extends StatelessWidget {
  const StatChip(this.label, {super.key});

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