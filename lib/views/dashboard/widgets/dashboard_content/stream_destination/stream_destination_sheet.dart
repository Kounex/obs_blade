import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';
import 'package:mobx/mobx.dart' show ReactionDisposer, reaction;

import '../../../../../shared/design/design.dart';
import '../../../../../shared/dialogs/confirmation.dart';
import '../../../../../shared/general/base/adaptive_text_field.dart';
import '../../../../../shared/general/base/button.dart';
import '../../../../../shared/general/base/sheet.dart';
import '../../../../../shared/general/cupertino_dropdown.dart';
import '../../../../../shared/overlay/base_progress_indicator.dart';
import '../../../../../shared/overlay/base_result.dart';
import '../../../../../stores/views/canvas_view.dart';
import '../../../../../stores/views/dashboard.dart';
import '../../../../../stores/views/stream_service.dart';
import '../../../../../types/classes/api/aitum_stream_target.dart'
    show aitumStreamKeyError;
import '../../../../../types/classes/api/aitum_vertical.dart'
    show isAitumCanvas;
import '../../../../../types/classes/api/obs_stream_service.dart';
import '../../../../../utils/modal_handler.dart';
import '../../../../../utils/overlay_handler.dart';
import 'stream_key_parts.dart';

/// Where OBS' main stream goes: service, server and stream key. Reached
/// from the dashboard's menu and from the exposed Stream controls.
///
/// Shows what OBS has first (never the key, only that there is one). A new
/// key on the same service is one tap; another service or host asks first
/// and needs its own key - OBS can't bring the old one back. What can't be
/// changed from here ([ObsStreamServiceLock], live) says why instead of
/// showing fields that do nothing.
class StreamDestinationSheet extends StatefulWidget {
  final StreamServiceStore store;

  const StreamDestinationSheet({super.key, required this.store});

  static Future<void> open(BuildContext context) async {
    final StreamServiceStore? store = streamServiceStoreOrNull();
    if (store == null) return;
    HapticFeedback.lightImpact();

    /// No event tells the app about a change made in OBS
    unawaited(store.load());
    final bool? saved = await ModalHandler.showBaseBottomSheet<bool>(
      context: context,
      height: BaseSheetHeight.tall,
      builder: (_) => StreamDestinationSheet(store: store),
    );
    if (saved != true || !context.mounted) return;
    OverlayHandler.showStatusOverlay(
      context: context,
      replaceIfActive: true,
      content: const BaseResult(text: 'Saved in OBS'),
    );
  }

  @override
  State<StreamDestinationSheet> createState() => _StreamDestinationSheetState();
}

const String _kChangedInOBS =
    'The stream settings just changed in OBS. This is what it has now.';

class _StreamDestinationSheetState extends State<StreamDestinationSheet> {
  final _server = CustomValidationTextEditingController(
    check: obsStreamServerError,
  );
  final _key = CustomValidationTextEditingController(
    check: aitumStreamKeyError,
  );

  late final ReactionDisposer _follow;

  /// The setup the fields were filled for
  ObsStreamService? _shown;

  /// Null until there's one to start with (a profile without a service)
  ObsStreamDestination? _destination;

