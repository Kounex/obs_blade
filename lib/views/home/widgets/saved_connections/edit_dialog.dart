import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hive_ce/hive.dart';
import 'package:obs_blade/shared/general/base/adaptive_dialog/adaptive_dialog.dart';
import 'package:obs_blade/utils/styling_helper.dart';

import '../../../../models/connection.dart';
import '../../../../models/hidden_scene.dart';
import '../../../../models/hidden_scene_item.dart';
import '../../../../shared/design/design.dart';
import '../../../../shared/dialogs/confirmation.dart';
import '../../../../shared/general/base/adaptive_text_field.dart';
import '../../../../shared/general/connect_host_input.dart';
import '../../../../shared/general/keyboard_number_header.dart';
import '../../../../stores/views/remote_access.dart';
import '../../../../types/enums/hive_keys.dart';
import '../../../../utils/modal_handler.dart';
import '../../../../utils/validation_helper.dart';

class EditConnectionDialog extends StatefulWidget {
  final Connection connection;

  const EditConnectionDialog({super.key, required this.connection});

  @override
  _EditConnectionDialogState createState() => _EditConnectionDialogState();
}

class _EditConnectionDialogState extends State<EditConnectionDialog> {
  late CustomValidationTextEditingController _name;
  late CustomValidationTextEditingController _pw;
  late CustomValidationTextEditingController _hostDomain;
  late CustomValidationTextEditingController _hostIP;
  late CustomValidationTextEditingController _port;

  late bool _isDomain;
  late String _protocolScheme;

  final FocusNode _portFocusNode = FocusNode();

  bool _obscurePW = true;

  @override
  void initState() {
    super.initState();
    _name = CustomValidationTextEditingController(
      text: this.widget.connection.name,
      check: _nameValidator,
    );

    _hostDomain = CustomValidationTextEditingController(
      text:
          this.widget.connection.isDomain != null &&
              this.widget.connection.isDomain!
          ? this.widget.connection.host.split('://').last
          : null,
      check: ValidationHelper.minLengthValidator,
    );
    _hostIP = CustomValidationTextEditingController(
      text:
          this.widget.connection.isDomain == null ||
              !this.widget.connection.isDomain!
          ? this.widget.connection.host
          : null,
      check: ValidationHelper.ipValidator,
    );

    _port = CustomValidationTextEditingController(
      text: this.widget.connection.port?.toString() ?? '',
      check: (text) => (text?.isNotEmpty ?? false)
          ? ValidationHelper.portValidator(text)
          : null,
    );

    _pw = CustomValidationTextEditingController(
      text: this.widget.connection.pw,
    );

    _isDomain = this.widget.connection.isDomain ?? false;

    _protocolScheme = _isDomain
        ? this.widget.connection.host.contains('://')
              ? '${this.widget.connection.host.split('://')[0]}://'
              : ''
        : 'ws://';
  }

  String? _nameValidator(String? name) => (name?.trim().isEmpty ?? true)
      ? 'Please provide a name!'
      : name?.trim() != this.widget.connection.name &&
            Hive.box<Connection>(
              HiveKeys.SavedConnections.name,
            ).values.any((connection) => connection.name == name)
      ? 'Name already in use!'
      : null;

