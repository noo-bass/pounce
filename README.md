# Pounce

A learn-with-me build of a realtime computer-use agent for the Mac. You talk to Kibby, a cat who sits on a cloud at the top of your screen. She watches your screen, hears you through the microphone, answers in a speech bubble, and uses your Mac with her own paw: pressing buttons by name, choosing menus, typing, and clicking in the background without taking your mouse pointer.

- `pounce/`: Pounce, the Mac app (Swift). Download it from [Releases](https://github.com/noo-bass/pounce/releases), or build it yourself with `pounce/run.sh`. See [pounce/README.md](pounce/README.md).
- `duplex/`: the first Python prototype, where this started.

It talks to Google's `gemini-live-1` model. Bring your own Gemini API key from [Google AI Studio](https://aistudio.google.com/apikey); on the free tier, Google may use what you send to improve its products.

## Credits

- Background clicks without moving the pointer use the recipe from [Warp's computer-use code](https://github.com/warpdotdev/warp/blob/main/crates/computer_use/src/mac/mouse.rs): stamping the click with its window and its position inside the window.
- Accessibility-first actions are modelled on [Peekaboo](https://github.com/steipete/Peekaboo) and Microsoft's [UFO2](https://arxiv.org/abs/2504.14603).

## Licence

MIT, see [LICENSE](LICENSE).
