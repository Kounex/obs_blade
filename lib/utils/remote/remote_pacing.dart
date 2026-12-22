/// Over the relay the scene preview runs at most this often. Back to back
/// (as on the LAN) it took a whole mobile line: replies and the
/// websocket's pong queued behind screenshots, the socket closed every
/// ~30 s and each reconnect reloaded the dashboard on top (dogfood
/// 2026-11-09). 4 frames/s still reads as live and saves mobile data.
const Duration kRemotePreviewInterval = Duration(milliseconds: 250);

/// Studio Mode's two pictures together, on the LAN. They are smaller than a
/// single one, so back to back OBS got ~200 requests a second instead of
/// ~45 - each one stops its renderer for a moment (live check 2026-12-22:
/// 4.6 instead of 2.6 ms per frame, and missed frames)
const Duration kStudioPairInterval = Duration(milliseconds: 25);

/// How long the preview loop waits before its next screenshot: the rest of
/// [kRemotePreviewInterval] since the last request over the relay, of
/// [kStudioPairInterval] on the LAN with [twoPictures], otherwise nothing.
Duration previewPause({
  required bool viaRemote,
  required DateTime? requestedAt,
  bool twoPictures = false,
  DateTime? now,
}) {
  if (requestedAt == null || (!viaRemote && !twoPictures)) {
    return Duration.zero;
  }
  final Duration rest =
      (viaRemote ? kRemotePreviewInterval : kStudioPairInterval) -
      (now ?? DateTime.now()).difference(requestedAt);
  return rest.isNegative ? Duration.zero : rest;
}
