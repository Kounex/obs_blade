// Verbatim examples from Twitch's references, fetched 2026-12-01 - the
// fakes and parsers start from what Twitch documents, not from the code.
// Helix: dev.twitch.tv/docs/api/reference/polls (Get Polls, Create Poll,
// End Poll "Response Example"). EventSub: dev.twitch.tv/docs/eventsub/
// reference/poll ("Event Payload Example" - the notification `payload`).

const String kHelixGetPollsExample = r'''
{
  "data": [
    {
      "id": "ed961efd-8a3f-4cf5-a9d0-e616c590cd2a",
      "broadcaster_id": "141981764",
      "broadcaster_name": "TwitchDev",
      "broadcaster_login": "twitchdev",
      "title": "Heads or Tails?",
      "choices": [
        {
          "id": "4c123012-1351-4f33-84b7-43856e7a0f47",
          "title": "Heads",
          "votes": 0,
          "channel_points_votes": 0
        },
        {
          "id": "279087e3-54a7-467e-bcd0-c1393fcea4f0",
          "title": "Tails",
          "votes": 0,
          "channel_points_votes": 0
        }
      ],
      "channel_points_voting_enabled": false,
      "channel_points_per_vote": 0,
      "status": "ACTIVE",
      "duration": 1800,
      "started_at": "2021-03-19T06:08:33.871278372Z"
    }
  ],
  "pagination": {}
}
''';

const String kHelixCreatePollExample = r'''
{
  "data": [
    {
      "id": "ed961efd-8a3f-4cf5-a9d0-e616c590cd2a",
      "broadcaster_id": "141981764",
      "broadcaster_name": "TwitchDev",
      "broadcaster_login": "twitchdev",
      "title": "Heads or Tails?",
      "choices": [
        {
          "id": "4c123012-1351-4f33-84b7-43856e7a0f47",
          "title": "Heads",
          "votes": 0,
          "channel_points_votes": 0
        },
        {
          "id": "279087e3-54a7-467e-bcd0-c1393fcea4f0",
          "title": "Tails",
          "votes": 0,
          "channel_points_votes": 0
        }
      ],
      "channel_points_voting_enabled": true,
      "channel_points_per_vote": 100,
      "status": "ACTIVE",
      "duration": 1800,
      "started_at": "2021-03-19T06:08:33.871278372Z"
    }
  ]
}
''';

const String kHelixEndPollExample = r'''
{
  "data": [
    {
      "id": "ed961efd-8a3f-4cf5-a9d0-e616c590cd2a",
      "broadcaster_id": "141981764",
      "broadcaster_name": "TwitchDev",
      "broadcaster_login": "twitchdev",
      "title": "Heads or Tails?",
      "choices": [
        {
          "id": "4c123012-1351-4f33-84b7-43856e7a0f47",
          "title": "Heads",
          "votes": 0,
          "channel_points_votes": 0
        },
        {
          "id": "279087e3-54a7-467e-bcd0-c1393fcea4f0",
          "title": "Tails",
          "votes": 0,
          "channel_points_votes": 0
        }
      ],
      "channel_points_voting_enabled": true,
      "channel_points_per_vote": 100,
      "status": "TERMINATED",
      "duration": 1800,
      "started_at": "2021-03-19T06:08:33.871278372Z",
      "ended_at": "2021-03-19T06:11:26.746889614Z"
    }
  ]
}
''';

const String kEventSubPollBeginExample = r'''
{
    "subscription": {
        "id": "f1c2a387-161a-49f9-a165-0f21d7a4e1c4",
        "type": "channel.poll.begin",
        "version": "1",
        "status": "enabled",
        "cost": 0,
        "condition": {
            "broadcaster_user_id": "1337"
        },
         "transport": {
            "method": "webhook",
            "callback": "https://example.com/webhooks/callback"
        },
        "created_at": "2019-11-16T10:11:12.634234626Z"
    },
    "event": {
        "id": "ed961efd-8a3f-4cf5-a9d0-e616c590cd2a",
        "broadcaster_user_id": "1337",
        "broadcaster_user_login": "cool_user",
        "broadcaster_user_name": "Cool_User",
        "title": "Aren't shoes just really hard socks?",
        "choices": [
            {"id": "4c123012-1351-4f33-84b7-43856e7a0f47", "title": "Yeah!"},
            {"id": "279087e3-54a7-467e-bcd0-c1393fcea4f0", "title": "No!"},
            {"id": "6b3f3b44-2c4f-4f4e-9f63-1d0a4f6c2b9e", "title": "Maybe!"}
        ],
        "bits_voting": {
            "is_enabled": false,
            "amount_per_vote": 0
        },
        "channel_points_voting": {
            "is_enabled": true,
            "amount_per_vote": 10
        },
        "started_at": "2020-07-15T17:16:03.17106713Z",
        "ends_at": "2020-07-15T17:21:03.17106713Z"
    }
}
''';

