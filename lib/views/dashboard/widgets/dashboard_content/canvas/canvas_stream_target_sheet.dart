import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:hive_ce/hive.dart';

import '../../../../../shared/design/design.dart';
import '../../../../../shared/general/base/adaptive_text_field.dart';
import '../../../../../shared/general/base/button.dart';
import '../../../../../shared/general/base/sheet.dart';
import '../../../../../shared/general/cupertino_dropdown.dart';
import '../../../../../stores/views/canvas_view.dart';
import '../../../../../types/classes/api/aitum_stream_target.dart';
import '../../../../../types/enums/hive_keys.dart';
import '../../../../../types/enums/settings_keys.dart';
import '../scene_content/media_hub/media_hub_arrange_sheet.dart'
    show currentMediaHubConnectionKey;

/// Server + stream key of the viewed canvas' own stream (Aitum Vertical) -
/// TikTok hands out a new key for every stream. Write-only: Aitum can't
/// tell what is set right now, so the sheet shows what the app sent last
/// (server and output, never the key) and an empty field leaves OBS' value.
///
/// Pops `true` when the values were only saved, `false` when the stream was
/// started with them.
class CanvasStreamTargetSheet extends StatefulWidget {
  final CanvasViewStore canvasStore;

  const CanvasStreamTargetSheet({super.key, required this.canvasStore});

  @override
  State<CanvasStreamTargetSheet> createState() =>
      _CanvasStreamTargetSheetState();
}

class _CanvasStreamTargetSheetState extends State<CanvasStreamTargetSheet> {
  final _server = CustomValidationTextEditingController(
    check: aitumServerError,
  );
  final _key = CustomValidationTextEditingController(
    check: aitumStreamKeyError,
  );

  /// Read once: the connection can't change under an open sheet
  final String? _connectionKey = currentMediaHubConnectionKey();
  late final AitumStreamTargets _remembered;

  /// Null until the user picked one, when there's no safe guess
  int? _output;

  /// The outputs' names, null when nothing names them
  List<String>? _names;

  /// Until it's known whether something names them, a preselected output
  /// could be the wrong one
  bool _loadingOutputs = true;

  bool _obscureKey = true;
  bool _sending = false;
  bool _failed = false;

  Box<dynamic> get _settings => Hive.box<dynamic>(HiveKeys.Settings.name);

  @override
  void initState() {
    super.initState();
    _remembered = AitumStreamTargets.read(
      _settings.get(SettingsKeys.AitumStreamTargets.name),
      _connectionKey,
    );
    _loadOutputs();
  }

