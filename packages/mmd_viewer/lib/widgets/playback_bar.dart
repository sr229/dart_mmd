import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../mmd_animator.dart';
import '../src/studio_theme.dart';

/// Bottom transport and timeline bar for VMD / MMD sequence playback.
class PlaybackBar extends StatelessWidget {
  const PlaybackBar({
    super.key,
    required this.hasMotion,
    required this.isPlaying,
    required this.frameClock,
    required this.maxFrame,
    required this.speed,
    required this.loopMode,
    required this.hasAudio,
    required this.isMuted,
    required this.volume,
    required this.hasPreviousTrack,
    required this.hasNextTrack,
    required this.activeTrackName,
    required this.onTogglePlay,
    required this.onStop,
    required this.onStepFrame,
    required this.onSeek,
    required this.onSpeedChanged,
    required this.onCycleLoopMode,
    required this.onToggleMute,
    required this.onVolumeChanged,
    required this.onPreviousTrack,
    required this.onNextTrack,
  });

  final bool hasMotion;
  final bool isPlaying;
  final ValueListenable<double> frameClock;
  final int maxFrame;
  final double speed;
  final MmdLoopMode loopMode;
  final bool hasAudio;
  final bool isMuted;
  final double volume;
  final bool hasPreviousTrack;
  final bool hasNextTrack;
  final String? activeTrackName;

  final VoidCallback onTogglePlay;
  final VoidCallback onStop;
  final ValueChanged<int> onStepFrame;
  final ValueChanged<double> onSeek;
  final ValueChanged<double> onSpeedChanged;
  final VoidCallback onCycleLoopMode;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onVolumeChanged;
  final VoidCallback onPreviousTrack;
  final VoidCallback onNextTrack;

  static const _speeds = [0.25, 0.5, 1.0, 1.5, 2.0];

  String _formatTime(double frame) {
    final totalSeconds = frame / kMmdFps;
    final mins = totalSeconds ~/ 60;
    final secs = totalSeconds % 60;
    return '${mins.toString().padLeft(2, '0')}:'
        '${secs.toStringAsFixed(1).padLeft(4, '0')}';
  }

  IconData _loopIcon() {
    switch (loopMode) {
      case MmdLoopMode.off:
        return Icons.repeat;
      case MmdLoopMode.single:
        return Icons.repeat_one;
      case MmdLoopMode.sequence:
        return Icons.repeat_on;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final effectiveMax = maxFrame > 0 ? maxFrame.toDouble() : 1.0;
    final clampedFrame = frameClock.value.clamp(0.0, effectiveMax);

    // Floating transport pill: rounded, hairline-bordered, and slightly
    // translucent so the viewport reads through behind it.
    return Material(
      color: colors.surfaceContainerLow.withValues(alpha: 0.94),
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Studio.radius),
        side: const BorderSide(color: Studio.hairline),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (activeTrackName != null)
                  Flexible(
                    flex: 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: colors.primaryContainer.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        activeTrackName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                Text(
                  'F ${clampedFrame.round()} / $maxFrame',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 7,
                      ),
                    ),
                    child: Slider(
                      value: clampedFrame,
                      min: 0.0,
                      max: effectiveMax,
                      onChanged: hasMotion ? onSeek : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${_formatTime(clampedFrame)} / ${_formatTime(maxFrame.toDouble())}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Previous VMD in sequence',
                      onPressed: hasPreviousTrack ? onPreviousTrack : null,
                      icon: const Icon(Icons.skip_previous),
                    ),
                    IconButton(
                      tooltip: 'Step back 1 frame',
                      onPressed: hasMotion ? () => onStepFrame(-1) : null,
                      icon: const Icon(Icons.fast_rewind),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: hasMotion ? onTogglePlay : null,
                      icon: Icon(isPlaying ? Icons.pause : Icons.play_arrow),
                      label: Text(isPlaying ? 'Pause' : 'Play'),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Stop & reset to frame 0',
                      onPressed: hasMotion ? onStop : null,
                      icon: const Icon(Icons.stop),
                    ),
                    IconButton(
                      tooltip: 'Step forward 1 frame',
                      onPressed: hasMotion ? () => onStepFrame(1) : null,
                      icon: const Icon(Icons.fast_forward),
                    ),
                    IconButton(
                      tooltip: 'Next VMD in sequence',
                      onPressed: hasNextTrack ? onNextTrack : null,
                      icon: const Icon(Icons.skip_next),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: isMuted ? 'Unmute audio' : 'Mute audio',
                      onPressed: hasAudio ? onToggleMute : null,
                      icon: Icon(
                        isMuted || volume == 0.0
                            ? Icons.volume_off
                            : volume < 0.5
                            ? Icons.volume_down
                            : Icons.volume_up,
                        size: 20,
                      ),
                    ),
                    if (hasAudio)
                      SizedBox(
                        width: 84,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 12,
                            ),
                          ),
                          child: Slider(
                            value: isMuted ? 0.0 : volume.clamp(0.0, 1.0),
                            onChanged: onVolumeChanged,
                          ),
                        ),
                      ),
                    PopupMenuButton<double>(
                      tooltip: 'Playback speed',
                      initialValue: speed,
                      onSelected: onSpeedChanged,
                      itemBuilder: (context) => [
                        for (final s in _speeds)
                          PopupMenuItem(value: s, child: Text('${s}x')),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.speed, size: 18),
                            const SizedBox(width: 4),
                            Text(
                              '${speed}x',
                              style: theme.textTheme.labelLarge,
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Loop mode: ${loopMode.label}',
                      onPressed: onCycleLoopMode,
                      color: loopMode == MmdLoopMode.off
                          ? colors.onSurfaceVariant
                          : colors.primary,
                      icon: Icon(_loopIcon()),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
