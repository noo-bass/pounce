# /// script
# requires-python = ">=3.11"
# dependencies = [
#     "google-genai>=3.11",
#     "sounddevice",
#     "numpy",
#     "mss",
#     "pillow",
#     "python-dotenv",
# ]
# ///
"""Talk to gemini-live-duplex-1 while it hears the microphone and watches the screen."""

import asyncio
import base64
import contextlib
import io
import json
import os
import sys
import time
from datetime import datetime
from pathlib import Path

MODEL = "gemini-live-duplex-1"
MICROPHONE_RATE = 16_000
MICROPHONE_CHUNK_SECONDS = 0.1  # the docs pace audio in 100 ms chunks
LONGEST_SCREEN_EDGE = 1280
JPEG_QUALITY = 80
SECONDS_BETWEEN_FRAMES = 1.0  # the server silently drops frames sent faster than 1 per second
SYSTEM_INSTRUCTION = (
    "You can hear the user and see their Mac screen once per second. "
    "Talk with them about what is on the screen. Keep replies short. "
    "Whenever you refer to something specific on screen, or the user asks where something is, "
    "call point_at with that element's text exactly as it appears on screen, and keep talking while you point. "
    "When the user asks you to do something on the Mac, use the mouse and keyboard functions. "
    "Coordinates are pixels in the screen frames you see, from the top-left. "
    "Keyboard shortcuts on this Mac use cmd, for example cmd+c to copy."
)
OVERLAY_BINARY = Path(__file__).resolve().parent.parent / "overlay/.build/debug/Overlay"
OVERLAY_REPLY_TIMEOUT_SECONDS = 3.0
CONFIRM_ACTIONS = "--confirm-actions" in sys.argv
ACTIONS_THAT_ONLY_LOOK = {"point_at", "screenshot", "zoom", "cursor_position", "wait"}
COORDINATE_FIELDS = ("coordinate", "start_coordinate", "region")

POINT = {"type": "array", "items": {"type": "number"}, "description": "[x, y] in frame pixels."}
MODIFIERS = {
    "type": "string",
    "description": "Optional modifier keys to hold: shift, ctrl, alt, cmd, or a +-joined combo like cmd+shift.",
}
CLICK = ("Defaults to the current cursor position when coordinate is left out.", {"coordinate": POINT, "text": MODIFIERS}, [])
# Names and inputs match Claude's computer use toolset, which the overlay implements.
FUNCTIONS = {
    "point_at": (
        "Point the on-screen cursor at a visible element (button, menu, field, link). "
        "Use the element's text exactly as it appears on screen.",
        {"label": {"type": "string", "description": "The element's visible text."}},
        ["label"],
    ),
    "screenshot": ("Save a full screenshot.", {}, []),
    "zoom": (
        "Save a close-up of part of the screen.",
        {"region": {"type": "array", "items": {"type": "number"}, "description": "[x0, y0, x1, y1] in frame pixels: top-left and bottom-right corners."}},
        ["region"],
    ),
    "left_click": ("Left click. " + CLICK[0], CLICK[1], CLICK[2]),
    "right_click": ("Right click. " + CLICK[0], CLICK[1], CLICK[2]),
    "middle_click": ("Middle click. " + CLICK[0], CLICK[1], CLICK[2]),
    "double_click": ("Double click. " + CLICK[0], CLICK[1], CLICK[2]),
    "triple_click": ("Triple click, for example to select a line. " + CLICK[0], CLICK[1], CLICK[2]),
    "left_click_drag": (
        "Press the left button at start_coordinate, drag to coordinate, and release.",
        {"start_coordinate": POINT, "coordinate": POINT, "text": MODIFIERS},
        ["start_coordinate", "coordinate"],
    ),
    "mouse_move": ("Move the mouse cursor.", {"coordinate": POINT}, ["coordinate"]),
    "left_mouse_down": ("Press and hold the left mouse button.", {}, []),
    "left_mouse_up": ("Release the left mouse button.", {}, []),
    "cursor_position": ("Report where the mouse cursor is.", {}, []),
    "scroll": (
        "Scroll with the mouse wheel.",
        {
            "scroll_direction": {"type": "string", "enum": ["up", "down", "left", "right"]},
            "scroll_amount": {"type": "integer", "description": "Number of wheel clicks."},
            "coordinate": POINT,
            "text": MODIFIERS,
        },
        ["scroll_direction", "scroll_amount"],
    ),
    "type": ("Type text at the keyboard focus.", {"text": {"type": "string"}}, ["text"]),
    "key": (
        "Press a key or combo.",
        {
            "text": {"type": "string", "description": 'A key or +-joined combo, like "Return", "cmd+s" or "alt+Tab".'},
            "repeat": {"type": "integer", "description": "How many times to press it, 1 to 100. Default 1."},
        },
        ["text"],
    ),
    "hold_key": (
        "Hold a key or combo down for a while.",
        {"text": {"type": "string"}, "duration": {"type": "number", "description": "Seconds, up to 300."}},
        ["text", "duration"],
    ),
    "wait": ("Wait before doing anything else.", {"duration": {"type": "number", "description": "Seconds, up to 300."}}, ["duration"]),
}
TOOLS = [
    {
        "type": "function",
        "name": name,
        "description": description,
        "parameters": {"type": "object", "properties": properties, "required": required},
    }
    for name, (description, properties, required) in FUNCTIONS.items()
]