  @override
  void dispose() {
    _server.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _loadOutputs() async {
    final names = await this.widget.canvasStore.loadAitumOutputNames();
    if (!this.mounted) return;
    _names = names;
    _loadingOutputs = false;
    _pickOutput(_remembered.initialOutput(names));
  }

  /// What was sent to [output] last
  String _rememberedServer(int? output) => output == null
      ? ''
      : _remembered.servers[aitumOutputKey(_names, output)] ?? '';

  void _pickOutput(int? output) {
    /// A server the user typed stays, the remembered one follows the output
    if (_server.text == _rememberedServer(_output)) {
      _server.text = _rememberedServer(output);
    }
    setState(() => _output = output);
  }

  Future<void> _send({required bool goLive}) async {
    final int? output = _output;
    if (output == null) return;

    /// Both, so both errors show at once
    final bool serverValid = _server.isValid;
    final bool keyValid = _key.isValid;
    if (!serverValid || !keyValid) return;

    final CanvasViewStore canvasStore = this.widget.canvasStore;
    final String server = _server.text.trim();
    final String key = _key.text.trim();

    setState(() {
      _sending = true;
      _failed = false;
    });
    final bool sent = await canvasStore.updateAitumStreamTarget(
      output: output,
      server: server.isEmpty ? null : server,
      key: key.isEmpty ? null : key,
    );
    if (sent) {
      _remember(output, server.isEmpty ? null : server);
      if (goLive) await canvasStore.setAitumStreaming(true);
    }
    if (!this.mounted) return;
    if (sent) {
      Navigator.of(context).pop(!goLive);
    } else {
      setState(() {
        _sending = false;
        _failed = true;
      });
    }
  }

  void _remember(int output, String? server) {
    final connectionKey = _connectionKey;
    if (connectionKey == null) return;
    unawaited(
      _settings.put(
        SettingsKeys.AitumStreamTargets.name,
        AitumStreamTargets.write(
          _settings.get(SettingsKeys.AitumStreamTargets.name),
          connectionKey,
          _remembered.withUsed(aitumOutputKey(_names, output), server),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final CanvasViewStore canvasStore = this.widget.canvasStore;
    final TextTheme textTheme = Theme.of(context).textTheme;

    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Text(text, style: textTheme.labelLarge),
    );
    Widget hint(String text) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Text(text, style: textTheme.bodySmall),
    );

    /// A remembered output past the unnamed choices stays selectable
    final int? picked = _output;
    final int outputs =
        _names?.length ?? math.max(kAitumUnnamedOutputs, (picked ?? 0) + 1);

    return Observer(
      builder: (context) {
        final bool streaming = canvasStore.aitumStatus.streaming;
        final String? note = !canvasStore.canControlViewedCanvas
            ? canvasStore.liveControlBlockedReason ??
                  'This canvas isn\'t in OBS anymore'
            : streaming
            ? 'This canvas is streaming right now. Changes are used the next '
                  'time you start its stream.'
            : canvasStore.isDualFormat(canvasStore.viewedCanvas)
            ? 'This canvas already goes to Twitch with the main stream (Dual '
                  'Format). This is its separate stream, e.g. to TikTok.'
            : null;

        return BaseSheetScaffold(
          header: BaseSheetTitle(
            'Stream key',
            subtitle: canvasStore.viewedCanvas?.name,
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.sm),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.lg),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        CupertinoIcons.info_circle,
                        size: 16.0,
                        color: textTheme.bodySmall?.color,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(child: Text(note, style: textTheme.bodySmall)),
                    ],
                  ),
                ),
              label('Output'),
              CupertinoDropdown<int?>(
                value: picked,
                items: [
                  if (picked == null)
                    DropdownMenuItem(
                      child: Text(
                        _loadingOutputs ? 'Checking...' : 'Pick an output',
                      ),
                    ),
                  if (!_loadingOutputs)
                    for (int i = 0; i < outputs; i++)
                      DropdownMenuItem(
                        value: i,
                        child: Text(
                          aitumOutputName(_names, i),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                ],
                onChanged: _sending || _loadingOutputs
                    ? null
                    : (output) {
                        if (output != null) _pickOutput(output);
                      },
              ),
              if (_names == null && !_loadingOutputs)
                hint(
                  'More than one output in Aitum Vertical\'s streaming '
                  'settings? Count from the top - the key of the one picked '
                  'here is replaced.',
                ),
              const SizedBox(height: AppSpacing.lg),
              label('Server'),
              BaseAdaptiveTextField(
                controller: _server,
                placeholder: 'rtmp://...',
                keyboardType: TextInputType.url,
                enabled: !_sending,
              ),
              hint('Leave empty to keep the one in OBS'),
              const SizedBox(height: AppSpacing.lg),
              label('Stream key'),
              BaseAdaptiveTextField(
                controller: _key,
                placeholder: 'New stream key',
                obscureText: _obscureKey,
                enabled: !_sending,
                suffixIcon: _RevealToggle(
                  obscured: _obscureKey,
                  onTap: () => setState(() => _obscureKey = !_obscureKey),
                ),
              ),
              hint(
                'Never stored in OBS Blade. OBS can\'t show the current one '
                'here.',
              ),
              const SizedBox(height: AppSpacing.xl),
              if (_failed)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.md),
                  child: Text(
                    'Couldn\'t send this to Aitum Vertical. Try again.',
                    style: textTheme.bodySmall?.copyWith(
                      color: Theme.of(
                        context,
                      ).extension<AppStatusColors>()!.destructiveText,
                    ),
                  ),
                ),
              ListenableBuilder(
                listenable: Listenable.merge([_server, _key]),
                builder: (context, _) {
                  final bool ready =
                      canvasStore.canControlViewedCanvas &&
                      picked != null &&
                      !_sending;
                  final bool hasKey = _key.text.trim().isNotEmpty;
                  final bool hasAny = hasKey || _server.text.trim().isNotEmpty;
                  return StaleGuard(
                    child: Row(
                      children: [
                        Expanded(
                          child: BaseButton(
                            text: 'Save',
                            secondary: !streaming,
                            onPressed: ready && hasAny
                                ? () => _send(goLive: false)
                                : null,
                          ),
                        ),
                        if (!streaming) ...[
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: BaseButton(
                              text: 'Save & go live',
                              onPressed: ready && hasKey
                                  ? () => _send(goLive: true)
                                  : null,
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
              if (!streaming && _names?.length != 1)
                hint(
                  'Going live starts every output that is turned on in Aitum '
                  'Vertical, not only this one.',
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Show / hide the key - 44 pt wide, as tall as the field
class _RevealToggle extends StatelessWidget {
  final bool obscured;
  final VoidCallback onTap;

  const _RevealToggle({required this.obscured, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: this.obscured ? 'Show stream key' : 'Hide stream key',
    excludeSemantics: true,
    child: Pressable(
      onTap: this.onTap,
      child: SizedBox(
        width: 44.0,
        height: 32.0,
        child: Icon(
          this.obscured ? Icons.visibility_off : Icons.visibility,
          size: 20.0,
          color: Theme.of(context).textTheme.bodySmall?.color,
        ),
      ),
    ),
  );
}
