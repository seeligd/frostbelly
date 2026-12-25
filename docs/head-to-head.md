# Head to head with a friend: plan

Status: proposal, nothing built yet. API notes come from the GameKit headers in the OS 27 SDK.

## What it feels like
1. Tap **Race a friend**, pick a course, and invite someone.
2. They accept, you both pick a character, and one countdown starts on both screens.
3. You see each other on the slope, solid and in full colour, with a small name tag and a marker on the progress bar.
4. Results show both times and **Rematch**.

## How it works
**Each device runs its own racer.** Your steering never waits for the network. Each side sends where its racer is, and the other side draws it. The alternative, both devices simulating both racers from shared inputs, would add input delay and break on the smallest floating-point difference between devices.

This is what the ghost already does: `Snapshot` is one racer at one instant, `Puppet` animates it, and the renderer draws any number of `others`. A friend is a ghost whose samples arrive live.

| Piece | Approach |
|---|---|
| Connection | `GKMatch`, peer to peer, two players. No server of ours. |
| Position | `Snapshot` (52 bytes) plus sequence number and race time, 30 times a second, sent *unreliable*. Late packets are dropped. |
| Drawing the friend | About 0.1 s in the past, blended between snapshots. If packets stop, coast briefly along the last velocity, then fade. |
| Hello, ready, start, finish, rematch | Sent *reliable*. Hello carries protocol version, game build and course, so mismatched versions get a clear message instead of a broken race. |
| Shared start | Swap a few timestamps to estimate the clock difference, then agree on a start moment. |
| Winner | Lowest race time on each racer's own clock, not whose message arrives first. |
| Dropping out | Game Center can re-invite in 1v1 matches. Otherwise finish alone and the time still counts. |
| Pausing | The menu opens but the race carries on. |

## Inviting
- **Game Center invitation** (`GKMatchmakerViewController`, invite-only mode): the system's friend picker. Build first.
- **Party code or link** (`GKGameActivity`, OS 26 and later): share a short code or URL. Needs an activity set up in App Store Connect. Build second.
- No matchmaking with strangers.

## Build order
1. **Race session without a network.** Messages, clock sync, buffering and the finish rule in `SnowCore`, tested through a fake link with delay, jitter, loss and reordering.
2. **Second racer in the game.** A debug mode that races the autopilot over that fake link: name tag, progress marker, two-player results.
3. **Game Center.** Sign-in, invitations, match, reconnection. Adds the Game Center capability to the app ID and both targets, and outgoing network access for the sandboxed Mac app.
4. **Real devices.** iPhone against Mac, then over cellular, then with a friend.
5. **Party codes, rematch polish, and sending a friend your ghost** for when you are not both online.

## Decisions
| Question | Recommendation |
|---|---|
| Do racers bump into each other? | Not at first. Each device sees the other slightly in the past, so contact would look unfair to one side. Gentle nudges could come later. |
| Shared fish and power-ups? | No. Each player has their own, so nothing vanishes just before you reach it. |
| Different characters? | Yes. Averaged over the four courses, an autopilot finishes within about 2% with any of them, though each course suits someone. |
| Help for whoever is behind? | None. Perhaps an optional slipstream later. |

## Needed from David
- **A second Game Center account** for step 4, signed in on another device.
- **A way to give a friend the build.** The TestFlight group is just you today. A friend can join as an internal tester, which means adding them to the App Store Connect team, or as an external tester, which needs Apple's beta review.

## Risks
- Some networks block direct connections, and Apple does not document how often. Step 4 has to measure this. The session code will not depend on GameKit, so another transport could replace it.
- Times are reported by each player's own device, so a modified app could cheat. Fine between friends; not enough for public leaderboards.