speaker_on_open_line = None  # whose transcript words the current console line is collecting
frame_size_and_screen_size = None  # set by each capture; coordinates from the model are in frame pixels
confirmation_lock = asyncio.Lock()  # one terminal prompt at a time when calls arrive together


def log(text):
    # Starts a new line and leaves it open, so streamed transcript words can follow on the same line.
    global speaker_on_open_line
    speaker_on_open_line = None
    print(f"\n[{datetime.now().strftime('%H:%M:%S.%f')[:-3]}] {text}", end="", flush=True)


def frame_pixels_to_screen_points(values, frame_size, screen_size):
    """Scales a flat [x, y, x, y, ...] list from frame pixels to screen points."""
    scales = (screen_size[0] / frame_size[0], screen_size[1] / frame_size[1])
    return [round(value * scales[index % 2]) for index, value in enumerate(values)]


assert frame_pixels_to_screen_points([640, 415.5], (1280, 831), (1512, 982)) == [756, 491]
assert frame_pixels_to_screen_points([0, 0, 1280, 831], (1280, 831), (1512, 982)) == [0, 0, 1512, 982]


class Overlay:
    """The floating dot app, driven one command per line over its stdin."""

    def __init__(self, process):
        self.process = process
        self.reply_lock = asyncio.Lock()  # replies are matched to requests by order, so one at a time
        self.late_replies_owed = 0  # replies to timed-out requests that will still arrive, ahead of the next one

    @classmethod
    async def start(cls):
        process = await asyncio.create_subprocess_exec(
            str(OVERLAY_BINARY), stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE
        )
        return cls(process)

    async def send(self, command):
        self.process.stdin.write((command.replace("\n", " ") + "\n").encode())
        await self.process.stdin.drain()

    async def request(self, command, timeout_seconds):
        async with self.reply_lock:
            await self.send(command)
            try:
                while self.late_replies_owed:
                    await asyncio.wait_for(self.process.stdout.readline(), timeout_seconds)
                    self.late_replies_owed -= 1
                reply = await asyncio.wait_for(self.process.stdout.readline(), timeout_seconds)
            except asyncio.TimeoutError:
                self.late_replies_owed += 1
                return "error overlay did not reply"
            return reply.decode().strip() or "error overlay closed"

    async def close(self):
        self.process.stdin.close()  # the overlay quits when its stdin closes
        try:
            await asyncio.wait_for(self.process.wait(), 2)
        except asyncio.TimeoutError:
            self.process.kill()


