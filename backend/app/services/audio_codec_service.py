import subprocess
import time
from typing import Any

import imageio_ffmpeg

from app.services import video_turns


class AudioCodecService:
    """Convert audio formats used by Gemini and WhatsApp."""

    @staticmethod
    def _ffmpeg_exe() -> str:
        return imageio_ffmpeg.get_ffmpeg_exe()

    def audio_to_wav(self, audio_bytes: bytes) -> dict[str, Any]:
        """Normalize recorded audio to mono 16 kHz WAV using seekable input."""
        if not audio_bytes:
            return {"success": False, "status": "EMPTY_AUDIO"}
        import os
        import tempfile
        import wave
        input_path = output_path = ""
        try:
            with tempfile.NamedTemporaryFile(suffix=".audio", delete=False) as handle:
                handle.write(audio_bytes); input_path = handle.name
            with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as handle:
                output_path = handle.name
            process = video_turns.run(
                [self._ffmpeg_exe(), "-hide_banner", "-loglevel", "error", "-y",
                 "-i", input_path, "-ac", "1", "-ar", "16000", output_path],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False, timeout=20, quick=True,
            )
            if process.returncode != 0:
                return {"success": False, "status": "FFMPEG_NORMALIZE_ERROR",
                        "error": process.stderr.decode("utf-8", errors="replace")[-1000:]}
            with open(output_path, "rb") as handle:
                output = handle.read()
            if len(output) < 100:
                return {"success": False, "status": "EMPTY_WAV"}
            try:
                with wave.open(output_path, "rb") as wav:
                    frames, rate = wav.getnframes(), wav.getframerate()
                    duration = frames / rate if rate else 0.0
            except (wave.Error, OSError):
                return {"success": False, "status": "INVALID_WAV"}
            if frames <= 0 or duration < 0.05:
                return {"success": False, "status": "EMPTY_WAV"}
            return {"success": True, "status": "NORMALIZED", "content": output,
                    "mime_type": "audio/wav", "duration_seconds": duration}
        except subprocess.TimeoutExpired:
            return {"success": False, "status": "FFMPEG_NORMALIZE_TIMEOUT"}
        except Exception as error:
            return {"success": False, "status": "FFMPEG_NORMALIZE_START_ERROR", "error": str(error)}
        finally:
            for path in (input_path, output_path):
                if path:
                    try:
                        os.unlink(path)
                    except OSError:
                        pass

    def audio_to_pcm16(self, audio_bytes: bytes, sample_rate: int = 16000) -> dict[str, Any]:
        """Decode any recording (e.g. Android MediaRecorder AAC/M4A) to raw
        mono signed 16-bit little-endian PCM. Reads from a temp file so MP4
        containers with the index at the end decode reliably."""
        if not audio_bytes:
            return {"success": False, "status": "EMPTY_AUDIO"}
        import os
        import tempfile

        path = ""
        try:
            with tempfile.NamedTemporaryFile(suffix=".audio", delete=False) as handle:
                handle.write(audio_bytes)
                path = handle.name
            process = video_turns.run(
                [self._ffmpeg_exe(), "-hide_banner", "-loglevel", "error", "-i", path,
                 "-ac", "1", "-ar", str(sample_rate), "-f", "s16le", "pipe:1"],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                check=False,
                timeout=30,
                quick=True,
            )
        except subprocess.TimeoutExpired:
            return {"success": False, "status": "FFMPEG_PCM_TIMEOUT"}
        except Exception as error:
            return {"success": False, "status": "FFMPEG_PCM_START_ERROR", "error": str(error)[:300]}
        finally:
            if path:
                try:
                    os.unlink(path)
                except OSError:
                    pass
        if process.returncode != 0 or not process.stdout:
            return {"success": False, "status": "FFMPEG_PCM_ERROR",
                    "error": process.stderr.decode("utf-8", errors="replace")[-300:]}
        return {"success": True, "status": "DECODED", "pcm": bytes(process.stdout), "sample_rate": sample_rate}

    def pcm_to_ogg_opus(
        self,
        pcm_bytes: bytes,
        sample_rate: int = 24000,
        channels: int = 1,
    ) -> dict[str, Any]:
        if not pcm_bytes:
            return {"success": False, "status": "EMPTY_PCM"}

        if pcm_bytes.startswith(b"OggS"):
            return {
                "success": True,
                "status": "ALREADY_OGG_OPUS",
                "content": pcm_bytes,
                "mime_type": "audio/ogg",
                "file_name": "podx-reply.ogg",
                "conversion_ms": 0,
                "conversion_bypass": True,
            }

        started = time.perf_counter()
        try:
            command = [
                self._ffmpeg_exe(),
                "-hide_banner",
                "-loglevel",
                "error",
                "-f",
                "s16le",
                "-ar",
                str(int(sample_rate)),
                "-ac",
                str(int(channels)),
                "-i",
                "pipe:0",
                "-c:a",
                "libopus",
                "-b:a",
                "32k",
                "-vbr",
                "on",
                "-application",
                "voip",
                "-f",
                "ogg",
                "pipe:1",
            ]
            process = video_turns.run(
                command,
                input=pcm_bytes,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                check=False,
                timeout=30,
                quick=True,
            )
        except subprocess.TimeoutExpired:
            return {
                "success": False,
                "status": "FFMPEG_TIMEOUT",
                "conversion_ms": round((time.perf_counter() - started) * 1000),
            }
        except Exception as error:
            return {
                "success": False,
                "status": "FFMPEG_START_ERROR",
                "error": str(error),
                "conversion_ms": round((time.perf_counter() - started) * 1000),
            }

        conversion_ms = round((time.perf_counter() - started) * 1000)
        if process.returncode != 0:
            return {
                "success": False,
                "status": "FFMPEG_CONVERSION_ERROR",
                "return_code": process.returncode,
                "error": process.stderr.decode("utf-8", errors="replace")[-1000:],
                "conversion_ms": conversion_ms,
            }

        output = bytes(process.stdout)
        if not output:
            return {"success": False, "status": "EMPTY_OGG", "conversion_ms": conversion_ms}

        return {
            "success": True,
            "status": "CONVERTED",
            "content": output,
            "mime_type": "audio/ogg",
            "file_name": "podx-reply.ogg",
            "conversion_ms": conversion_ms,
            "conversion_bypass": False,
        }
