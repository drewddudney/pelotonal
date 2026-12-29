# An AI coach

Optional. The coach plans everybody's Daily Lift each morning, writes a line about today and about the last workout, and
answers questions in the phone app. It never picks a weight: it chooses movements, sets and repetitions, and the trainer
suggests the weights as always.

**You choose the AI.** A model on your own computer (Ollama, LM Studio, llama.cpp, or any server with the OpenAI chat
interface), a service with that interface, or Claude with your own key. **Whoever runs the model sees the workouts and
notes it is asked about.** Only a model at home keeps them at home.

You can also write a coach of your own. The server and the phone only know the interface in
[coach/docs/COACH_API.md](../coach/docs/COACH_API.md).

## Setting it up

The coach may run on the computer with the server or on a stronger one. You need Python 3.11 or newer.

1. **Tell the server where it will be.** On the [page of your home](HOUSEHOLD.md#5-phones-and-bikes-optional) under *Coach*, or:

       python3 server/manage_gym.py --data ~/pelotonal-data coach http://127.0.0.1:8748/coach --name Coach

   The name is what the app and the coach itself use; pick any. You get a key, shown once. Save it on the coach's computer as
   `~/.config/workout-mcp/token`, readable only by you (`chmod 600`). It works both ways: your server shows it to the coach,
   and the coach signs in with it to read workouts and save plans.
2. **The model and the plans.** In the folder `coach`:

       python3 -m workout_mcp.daily --example-config > ~/.config/workout-mcp/daily.json

   Set your model there, the server's address and the profile keys (`manage_gym.py ... status` lists them):
   [all settings](../coach/README.md#runner-settings). `python3 -m workout_mcp.daily --check` says whether it all answers.
3. **The coach.** Copy `coach/examples/coach.example.json` to `~/.config/workout-mcp/coach.json`.
4. **Start it**, from the folder `coach`:

       python3 -m workout_mcp.service --config ~/.config/workout-mcp/coach.json

   `--check` instead shows what it reaches. `coach/examples/launchd` has templates that start it by itself on a Mac, and the
   daily plans too.

`manage_gym.py ... coach` then says whether everything answers. The phones show the coach the next time they open the app.

## Who sees what

- The phones only ever talk to your server. It passes a question on if that phone may act as that person, and to nobody
  else's coach page. The coach never gets a phone's key.
- The coach answers only on its own computer. When the server runs on another one, `tailscale serve` takes it there with
  HTTPS: [Coach service](../coach/README.md#coach-service).
- The coach may read everybody's workouts and save plans for everybody in the home. To leave somebody out, list the others under
  `profiles` in `coach.json` and `daily.json`.
- What somebody tells the coach stays with that person: it shapes their plans and never anybody else's.
- `manage_gym.py ... coach off` disconnects it. What it saved stays on the computer that ran it.