const String kEventSubPollProgressExample = r'''
{
    "subscription": {
        "id": "f1c2a387-161a-49f9-a165-0f21d7a4e1c4",
        "type": "channel.poll.progress",
        "version": "1",
        "status": "enabled",
        "cost": 0,
        "condition": {
            "broadcaster_user_id": "1337"
        },
         "transport": {
            "method": "webhook",
            "callback": "https://example.com/webhooks/callback"
        },
        "created_at": "2019-11-16T10:11:12.634234626Z"
    },
    "event": {
        "id": "ed961efd-8a3f-4cf5-a9d0-e616c590cd2a",
        "broadcaster_user_id": "1337",
        "broadcaster_user_login": "cool_user",
        "broadcaster_user_name": "Cool_User",
        "title": "Aren't shoes just really hard socks?",
        "choices": [
            {"id": "4c123012-1351-4f33-84b7-43856e7a0f47", "title": "Yeah!", "bits_votes": 0, "channel_points_votes": 7, "votes": 12},
            {"id": "279087e3-54a7-467e-bcd0-c1393fcea4f0", "title": "No!", "bits_votes": 0, "channel_points_votes": 4, "votes": 14},
            {"id": "6b3f3b44-2c4f-4f4e-9f63-1d0a4f6c2b9e", "title": "Maybe!", "bits_votes": 0, "channel_points_votes": 7, "votes": 9}
        ],
        "bits_voting": {
            "is_enabled": false,
            "amount_per_vote": 0
        },
        "channel_points_voting": {
            "is_enabled": true,
            "amount_per_vote": 10
        },
        "started_at": "2020-07-15T17:16:03.17106713Z",
        "ends_at": "2020-07-15T17:21:03.17106713Z"
    }
}
''';

const String kEventSubPollEndExample = r'''
{
    "subscription": {
        "id": "f1c2a387-161a-49f9-a165-0f21d7a4e1c4",
        "type": "channel.poll.end",
        "version": "1",
        "status": "enabled",
        "cost": 0,
        "condition": {
            "broadcaster_user_id": "1337"
        },
         "transport": {
            "method": "webhook",
            "callback": "https://example.com/webhooks/callback"
        },
        "created_at": "2019-11-16T10:11:12.634234626Z"
    },
    "event": {
        "id": "ed961efd-8a3f-4cf5-a9d0-e616c590cd2a",
        "broadcaster_user_id": "1337",
        "broadcaster_user_login": "cool_user",
        "broadcaster_user_name": "Cool_User",
        "title": "Aren't shoes just really hard socks?",
        "choices": [
            {"id": "4c123012-1351-4f33-84b7-43856e7a0f47", "title": "Blue", "bits_votes": 0, "channel_points_votes": 70, "votes": 120},
            {"id": "279087e3-54a7-467e-bcd0-c1393fcea4f0", "title": "Yellow", "bits_votes": 0, "channel_points_votes": 40, "votes": 140},
            {"id": "6b3f3b44-2c4f-4f4e-9f63-1d0a4f6c2b9e", "title": "Green", "bits_votes": 0, "channel_points_votes": 70, "votes": 80}
        ],
        "bits_voting": {
            "is_enabled": false,
            "amount_per_vote": 0
        },
        "channel_points_voting": {
            "is_enabled": true,
            "amount_per_vote": 10
        },
        "status": "completed",
        "started_at": "2020-07-15T17:16:03.17106713Z",
        "ended_at": "2020-07-15T17:21:03.17106713Z"
    }
}
''';
