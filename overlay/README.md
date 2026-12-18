# overlay

A floating dot above every window, with an optional text bubble. Clicks pass straight through it.

```bash
cd overlay && swift run
```

Then type commands, one per line. Positions are screen points from the top-left of the main screen:

```
point 400 300
say Hello, I can see your screen
hide
```

Any program can drive it by writing those lines to its standard input. It quits when that input closes.
