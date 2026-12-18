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
import os
import sys
import time
from datetime import datetime

MODEL = "gemini-live-duplex-1"
MICROPHONE_RATE = 16_000
MICROPHONE_CHUNK_SECONDS = 0.1  # the docs pace audio in 100 ms chunks
LONGEST_SCREEN_EDGE = 1280
JPEG_QUALITY = 80
SECONDS_BETWEEN_FRAMES = 1.0  # the server silently drops frames sent faster than 1 per second
SYSTEM_INSTRUCTION = (
    "You can hear the user and see their Mac screen once per second. "
    "Talk with them about what is on the screen. Keep replies short."
)


def log(text):
    # Starts a new line and leaves it open, so streamed transcript words can follow on the same line.
    print(f"\n[{datetime.now().strftime('%H:%M:%S.%f')[:-3]}] {text}", end="", flush=True)


def capture_screen_as_jpeg():
    import mss
    from PIL import Image

    # shortcut: captures the overlay window too, move capture to ScreenCaptureKit with excluded windows once the overlay draws bubbles
    with mss.MSS() as screen:
        shot = screen.grab(screen.monitors[1])
    image = Image.frombytes("RGB", shot.size, shot.bgra, "raw", "BGRX")
    image.thumbnail((LONGEST_SCREEN_EDGE, LONGEST_SCREEN_EDGE))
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


async def receive_replies(session):
    """Returns True if the server asked us to reconnect, False when the interaction is over."""
    speaker_by_transcript = {}
    last_speaker = None
    async for event in session.receive():
        kind = event.event_type
        # The model always speaks; we ignore its audio and use the text transcript, which also means no echo.
        if kind == "output.transcript.start":
            speaker_by_transcript[event.transcript_id] = event.source or "model"
        elif kind == "output.transcript.delta" and event.transcription_type != "interim" and event.text:
            current_speaker = speaker_by_transcript.get(event.transcript_id, "?")
            if current_speaker != last_speaker:
                log(f"{current_speaker}:")
                last_speaker = current_speaker
            print(event.text, end="", flush=True)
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
        generation_config={"audio_config": {"input_stream": f"audio/pcm;rate={MICROPHONE_RATE}"}},
        api_version="v1beta",
    )
    log(f"interaction created: {interaction.id}")

    loop = asyncio.get_running_loop()
    microphone_chunks = asyncio.Queue()
    with open_microphone(loop, microphone_chunks):
        while True:
            should_reconnect = False
            async with client.aio.interactions.connect(interaction.id, api_version="v1beta") as session:
                log("connected, start talking (Ctrl+C to hang up)")
                senders = [
                    asyncio.create_task(stream_microphone(session, microphone_chunks)),
                    asyncio.create_task(stream_screen(session)),
                ]
                try:
                    should_reconnect = await receive_replies(session)
                finally:
                    for task in senders:
                        task.cancel()
                    if not should_reconnect:
                        # Duplex is billed per minute, so hang up explicitly instead of waiting for the idle timeout.
                        with contextlib.suppress(Exception):
                            await session.complete()
            if not should_reconnect:
                return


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
