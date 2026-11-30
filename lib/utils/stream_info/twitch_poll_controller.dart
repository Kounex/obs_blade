import '../../types/classes/twitch/twitch_poll.dart';
import 'twitch_poll_backend.dart';
import 'twitch_poll_draft.dart';
import 'twitch_vote_controller.dart';

/// The own channel's polls: start one from a [TwitchPollDraft], end it
/// (results stay in chat a while) or remove it (ended and taken off the
/// channel). See [TwitchVoteController] for the shared state machine.
class TwitchPollController extends TwitchVoteController<TwitchPoll> {
  final TwitchPollBackend polls;

  TwitchPollController(this.polls, {super.now}) : super(polls);

  @override
  String get kindName => 'poll';

  @override
  TwitchPoll merge(TwitchPoll older, TwitchPoll newer) => older.merge(newer);

  /// Whether a new poll can start: none running, nothing out
  bool get canStart =>
      this.access == TwitchVoteAccess.ready &&
      this.current == null &&
      !this.busy;

  /// Starts [draft]. Never retried on its own (a timeout may have started
  /// it - the next try's "already running" loads it).
  Future<bool> start(TwitchPollDraft draft) async {
    if (!draft.isValid || this.current != null) return false;
    return this.runWrite('start', () => this.polls.create(draft), create: true);
  }

  /// Ends the running poll: [archive] false = TERMINATED (Twitch shows
  /// the results in chat a while), true = ARCHIVED (gone from chat).
  Future<bool> end({bool archive = false}) async {
    final current = this.current;
    if (current == null) return false;
    return this.runWrite(
      archive ? 'remove' : 'end',
      () => this.polls.end(current.id, archive: archive),
    );
  }
}
