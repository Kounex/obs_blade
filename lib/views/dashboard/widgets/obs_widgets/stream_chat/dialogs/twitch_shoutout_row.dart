import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:get_it/get_it.dart';

import '../../../../../../stores/views/twitch_chat.dart';
import '../../../../../../utils/styling_helper.dart';
import '../../../../../../utils/twitch/twitch_shoutout.dart';
import '../twitch_device_code_dialog.dart';
import 'mod_action_sheet.dart';

/// "Shoutout `name`" row for the Twitch user card and message mod sheet
/// (broadcaster and mods, in the selected room -
/// [TwitchChatStore.canOfferShoutoutTo] decides whether it shows at all;
/// the caller checks it).
///
/// Three states: available (tap sends it - no confirmation, like
/// Twitch's own card and `/shoutout`), in flight (spinner, taps ignored,
/// the rest of the sheet stays usable) and - for a token from before
/// the stream tools scopes - "Sign in again for shoutouts", which starts
/// the device flow. When the call ends the row closes its sheet (if it
/// is still open) and hands the words to [onDone], which toasts on the
/// chat view - the sheet's own context is gone by then; a sheet
/// dismissed while the call was out still gets its toast.
class TwitchShoutoutRow extends StatefulWidget {
  /// Twitch user id of the channel to shout out
  final String userId;

  /// Their display name, for the label and the toast
  final String name;

  /// Shows the outcome - hosted by the chat view's context
  final void Function(String message) onDone;

  /// True while the call is out - a sheet with other actions disables
  /// them meanwhile (the mod sheet's re-entrancy guard)
  final ValueChanged<bool>? onBusy;

  /// Another action of the sheet is running: the row is disabled
  final bool enabled;

  const TwitchShoutoutRow({
    super.key,
    required this.userId,
    required this.name,
    required this.onDone,
    this.onBusy,
    this.enabled = true,
  });

  @override
  State<TwitchShoutoutRow> createState() => _TwitchShoutoutRowState();
}

class _TwitchShoutoutRowState extends State<TwitchShoutoutRow> {
  bool _sending = false;

  TwitchChatStore get _store => GetIt.instance<TwitchChatStore>();

  Future<void> _send() async {
    if (this._sending) return;
    final store = this._store;

    /// Captured now: the text names the room the shoutout was sent in
    final ownRoom = store.isViewingOwnChannel;
    final room = store.effectiveBroadcasterLogin;
    final route = ModalRoute.of(this.context);
    this.setState(() => this._sending = true);
    this.widget.onBusy?.call(true);
    final result = await store.sendShoutout(this.widget.userId);

    /// Only this row's sheet - never a dialog opened over it meanwhile
    if (this.mounted) {
      if (route?.isCurrent ?? false) {
        Navigator.of(this.context).pop();
      } else {
        this.setState(() => this._sending = false);
        this.widget.onBusy?.call(false);
      }
    }
    this.widget.onDone(
      twitchShoutoutText(
        result,
        name: this.widget.name,
        room: ownRoom ? null : room,
      ),
    );
  }

  /// The sign-in-again row: re-checks the scope on tap, so a sheet left
  /// open through a sign-in sends instead of asking again
  void _signInOrSend() =>
      this._store.canShoutout ? this._send() : startTwitchLogin(this.context);

  /// Rebuilds on sign-in state ([TwitchChatStore.authState] - the scope
  /// getters are plain reads of the stored token, which a new sign-in
  /// replaces while this sheet may stay open)
  @override
  Widget build(BuildContext context) => Observer(
    builder: (context) {
      this._store.authState;
      return this._row(context);
    },
  );

  Widget _row(BuildContext context) {
    if (!this._store.canShoutout) {
      return chatActionRowCard(
        context,
        icon: Icons.campaign_outlined,
        label: 'Sign in again for shoutouts',
        onTap: this.widget.enabled ? this._signInOrSend : null,
      );
    }
    if (this._sending) {
      return Semantics(
        liveRegion: true,
        child: chatActionRowCard(
          context,
          icon: Icons.campaign_outlined,
          label: 'Sending shoutout…',
          onTap: null,
          leading: StylingHelper.isApple(context)
              ? const CupertinoActivityIndicator(radius: 8.0)
              : const SizedBox(
                  width: 16.0,
                  height: 16.0,
                  child: CircularProgressIndicator(strokeWidth: 2.0),
                ),
        ),
      );
    }
    return chatActionRowCard(
      context,
      icon: Icons.campaign_outlined,
      label: 'Shoutout ${this.widget.name}',
      onTap: this.widget.enabled ? this._send : null,
    );
  }
}

/// What the user is told after a shoutout to [name]. [room] is the
/// channel's login when it isn't the user's own (null = own channel).
String twitchShoutoutText(
  TwitchShoutoutResult result, {
  required String name,
  String? room,
}) => switch (result) {
  TwitchShoutoutResult.sent => 'Shoutout sent to $name',
  TwitchShoutoutResult.notLive =>
    room == null
        ? 'Shoutouts only work while you\'re live'
        : 'Shoutouts only work while $room is live',
  TwitchShoutoutResult.self => 'A channel can\'t shout itself out',
  TwitchShoutoutResult.notModerator =>
    room == null
        ? 'Twitch didn\'t allow this shoutout'
        : 'You\'re no longer a moderator in $room, so the shoutout '
              'wasn\'t sent',
  TwitchShoutoutResult.notAllowed =>
    'Twitch doesn\'t allow a shoutout to $name from this channel',
  TwitchShoutoutResult.cooldown =>
    'Shoutout limit reached: one every 2 minutes, and one per channel '
        'an hour. Try again in a bit.',
  TwitchShoutoutResult.targetCooldown =>
    '$name already got a shoutout in the last hour. Twitch allows one '
        'per channel every 60 minutes.',
  TwitchShoutoutResult.signInAgain =>
    'Sign in to Twitch again to send shoutouts',
  TwitchShoutoutResult.failed =>
    'Couldn\'t send the shoutout. Check your connection and try again.',
};
