# Friends in other homes

See what your friends lift and ride, cheer them on and try their workouts, on the trainer and on the phone. It's off until you turn it
on, for yourself only.

<p align="center">
  <img src="pictures/trainer/friends.jpg" width="30%" alt="Friends on the trainer: who worked out, new bests and reactions">
  <img src="pictures/trainer/friend-code.jpg" width="30%" alt="Your friend code to scan">
</p>
<p align="center"><sub>Real screens with made-up people.</sub></p>

We built it in December 2026 and tried it with made-up friends on one computer. It hasn't been used between two real homes yet.

## Turn it on

- **On the trainer:** tap your picture at the top, then **Friends**.
- **On the phone:** **Profile → Friends**. The phone's key has to be one that may change this person's workouts.

Choose a nickname and what you want to share: your workouts, your rides, both or nothing. Only what you finish from then on is shared,
never what you did before.

## Add a friend

Everybody has a friend code. It begins with `npub1` and is long, so nobody has to type it: send it from the phone, or scan it from the other
screen. People of your own home who use Friends show up by themselves.

You follow each other separately. When you add a friend, you see what they share; for them to see yours, they add you.

## Share a workout

Open one of your own workouts and tap **Share with friends**. A friend taps **Save workout** and has it among their own. Your
weights don't go along: their trainer chooses from what they lifted.

## What others can see

**Everything you share is public.** There is no private group: anybody on the internet can read it, whether you added them or not.

| Shared | Never shared |
| --- | --- |
| your nickname | the name of your profile, or who else lives with you |
| a finished workout: its name, when, how long, the total in pounds, sets and reps, and which movements had a new best | your heart rate, body data and the weights you used |
| a finished ride: its name, when, how long, how far, average power and cadence | your rides' heart rate and zones |
| a workout you chose to share: movements, sets, reps and rests | workouts you didn't share |
| your reactions, and the code of whoever you react to | a list of whom you follow. The relays can tell, though, from whose posts your server asks for |

**Take it back** removes a post, and **Take back everything I shared** removes all of them. That asks every server that has a copy to delete it.
Nobody can force them to, and somebody may have kept a copy.

## How it works

Your server at home passes the posts on; the trainer and the phone only talk to your server. It uses [Nostr](https://nostr.com), an open network of
public servers called relays. These four are the usual ones: `nos.lol`, `relay.damus.io`, `relay.snort.social` and `relay.primal.net`. They see your
home's internet address, as every website does. As long as nobody in your home has turned Friends on, your server never contacts them.

You can choose others, for example one that you run yourself. Your friends have to use at least one of the same:

    python3 server/manage_gym.py --data ~/pelotonal-data friends --relay wss://relay.example.org
    python3 server/manage_gym.py --data ~/pelotonal-data friends --usual

The first line replaces the usual ones, the second brings them back. `friends` alone shows which are in use.

Your code belongs to a key that is made in your data folder and stays there. There is no account and no password: with a new, empty data folder you
get a new code, and what you shared under the old one can't be taken back any more. The [backup](HOUSEHOLD.md#backup-and-moving) holds the key.

## Friends who use Swonal

The posts have the form of **Swocial**, the feed of [Swonal](https://github.com/brombomb/swonal-ui), which is open source too. So people with Swonal and people with
Pelotonal can follow each other with the same codes. A workout from Swonal can only be saved when our list has all of its movements, by name.

We tested this against Swonal's code and its public posts, not with a Swonal machine. Swonal doesn't know rides; it should show one as a workout without sets.

## When something doesn't work

| What you see | What it means |
| --- | --- |
| "The internet does not answer" | The computer with the server is offline, or a firewall keeps the relays away |
| "on its way" on your post | It hasn't reached a relay yet. Your server keeps trying for three days |
| A friend's workout isn't there | Your server looks every 15 minutes, and about every 45 seconds while the page is open. Is their sharing on? Do you share a relay? |
| **Friends** is missing on the phone | The phone's key may only look, or the server is older than 1.2 |