  @override
  Widget build(BuildContext context) {
    return BaseAdaptiveDialog(
      titleWidget: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Flexible(child: Text('Edit Connection')),
          CupertinoButton(
            padding: const EdgeInsets.only(right: AppSpacing.xs),
            minSize: 0,
            child: Text(
              'Delete',
              style: TextStyle(
                color: Theme.of(
                  context,
                ).extension<AppStatusColors>()!.destructiveText,
              ),
            ),
            onPressed: () {
              ModalHandler.showBaseDialog(
                context: context,
                dialogWidget: ConfirmationDialog(
                  title: 'Delete Connection',
                  body:
                      'Are you sure you want to delete this connection? This action can\'t be undone!',
                  isYesDestructive: true,
                  onOk: (_) {
                    Navigator.of(context).pop();
                    releaseRemoteDevice(this.widget.connection);
                    this.widget.connection.delete();
                  },
                ),
              );
            },
          ),
        ],
      ),
      bodyWidget: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (StylingHelper.isApple(context))
            const SizedBox(height: AppSpacing.md),
          const Text(
            'Change the following information to change your saved connection',
            textAlign: TextAlign.left,
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: BaseAdaptiveTextField(
                  controller: _name,
                  errorPaddingAlways: true,
                  placeholder: 'Name',
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              SizedBox(
                width: MediaQuery.textScalerOf(context).scale(64.0),
                child: KeyboardNumberHeader(
                  focusNode: _portFocusNode,
                  child: BaseAdaptiveTextField(
                    controller: _port,
                    focusNode: _portFocusNode,
                    errorPaddingAlways: true,
                    style: const TextStyle(fontFeatures: kTabularFigures),
                    placeholder: 'Port',
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  ),
                ),
              ),
            ],
          ),
          ConnectHostInput(
            domainMode: _isDomain,
            hostIP: _hostIP,
            hostDomain: _hostDomain,
            manual: true,
            showHelp: false,
            protocolScheme: _protocolScheme,
            onChangeMode: (domainMode) =>
                setState(() => _isDomain = domainMode ?? false),
            onChangeProtocolScheme: (protocolScheme) =>
                setState(() => _protocolScheme = protocolScheme ?? 'ws://'),
          ),
          BaseAdaptiveTextField(
            controller: _pw,
            placeholder: 'Password',
            autocorrect: false,
            obscureText: _obscurePW,
            suffixIcon: StylingHelper.isApple(context)
                ? Container(
                    decoration: BoxDecoration(
                      /// Neutral fill (same idiom as the decorative icon
                      /// tiles) instead of a hardcoded grey swatch
                      color:
                          (Theme.of(context).brightness == Brightness.dark
                                  ? Colors.white
                                  : Colors.black)
                              .withValues(alpha: 0.07),
                      borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(AppRadius.sm),
                      ),
                    ),

                    /// Dead GestureDetector tap -> physical [Pressable]
                    /// feedback (same toggle callback)
                    child: Pressable(
                      onTap: () => setState(() => _obscurePW = !_obscurePW),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        child: Icon(
                          _obscurePW ? Icons.visibility_off : Icons.visibility,
                          size: 20.0,
                        ),
                      ),
                    ),
                  )
                : IconButton(
                    icon: Icon(
                      _obscurePW ? Icons.visibility_off : Icons.visibility,
                    ),
                    onPressed: () => setState(() => _obscurePW = !_obscurePW),
                  ),
          ),
          // const SizedBox(height: 8.0),
        ],
      ),
      actions: [
        DialogActionConfig(isDefaultAction: true, child: const Text('Cancel')),
        DialogActionConfig(
          child: const Text('Save'),
          popOnAction: false,
          onPressed: (_) {
            CustomValidationTextEditingController host = _isDomain
                ? _hostDomain
                : _hostIP;
            if (_name.isValid && host.isValid && _port.isValid) {
              String newName = _name.text.trim();
              String newHost =
                  '${_isDomain ? _protocolScheme : ""}${host.text.trim()}';

              /// Since [HiddenScene] and [HiddenSceneItem] elements are based on the
              /// connection name and host, once the user updates the connection, we need
              /// to update these elements as well to preserve the status
              if (newName != this.widget.connection.name ||
                  newHost != this.widget.connection.host) {
                Hive.box<HiddenScene>(HiveKeys.HiddenScene.name).values.forEach(
                  (hiddenScene) {
                    if (hiddenScene.connectionName ==
                            this.widget.connection.name ||
                        (hiddenScene.connectionName == null &&
                            hiddenScene.host == this.widget.connection.host)) {
                      hiddenScene.connectionName = newName;
                      hiddenScene.host = newHost;
                      hiddenScene.save();
                    }
                  },
                );

                Hive.box<HiddenSceneItem>(
                  HiveKeys.HiddenSceneItem.name,
                ).values.forEach((hiddenSceneItem) {
                  if (hiddenSceneItem.connectionName ==
                          this.widget.connection.name ||
                      (hiddenSceneItem.connectionName == null &&
                          hiddenSceneItem.host ==
                              this.widget.connection.host)) {
                    hiddenSceneItem.connectionName = newName;
                    hiddenSceneItem.host = newHost;
                    hiddenSceneItem.save();
                  }
                });
              }

              this.widget.connection.name = newName;
              this.widget.connection.host = newHost;
              this.widget.connection.port = int.tryParse(_port.text);

              /// Untrimmed: OBS accepts leading/trailing spaces, and a
              /// rename alone must not break a working password
              this.widget.connection.pw = _pw.text;
              this.widget.connection.isDomain = _isDomain;
              this.widget.connection.save();
              Navigator.of(context).pop();
            }
          },
        ),
      ],
    );
  }
}
