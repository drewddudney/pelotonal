"""workout_mcp: a Model Context Protocol server for a self-hosted strength-trainer companion API.

It lets a language model read training history (workouts, sets, movement history, readiness) and propose a
"Daily Lift" plan that the companion turns into a custom workout. Plans never carry weights or training modes:
the trainer keeps choosing loads itself.

Python standard library only. Run it with `python3 -m workout_mcp --stdio`.
"""

__version__ = '0.2.0'
SERVER_NAME = 'workout-mcp'
SERVER_TITLE = 'Workout MCP'