def overlay_command_for(name, arguments):
    if name == "point_at":
        return f"point_at {arguments.get('label', '')}"
    arguments = dict(arguments)
    for field in COORDINATE_FIELDS:
        if field in arguments:
            arguments[field] = frame_pixels_to_screen_points(arguments[field], *frame_size_and_screen_size)
    return f"{name} {json.dumps(arguments)}" if arguments else name


async def answer_function_call(session, overlay, call):
    arguments = call.arguments or {}
    if call.name not in FUNCTIONS:
        result = f"error unknown function {call.name}"
    else:
        command = overlay_command_for(call.name, arguments)
        log(f"call: {command}")
        approved = True
        if CONFIRM_ACTIONS and call.name not in ACTIONS_THAT_ONLY_LOOK:
            async with confirmation_lock:
                answer = await asyncio.to_thread(input, f"\nRun {command}? [y/N] ")
            approved = answer.strip().lower() == "y"
        if approved:
            # hold_key and wait legitimately take as long as their duration.
            timeout_seconds = OVERLAY_REPLY_TIMEOUT_SECONDS + float(arguments.get("duration", 0))
            result = await overlay.request(command, timeout_seconds)
        else:
            result = "error the user declined this action"
    log(f"result: {result}")
    await session.send(
        {
            "event_type": "function_result",
            "call_id": call.call_id,
            "name": call.name,
            "is_error": result.startswith("error"),
            "result": result,
        }
    )


def capture_screen_as_jpeg():
    import mss
    from PIL import Image

    global frame_size_and_screen_size
    # shortcut: captures the overlay window too, move capture to ScreenCaptureKit with excluded windows once the overlay draws bubbles
    with mss.MSS() as screen:
        monitor = screen.monitors[1]  # mss reports the primary screen's size in points, not Retina pixels
        shot = screen.grab(monitor)
    image = Image.frombytes("RGB", shot.size, shot.bgra, "raw", "BGRX")
    image.thumbnail((LONGEST_SCREEN_EDGE, LONGEST_SCREEN_EDGE))
    frame_size_and_screen_size = (image.size, (monitor["width"], monitor["height"]))
    buffer = io.BytesIO()
    image.save(buffer, format="JPEG", quality=JPEG_QUALITY)
    return buffer.getvalue()


def open_microphone(loop, chunks):
    import sounddevice

    def on_audio(input_bytes, frame_count, time_info, status):
        loop.call_soon_threadsafe(chunks.put_nowait, bytes(input_bytes))

    return sounddevice.RawInputStream(
        samplerate=MICROPHONE_RATE,
        channels=1,
        dtype="int16",
        blocksize=int(MICROPHONE_RATE * MICROPHONE_CHUNK_SECONDS),
        callback=on_audio,
    )


async def stream_microphone(session, chunks):
    # Never send input.audio.stop: on WebSocket, continuous audio is what keeps the session alive.
    while True:
        chunk = await chunks.get()
        await session.send(
            {"event_type": "input.audio.append", "data": base64.b64encode(chunk).decode("ascii")}
        )


async def stream_screen(session):
    while True:
        started = time.monotonic()
        jpeg = await asyncio.to_thread(capture_screen_as_jpeg)
        await session.send(
            {
                "event_type": "input.video.append",
                "mime_type": "image/jpeg",
                "data": base64.b64encode(jpeg).decode("ascii"),
            }
        )
        await asyncio.sleep(max(0.0, SECONDS_BETWEEN_FRAMES - (time.monotonic() - started)))


