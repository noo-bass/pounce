# computer-use

A learn-with-me build of a realtime computer-use agent for the Mac.

- `overlay/`: the Mac app (Swift). It streams your microphone and screen to Gemini Live Duplex 1, shows the model's words next to a floating dot, and carries out its actions. Run it with `overlay/run.sh`.
- `duplex/`: the earlier Python version, kept until the app has been tried live.
