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
import threading
import time
from datetime import datetime

MODEL = "gemini-live-duplex-1"
MICROPHONE_RATE = 16_000
SPEAKER_RATE = 24_000
PLAYBACK_HEAD_START_SECONDS = 0.15  # buffer this much before speaking, so late network packets don't leave gaps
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


class Speaker:
    """Plays model audio as it arrives, from a buffer the sound card pulls from."""

    def __init__(self):
        import sounddevice

        self.pending_audio = bytearray()
        self.lock = threading.Lock()
        self.is_waiting_for_head_start = True
        self.stream = sounddevice.RawOutputStream(
            samplerate=SPEAKER_RATE,
            channels=1,
            dtype="int16",
            latency="high",  # a bigger sound card buffer survives Python pausing to compress screenshots
            callback=self._fill,
        )

    def _fill(self, output, frame_count, time_info, status):
        head_start_bytes = int(SPEAKER_RATE * PLAYBACK_HEAD_START_SECONDS) * 2  # 2 bytes per 16-bit sample
        with self.lock:
            if self.is_waiting_for_head_start and len(self.pending_audio) >= head_start_bytes:
                self.is_waiting_for_head_start = False
            size = 0 if self.is_waiting_for_head_start else min(len(output), len(self.pending_audio))
            if size < len(output):
                self.is_waiting_for_head_start = True  # ran out: rebuild a head start instead of stuttering
            output[:size] = self.pending_audio[:size]
            del self.pending_audio[:size]
        output[size:] = b"\x00" * (len(output) - size)

    def play(self, pcm_bytes):
        with self.lock:
            self.pending_audio.extend(pcm_bytes)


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


async def receive_replies(session, speaker):
    """Returns True if the server asked us to reconnect, False when the interaction is over."""
    speaker_by_transcript = {}
    last_speaker = None
    async for event in session.receive():
        kind = event.event_type
        if kind == "output.audio.append" and event.data:
            speaker.play(base64.b64decode(event.data))
        elif kind == "output.audio.start" and event.mime_type and f"rate={SPEAKER_RATE}" not in event.mime_type:
            log(f"warning: model audio is {event.mime_type} but the speaker plays {SPEAKER_RATE} Hz")
        elif kind == "output.transcript.start":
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
    speaker = Speaker()
    with open_microphone(loop, microphone_chunks), speaker.stream:
        while True:
            should_reconnect = False
            async with client.aio.interactions.connect(interaction.id, api_version="v1beta") as session:
                log("connected, start talking (Ctrl+C to hang up)")
                senders = [
                    asyncio.create_task(stream_microphone(session, microphone_chunks)),
                    asyncio.create_task(stream_screen(session)),
                ]
                try:
                    should_reconnect = await receive_replies(session, speaker)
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
