"""Minimal RFC 9639 16-bit PCM VERBATIM FLAC writer using only the Python stdlib."""

import hashlib
from pathlib import Path
import struct

_MAX_BLOCK = 4096


def _crc8(data: bytes) -> int:
    crc = 0
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = ((crc << 1) ^ 0x07) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
    return crc


def _crc16(data: bytes) -> int:
    crc = 0
    for byte in data:
        crc ^= byte << 8
        for _ in range(8):
            crc = (
                ((crc << 1) ^ 0x8005) & 0xFFFF
                if crc & 0x8000
                else (crc << 1) & 0xFFFF
            )
    return crc


def _encode_utf8_uint(n: int) -> bytes:
    if n < 0x80:
        return bytes([n])
    if n < 0x800:
        return bytes([0xC0 | (n >> 6), 0x80 | (n & 0x3F)])
    if n < 0x10000:
        return bytes([0xE0 | (n >> 12), 0x80 | ((n >> 6) & 0x3F), 0x80 | (n & 0x3F)])
    return bytes([
        0xF0 | (n >> 18),
        0x80 | ((n >> 12) & 0x3F),
        0x80 | ((n >> 6) & 0x3F),
        0x80 | (n & 0x3F),
    ])


def write_flac_s16(path: Path, sample_rate: int, channels: list[list[int]]) -> None:
    """Write 16-bit signed integer channel arrays to a valid VERBATIM FLAC file."""
    num_channels = len(channels)
    if num_channels < 1 or num_channels > 8:
        raise ValueError(f"unsupported channel count: {num_channels}")
    total_frames = len(channels[0])
    if any(len(ch) != total_frames for ch in channels):
        raise ValueError("all channels must have the same frame count")
    if total_frames == 0:
        raise ValueError("FLAC stream must contain at least one frame")

    block_size = min(_MAX_BLOCK, total_frames)
    md5 = hashlib.md5()
    if num_channels == 1:
        md5.update(struct.pack(f"<{total_frames}h", *channels[0]))
    else:
        interleaved = [
            sample for frame in zip(*channels) for sample in frame
        ]
        md5.update(struct.pack(f"<{total_frames * num_channels}h", *interleaved))

    streaminfo_tail = (
        (sample_rate << 44)
        | ((num_channels - 1) << 41)
        | ((16 - 1) << 36)
        | total_frames
    )
    streaminfo = (
        struct.pack(">HH", block_size, block_size)
        + b"\x00\x00\x00\x00\x00\x00"
        + struct.pack(">Q", streaminfo_tail)
        + md5.digest()
    )

    out = bytearray(b"fLaC")
    out.extend(struct.pack(">I", (0x80 << 24) | len(streaminfo)))
    out.extend(streaminfo)

    sr_code = {44100: 0x09, 48000: 0x0A}.get(sample_rate, 0x00)
    ch_bps_byte = ((num_channels - 1) << 4) | (0x04 << 1)

    for frame_index, offset in enumerate(range(0, total_frames, block_size)):
        n = min(block_size, total_frames - offset)
        bs_code = 0x0C if n == 4096 else 0x07
        header = bytearray([0xFF, 0xF8, (bs_code << 4) | sr_code, ch_bps_byte])
        header.extend(_encode_utf8_uint(frame_index))
        if bs_code == 0x07:
            header.extend(struct.pack(">H", n - 1))
        header.append(_crc8(bytes(header)))

        frame = bytearray(header)
        for ch in channels:
            frame.append(0x02)  # VERBATIM subframe, no wasted bits
            frame.extend(struct.pack(f">{n}h", *ch[offset : offset + n]))
        frame.extend(struct.pack(">H", _crc16(bytes(frame))))
        out.extend(frame)

    Path(path).write_bytes(bytes(out))