async def receive_replies(session, overlay):
    """Returns True if the server asked us to reconnect, False when the interaction is over."""
    global speaker_on_open_line
    speaker_by_transcript = {}
    model_turn_text = ""
    running_calls = set()  # keeps call tasks referenced so they are not garbage collected mid-flight
    async for event in session.receive():
        kind = event.event_type
        # The model always speaks; we ignore its audio and use the text transcript, which also means no echo.
        if kind == "output.transcript.start":
            speaker_by_transcript[event.transcript_id] = event.source or "model"
            if event.source != "user":
                model_turn_text = ""
        elif kind == "output.transcript.delta" and event.transcription_type != "interim" and event.text:
            current_speaker = speaker_by_transcript.get(event.transcript_id, "?")
            if current_speaker != speaker_on_open_line:
                log(f"{current_speaker}:")
                speaker_on_open_line = current_speaker
            print(event.text, end="", flush=True)
            if current_speaker == "model":
                model_turn_text += event.text
                await overlay.send(f"say {model_turn_text}")
        elif kind == "function_call":
            # Run the call on the side so transcripts keep streaming while the overlay works.
            task = asyncio.create_task(answer_function_call(session, overlay, event))
            running_calls.add(task)
            task.add_done_callback(running_calls.discard)
        elif kind == "interaction.requires_reconnection":
            log("server asked us to reconnect")
            return True
        elif kind == "interaction.completed":
            log("interaction completed")
            return False
        elif kind == "error":
            log(f"server error: {event}")
            return False
    return False


async def run(api_key):
    from google import genai

    client = genai.Client(api_key=api_key, http_options={"api_version": "v1beta"})
    interaction = await client.aio.interactions.create(
        model=MODEL,
        store=False,
        system_instruction=SYSTEM_INSTRUCTION,
        tools=TOOLS,
        generation_config={"audio_config": {"input_stream": f"audio/pcm;rate={MICROPHONE_RATE}"}},
        api_version="v1beta",
    )
    log(f"interaction created: {interaction.id}")

    loop = asyncio.get_running_loop()
    microphone_chunks = asyncio.Queue()
    overlay = await Overlay.start()
    try:
        with open_microphone(loop, microphone_chunks):
            while not await converse_once(client, interaction.id, overlay, microphone_chunks):
                pass
    finally:
        await overlay.close()


async def converse_once(client, interaction_id, overlay, microphone_chunks):
    """One connection to the interaction. Returns True when the conversation is over."""
    should_reconnect = False
    async with client.aio.interactions.connect(interaction_id, api_version="v1beta") as session:
        log("connected, start talking (Ctrl+C to hang up)")
        senders = [
            asyncio.create_task(stream_microphone(session, microphone_chunks)),
            asyncio.create_task(stream_screen(session)),
        ]
        try:
            should_reconnect = await receive_replies(session, overlay)
        finally:
            for task in senders:
                task.cancel()
            if not should_reconnect:
                # Duplex is billed per minute, so hang up explicitly instead of waiting for the idle timeout.
                with contextlib.suppress(Exception):
                    await session.complete()
    return not should_reconnect


def check_devices():
    import sounddevice

    jpeg = capture_screen_as_jpeg()
    log(f"screen frame: {len(jpeg)} bytes of JPEG")
    recording = sounddevice.rec(MICROPHONE_RATE, samplerate=MICROPHONE_RATE, channels=1, dtype="int16")
    sounddevice.wait()
    log(f"microphone: {recording.nbytes} bytes for one second, peak level {abs(recording).max()}")


def main():
    if "--check-devices" in sys.argv:
        check_devices()
        print()
        return
    from dotenv import load_dotenv

    if not OVERLAY_BINARY.exists():
        sys.exit("Overlay app not found. Build it with: swift build --package-path overlay")
    load_dotenv()  # finds the .env at the repo root by searching up from this script
    api_key = os.environ.get("GEMINI_API_KEY")
    if not api_key:
        sys.exit("GEMINI_API_KEY is not set. Add GEMINI_API_KEY=your-key to .env at the repo root.")
    try:
        asyncio.run(run(api_key))
    except KeyboardInterrupt:
        log("hung up")
    print()


if __name__ == "__main__":
    main()