  bool _obscureKey = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _follow = reaction<ObsStreamService?>((_) => this.widget.store.service, (
      service,
    ) {
      if (service != null) setState(() => _show(service));
    });
    final ObsStreamService? service = this.widget.store.service;
    if (service != null) _show(service);
  }

  @override
  void dispose() {
    _follow();
    _server.dispose();
    _key.dispose();
    super.dispose();
  }

  /// Another setup under the open sheet (profile switched, edited in OBS):
  /// what was typed was meant for the old one
  void _show(ObsStreamService service) {
    final ObsStreamService? before = _shown;
    _shown = service;
    if (before != null && before.sameSetupAs(service)) return;
    _destination = service.destination;
    _server.text = service.isCustom ? service.publicServer ?? '' : '';
    if (before != null) {
      _key.clear();

      /// A save under way changes them itself, and says how it went
      if (!_saving) _error = _kChangedInOBS;
    }
  }

  void _pick(ObsStreamDestination destination) => setState(() {
    _destination = destination;
    _error = null;
    _server.text =
        destination == ObsStreamDestination.custom && _shown!.isCustom
        ? _shown!.publicServer ?? ''
        : '';

    /// A key typed for one platform must not end up at another
    _key.clear();
  });

  String _name(ObsStreamService service, ObsStreamDestination destination) =>
      switch (destination) {
        ObsStreamDestination.twitch => 'Twitch',
        ObsStreamDestination.youtube => 'YouTube',
        ObsStreamDestination.currentPreset => service.name,
        ObsStreamDestination.custom => 'Custom server',
      };

  Future<void> _saveTap(ObsStreamService service, bool replaces) async {
    /// Both, so both errors show at once
    final bool serverValid = _server.isValid;
    final bool keyValid = _key.isValid;
    if (!serverValid || !keyValid) return;

    /// What gets confirmed is what gets sent: the fields start over when the
    /// profile is switched under the question ([_show])
    final ObsStreamDestination destination = _destination!;
    final String key = _key.text;
    final String server = _server.text;
    Future<void> save() =>
        _save(service, destination: destination, key: key, server: server);
    if (!replaces) return save();

    final String target = destination == ObsStreamDestination.custom
        ? Uri.tryParse(server.trim())?.host ?? 'another server'
        : _name(service, destination);
    await ModalHandler.showBaseDialog(
      context: context,
      dialogWidget: ConfirmationDialog(
        title: 'Stream to $target?',
        body:
            'The OBS profile "${service.profile}" streams to '
            '${service.description} now. This replaces its '
            '${service.isCustom ? 'server' : 'service'}'
            '${service.hasKey ? ' and stream key' : ''} in OBS'
            '${service.hasLogin ? ', and removes the server\'s user name and password' : ''}. '
            'OBS Blade can\'t bring that back.',
        okText: 'Replace',
        noText: 'Cancel',
        isYesDestructive: true,
        onOk: (_) => save(),
      ),
    );
  }

  Future<void> _save(
    ObsStreamService service, {
    required ObsStreamDestination destination,
    required String key,
    required String server,
  }) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final result = await this.widget.store.update(
      seen: service,
      destination: destination,
      key: key,
      server: server,
    );
    if (!this.mounted) return;
    if (result == StreamServiceUpdateResult.done) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _saving = false;
      _error = switch (result) {
        StreamServiceUpdateResult.changedMeanwhile => _kChangedInOBS,
        StreamServiceUpdateResult.streaming =>
          'OBS is streaming. Stop the stream first, then save again.',
        _ => 'OBS didn\'t take the change. Try again.',
      };
    });
  }

  @override
  Widget build(BuildContext context) => Observer(
    builder: (context) {
      final StreamServiceStore store = this.widget.store;
      final ObsStreamService? service = store.service;
      final bool loading = store.loading;
      final bool live = GetIt.instance<DashboardStore>().isLive;
      final canvas = canvasViewStoreOrNull()?.viewedCanvas;

      return BaseSheetScaffold(
        header: BaseSheetTitle(
          'Stream Destination',
          subtitle: service == null || service.profile.isEmpty
              ? 'Main stream'
              : 'Main stream · OBS profile ${service.profile}',
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: AppSpacing.sm),
            if (canvas != null)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                child: SheetNote(
                  isAitumCanvas(canvas)
                      ? 'This is OBS\' main stream. The ${canvas.name} canvas '
                            'has its own: tap Key in its Stream row.'
                      : 'This is OBS\' main stream, not the ${canvas.name} '
                            'canvas.',
                ),
              ),
            if (service == null)
              ..._unknown(context, loading)
            else ...[
              _Current(service: service),
              const SizedBox(height: AppSpacing.xl),
              if (_lockReason(service, live: live) case final String reason)
                SheetNote(reason, important: true)
              else
                ..._form(context, service),
            ],
          ],
        ),
      );
    },
  );

  List<Widget> _unknown(BuildContext context, bool loading) => [
    const SizedBox(height: AppSpacing.xl),
    if (loading)
      BaseProgressIndicator(text: 'Reading from OBS...')
    else ...[
      const SheetNote(
        'OBS didn\'t say where it streams to, so nothing can be changed '
        'safely.',
        important: true,
      ),
      const SizedBox(height: AppSpacing.lg),
      BaseButton(
        text: 'Try again',
        secondary: true,
        onPressed: this.widget.store.load,
      ),
    ],
    const SizedBox(height: AppSpacing.xl),
  ];

  /// Null when it can be edited
  String? _lockReason(ObsStreamService service, {required bool live}) {
    final String? account = service.connectedAccount;
    if (account != null) {
      final bool youTube = account.toLowerCase().startsWith('youtube');
      return '${youTube ? 'A YouTube' : 'A $account'} account is connected in '
          'OBS. OBS uses that account\'s own stream key at every start, so a '
          'key from here would have no effect.'
          '${youTube ? ' The broadcast is picked in OBS too, before you go live.' : ''}'
          '\n\nTo use another key or service, switch to an OBS profile '
          'without an account, or disconnect it in OBS under Settings > '
          'Stream.';
    }
    if (service.lock == ObsStreamServiceLock.unsupportedType) {
      return 'This kind of stream (e.g. WHIP or SRT) can only be changed in '
          'OBS under Settings > Stream.';
    }
    return live
        ? 'You\'re live. OBS only takes a new destination or key while the '
              'stream is off.'
        : null;
  }

  List<Widget> _form(BuildContext context, ObsStreamService service) {
    final TextTheme textTheme = Theme.of(context).textTheme;
    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Text(text, style: textTheme.labelLarge),
    );
    Widget hint(String text) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Text(text, style: textTheme.bodySmall),
    );

    final ObsStreamDestination? destination = _destination;
    final bool custom = destination == ObsStreamDestination.custom;

    /// Switching stops the next start at an error box on the PC while
    /// Enhanced Broadcasting is on - a new key is fine
    final bool onlyCurrent = service.enhancedBroadcasting;
    final List<ObsStreamDestination> choices = [
      for (final choice in ObsStreamDestination.values)
        if (choice == service.destination ||
            (!onlyCurrent && choice != ObsStreamDestination.currentPreset))
          choice,
    ];

    return [
      label('Stream to'),
      CupertinoDropdown<ObsStreamDestination?>(
        value: destination,
        items: [
          if (destination == null)
            const DropdownMenuItem(child: Text('Pick a service')),
          for (final choice in choices)
            DropdownMenuItem(
              value: choice,
              child: Text(
                _name(service, choice),
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: _saving
            ? null
            : (choice) {
                if (choice != null && choice != destination) _pick(choice);
              },
      ),
      if (onlyCurrent)
        hint(
          'Enhanced Broadcasting is on. Turn it off in OBS under Settings > '
          'Stream before you switch to another service.',
        ),
      if (custom) ...[
        const SizedBox(height: AppSpacing.lg),
        label('Server'),
        BaseAdaptiveTextField(
          controller: _server,
          placeholder: 'rtmp://...',
          keyboardType: TextInputType.url,
          enabled: !_saving,
        ),
        hint(
          service.isCustom && service.publicServer == null
              ? 'The current address contains a login, so it isn\'t shown. '
                    'Leave empty to keep it.'
              : service.hasLogin
              ? 'OBS also signs in to this server. That stays as it is while '
                    'the address stays the same.'
              : 'For TikTok, Kick and others: copy server and key from their '
                    'live settings.',
        ),
      ],
      const SizedBox(height: AppSpacing.lg),
      ListenableBuilder(
        listenable: Listenable.merge([_server, _key]),
        builder: (context, _) {
          /// Something is lost by saving: the current service / server and
          /// its key or login. Nothing is in a profile that had none
          final bool replaces =
              service.hasSomethingToLose &&
              destination != null &&
              obsStreamDestinationChanges(
                current: service,
                destination: destination,
                server: _server.text,
              );

          /// A malformed address stays tappable: the tap says what's wrong,
          /// a grey button wouldn't
          final bool ready =
              destination != null &&
              !_saving &&
              ((custom && obsStreamServerError(_server.text) != null) ||
                  obsStreamServiceUpdate(
                        current: service,
                        destination: destination,
                        key: _key.text,
                        server: _server.text,
                      ) !=
                      null);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              label('Stream key'),
              BaseAdaptiveTextField(
                controller: _key,
                placeholder: replaces
                    ? 'Key for the new destination'
                    : 'New stream key',
                obscureText: _obscureKey,
                enabled: !_saving && destination != null,
                suffixIcon: KeyRevealToggle(
                  obscured: _obscureKey,
                  onTap: () => setState(() => _obscureKey = !_obscureKey),
                ),
              ),
              hint(switch (destination) {
                ObsStreamDestination.twitch =>
                  'On Twitch: Creator Dashboard > Settings > Stream. OBS '
                      'Blade doesn\'t store it.',
                ObsStreamDestination.youtube =>
                  'In YouTube Studio: Create > Go live > Stream. OBS Blade '
                      'doesn\'t store it.',
                _ => 'OBS Blade doesn\'t store it.',
              }),
              const SizedBox(height: AppSpacing.xl),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: Text(
                    _error!,
                    style: textTheme.bodySmall?.copyWith(
                      color: Theme.of(
                        context,
                      ).extension<AppStatusColors>()!.destructiveText,
                    ),
                  ),
                ),
              StaleGuard(
                child: BaseButton(
                  text: _saving ? 'Saving...' : 'Save in OBS',
                  onPressed: ready ? () => _saveTap(service, replaces) : null,
                ),
              ),
            ],
          );
        },
      ),
    ];
  }
}

/// What OBS is set to right now
class _Current extends StatelessWidget {
  final ObsStreamService service;

  const _Current({required this.service});

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;

    /// WHIP and SRT have a token or nothing at all, that's not a missing key
    final String? key =
        this.service.lock == ObsStreamServiceLock.unsupportedType
        ? null
        : this.service.connectedAccount != null
        ? 'Key comes from the connected account'
        : this.service.hasKey
        ? 'Stream key is set'
        : 'No stream key yet';
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Row(
          children: [
            Icon(
              CupertinoIcons.dot_radiowaves_left_right,
              color: textTheme.bodySmall?.color,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Now in OBS', style: textTheme.bodySmall),
                  Text(
                    this.service.description,
                    style: textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (key != null) Text(key, style: textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
