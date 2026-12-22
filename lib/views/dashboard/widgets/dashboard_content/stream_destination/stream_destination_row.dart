import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import '../../../../../shared/design/design.dart';
import '../../../../../stores/views/stream_service.dart';
import '../../../../../types/classes/api/obs_stream_service.dart';
import 'stream_destination_sheet.dart';

/// "Destination: Twitch >" in the exposed Stream controls - says where Go
/// Live goes and opens the sheet that changes it
class StreamDestinationRow extends StatefulWidget {
  const StreamDestinationRow({super.key});

  @override
  State<StreamDestinationRow> createState() => _StreamDestinationRowState();
}

class _StreamDestinationRowState extends State<StreamDestinationRow> {
  final StreamServiceStore? _store = streamServiceStoreOrNull();

  /// Runs while the row can be seen
  Timer? _refresh;

  /// Closed Exposed Controls keep this row mounted, with its tickers off.
  /// The card can stay open for hours: without the timer the row would
  /// name a service that was changed on the PC long ago
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final StreamServiceStore? store = _store;
    final bool visible = TickerMode.of(this.context);
    if (store == null || visible == (_refresh != null)) return;
    _refresh?.cancel();
    _refresh = null;
    if (!visible) return;
    store.load();
    _refresh = Timer.periodic(
      kStreamServiceRefreshInterval,
      (_) => store.refresh(),
    );
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final StreamServiceStore? store = _store;
    if (store == null) return const SizedBox.shrink();
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Observer(
      builder: (context) {
        final ObsStreamService? service = store.service;
        final String value = service?.description ?? (store.loading ? '' : '-');
        return Semantics(
          button: true,
          label: 'Stream destination',
          value: value,
          excludeSemantics: true,
          child: Pressable(
            onTap: () => StreamDestinationSheet.open(context),
            child: SizedBox(
              height: 44.0,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                child: Row(
                  children: [
                    Text('Destination', style: textTheme.bodyMedium),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Text(
                        value,
                        textAlign: TextAlign.end,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 16.0,
                      color: textTheme.bodySmall?.color,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The start dialog's line: where this start goes. Read when the dialog
/// opens and filled in when OBS answers, the dialog doesn't wait for it
class StreamDestinationSummary extends StatefulWidget {
  const StreamDestinationSummary({super.key});

  @override
  State<StreamDestinationSummary> createState() =>
      _StreamDestinationSummaryState();
}

class _StreamDestinationSummaryState extends State<StreamDestinationSummary> {
  final StreamServiceStore? _store = streamServiceStoreOrNull();

  @override
  void initState() {
    super.initState();
    _store?.load();
  }

  @override
  Widget build(BuildContext context) {
    final StreamServiceStore? store = _store;
    if (store == null) return const SizedBox.shrink();
    return Observer(
      builder: (context) {
        final ObsStreamService? service = store.service;

        /// The line keeps its place while loading, so the buttons under it
        /// don't jump away from a finger
        final String text = service == null
            ? (store.loading ? 'Streams to ...' : 'Destination unknown')
            : service.destination == null && service.lock == null
            ? 'No destination is set up in OBS yet'
            : 'Streams to ${service.description}'
                  '${service.profile.isEmpty ? '' : ' · Profile ${service.profile}'}';
        return Text(text, style: const TextStyle(fontWeight: FontWeight.w600));
      },
    );
  }
}
