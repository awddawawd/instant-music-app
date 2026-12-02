import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/downloads/fake_download_manager.dart';
import '../../data/models/music_models.dart';

/// Minimalist simulated-download button showing idle, deterministic progress,
/// or offline-ready checkmark backed by [FakeDownloadManager].
class DownloadStatusButton extends StatelessWidget {
  const DownloadStatusButton({
    super.key,
    required this.downloads,
    required this.track,
    this.size = 20,
  });

  final FakeDownloadManager downloads;
  final TrackSummary track;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return StreamBuilder<Map<int, FakeDownloadEntry>>(
      initialData: downloads.entriesSnapshot,
      stream: downloads.watchEntries(),
      builder: (
        BuildContext context,
        AsyncSnapshot<Map<int, FakeDownloadEntry>> snap,
      ) {
        final FakeDownloadEntry? entry =
            (snap.data ?? downloads.entriesSnapshot)[track.trackId];
        final FakeDownloadStatus status =
            entry?.status ?? FakeDownloadStatus.notDownloaded;

        if (status == FakeDownloadStatus.downloading ||
            status == FakeDownloadStatus.queued) {
          return IconButton(
            tooltip: 'Cancel download',
            onPressed: () => unawaited(downloads.removeOrCancel(track.trackId)),
            icon: SizedBox(
              width: size,
              height: size,
              child: CircularProgressIndicator(
                value: status == FakeDownloadStatus.queued
                    ? 0.05
                    : (entry?.progress ?? 0.1),
                strokeWidth: 2.2,
              ),
            ),
          );
        }

        if (status == FakeDownloadStatus.downloaded) {
          return IconButton(
            tooltip: 'Remove offline copy',
            icon: Icon(
              Icons.download_done_rounded,
              size: size,
              color: scheme.primary,
            ),
            onPressed: () => unawaited(downloads.removeOrCancel(track.trackId)),
          );
        }

        return IconButton(
          tooltip: 'Download (simulated)',
          icon: Icon(Icons.download_outlined, size: size),
          onPressed: () => downloads.downloadTrack(track),
        );
      },
    );
  }
}
