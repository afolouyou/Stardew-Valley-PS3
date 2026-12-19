#!/usr/bin/env python3
"""Extract a small, curated set of Stardew Valley sound effects.

This tool reads the user's own XACT bank from a Stardew Valley installation and
writes short PCM WAV effects plus streamed MP3 music for the PS3 port.  The
generated files are derived from the game's copyrighted audio and must stay
local; they are deliberately written under build/ (ignored by git) by default.

It needs ffmpeg on PATH to decode XACT's MS ADPCM wave data and encode the
music.  The XACT sound bank layout follows the structures parsed by MonoGame's
Xact readers; no game code is used at runtime.

Usage:
    tools/extract_audio.py --game-dir "/path/to/Stardew Valley" --out build/audio
    tools/extract_audio.py                 # uses STARDEW_GAME_DIR if set
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

# Cue names are the XACT cue names used by Stardew Valley.  The C bridge loads
# these exact file stems.  A cue with several XACT variations gets _0, _1, ...
# suffixes; the bridge rotates through them when the cue is played.
CUES = [
    "hoeHit",
    "wateringCan",
    "seeds",
    "harvest",
    "pickUpItem",
    "coin",
    "doorOpen",
    "doorClose",
    "toolSwap",
    "smallSelect",
    "Ship",
    "busDoorOpen",
    "cancel",
    "grassyStep",
    "woodyStep",
    "stoneStep",
    "sandyStep",
    "thudStep",
    # Title-screen UI (Catadora A, XACT bank 0): button pop, button hover,
    # Exit/back and the logo clicks during the splash.
    "Cowboy_gunshot",
    "Cowboy_Footstep",
    "bigDeSelect",
    "mouseClick",
    # Splash easter egg (TitleMenu poke): duck, fish slap, special moss cut.
    "Duck",
    "fishSlap",
    "moss_cut",
    "drumkit6",
    # Random outdoor ambience (GameLocation.cs:4230-4242). They are short
    # one-shots played through the voice pool, not music streams.
    "SpringBirds",
    "crickets",
    "rainsound",
]

# Music is streamed as MP3 so a full seasonal soundtrack does not have to fit
# in the PS3's 128 MiB heap.  The four ambience cues are the vanilla outdoor
# day loops; the town theme is the non-winter Town default.
MUSIC_CUES = [
    "spring1",
    "spring2",
    "spring3",
    "summer1",
    "summer2",
    "summer3",
    "fall1",
    "fall2",
    "fall3",
    "winter1",
    "winter2",
    "winter3",
    "springtown",
    "spring_day_ambient",
    "summer_day_ambient",
    "fall_day_ambient",
    "winter_day_ambient",
    # Rain and night ambience (GameLocation.cs:3363-3399; EXPANSION_AUDIO
    # task #2). Summer/fall night ambience reuses the spring asset in
    # vanilla, and winter is "none", but all four cues are requested so a
    # missing cue is reported instead of silently substituted.
    "rain",
    "spring_night_ambient",
    "summer_night_ambient",
    "fall_night_ambient",
    "winter_night_ambient",
    # Title screen loop (XACT track 335). The host plays it over the painted
    # title and returns to the seasonal track when Load resumes the world.
    "MainTheme",
]

# Extra cues requested by the wave-8 AUDIO2 audit.  They are kept out of the
# default set so an existing build/audio stays reproducible; extract them with
# --set wave8 (or --set all).  Grouping by feature also feeds the "category"
# field of manifest.json.  Cue names are the XACT names from Sound Bank.xsb.
EXTRA_SFX_CUES = {
    # Winter footsteps (FarmerSprite.cs:916, GameLocation.cs:7592).
    "footstep": ["snowyStep"],
    # Tool feedback: axe (Object.cs:1185, Fence.cs:445), hammer
    # (Object.cs:1104, NPC.cs:7136), watering-can splash
    # (GameLocation.cs:7600, Event.cs:7620).
    "tool": ["axchop", "hammer", "waterSlosh"],
    # Combat: weapon swings plus the monster hit/death variants used by the
    # mine and farm monsters (Farmer.cs:1048, NPC.cs:5286).
    "combat": [
        "swordswipe",
        "daggerswipe",
        "clubswipe",
        "hitEnemy",
        "monsterdead",
        "slimeHit",
        "slimedead",
        "shadowHit",
        "shadowDie",
        "skeletonHit",
        "skeletonDie",
        "serpentHit",
        "serpentDie",
        "magma_sprite_hit",
        "magma_sprite_die",
        "rockGolemHit",
        "rockGolemDie",
        "clubhit",
        "dirtyHit",
        "cowboy_monsterhit",
        "Cowboy_monsterDie",
    ],
    # Thunder during storms (Farm.cs:1613-1619, Game1.cs:8698).
    "weather": ["thunder", "thunder_small"],
}

EXTRA_MUSIC_CUES = {
    # Festival themes (DelayedAction.cs:273, Event.cs:8587).
    "festival": [
        "fallFest",
        "christmasTheme",
        "FlowerDance",
        "moonlightJellies",
        "spirits_eve",
        "wedding",
    ],
    # Mine playlists. Utility.farmerHeardSong (Utility.cs:2975-2995) confirms
    # these are real music tracks grouped by mine type.
    "mine": [
        "Cavern",
        "EarthMine",
        "FrostMine",
        "LavaMine",
        "VolcanoMines",
        "VolcanoMines1",
        "VolcanoMines2",
        "Icicles",
        "XOR",
        "Near The Planet Core",
        "Of Dwarves",
        "Crystal Bells",
    ],
    # Location ambience loops (GameLocation.cs:3336-3400 uses the
    # LocationContexts day/night fields, or these seasonal defaults).
    "ambience": [
        "ocean",
        "woodsTheme",
        "Hospital_Ambient",
        "pool_ambient",
        "Upper_Ambient",
        "Frost_Ambient",
        "Lava_Ambient",
        "jungle_ambience",
        "tropical_island_day_ambient",
        "Volcano_Ambient",
        "darkCaveLoop",
        "bugLevelLoop",
        "cracklingFire",
        "babblingBrook",
        "Stadium_ambient",
    ],
}


def flatten_groups(groups: dict[str, list[str]]) -> list[str]:
    """Flatten a category -> cues mapping, preserving order."""
    return [cue for cues in groups.values() for cue in cues]


def cue_category(groups: dict[str, list[str]], cue: str) -> str | None:
    for category, cues in groups.items():
        if cue in cues:
            return category
    return None


def safe_stem(name: str) -> str:
    """Turn a XACT cue name into a portable file stem.

    A few cues contain spaces ("Near The Planet Core"); keep the original name
    in the manifest's "cue" field but use a filesystem-friendly stem.
    """
    return "".join(c if (c.isalnum() or c in "_-") else "_" for c in name)

# Standard Microsoft ADPCM coefficient table used by XACT.
ADPCM_COEFFICIENTS = [
    (256, 0),
    (512, -256),
    (0, 0),
    (192, 64),
    (240, 0),
    (460, -208),
    (392, -232),
]


class XactError(RuntimeError):
    pass


class SoundBank:
    """Minimal XSB parser: cue name -> list of (waveBank, track) references."""

    def __init__(self, path: Path) -> None:
        self.data = path.read_bytes()
        b = self.data
        if b[:4] != b"SDBK":
            raise XactError(f"{path}: not an XSB sound bank")

        o = 4
        self.tool_version, self.format_version, self.crc = struct.unpack_from(
            "<HHH", b, o
        )
        o += 6
        self.last_modified = struct.unpack_from("<II", b, o)
        o += 8
        self.platform = b[o]
        o += 1
        (
            self.num_simple,
            self.num_complex,
            self.unknown1,
            self.num_total,
        ) = struct.unpack_from("<HHHH", b, o)
        o += 8
        self.num_wave_banks = b[o]
        o += 1
        self.num_sounds, self.cue_name_len, self.unknown2 = struct.unpack_from(
            "<HHH", b, o
        )
        o += 6
        (
            self.simple_offset,
            self.complex_offset,
            self.cue_names_offset,
            self.unknown4,
            self.variation_offset,
            self.unknown6,
            self.wave_bank_names_offset,
            self.cue_hash_offset,
            self.cue_hash_values_offset,
            self.sounds_offset,
        ) = struct.unpack_from("<10I", b, o)
        o += 40

        names = b[
            self.cue_names_offset : self.cue_names_offset + self.cue_name_len
        ].split(b"\0")
        self.cues = [n.decode("utf-8", "replace") for n in names if n]

        self.wave_banks: list[str] = []
        p = self.wave_bank_names_offset
        for _ in range(self.num_wave_banks):
            self.wave_banks.append(
                b[p : p + 64].split(b"\0")[0].decode("utf-8", "replace")
            )
            p += 64

        self.simple: list[tuple[int, dict]] = []
        for i in range(self.num_simple):
            p = self.simple_offset + i * 5
            flags = b[p]
            sound_offset = struct.unpack_from("<I", b, p + 1)[0]
            self.simple.append((flags, self._parse_sound(sound_offset)))

        self.complex: list[tuple[int, list[dict]]] = []
        for i in range(self.num_complex):
            p = self.complex_offset + i * 15
            flags = b[p]
            if (flags >> 2) & 1:
                sound_offset = struct.unpack_from("<I", b, p + 1)[0]
                sounds = [self._parse_sound(sound_offset)]
            else:
                variation_offset = struct.unpack_from("<I", b, p + 1)[0]
                sounds = self._parse_variation(variation_offset)
            self.complex.append((flags, sounds))

    def _parse_sound(self, offset: int) -> dict:
        b = self.data
        flags = b[offset]
        o = offset + 1
        category = struct.unpack_from("<H", b, o)[0]
        o += 2
        volume = b[o]
        o += 1
        pitch = struct.unpack_from("<h", b, o)[0]
        o += 2
        priority = b[o]
        o += 1
        filter_flags = struct.unpack_from("<H", b, o)[0]
        o += 2

        num_clips = 0
        track = None
        wave_bank = None
        if flags & 1:
            num_clips = b[o]
            o += 1
        else:
            track, wave_bank = struct.unpack_from("<HB", b, o)
            o += 3

        if flags & 0x0E:
            rpc_start = o
            data_len = struct.unpack_from("<H", b, o)[0]
            o += 2
            num_presets = b[o]
            o += 1
            o += 4 * num_presets
            o = rpc_start + data_len

        if flags & 0x10:
            o += 7

        clips = None
        if num_clips:
            clips = []
            for _ in range(num_clips):
                clips.append(self._parse_clip(o))
                o += 9

        return {
            "flags": flags,
            "category": category,
            "volume": volume,
            "pitch": pitch,
            "priority": priority,
            "filter_flags": filter_flags,
            "track": track,
            "wave_bank": wave_bank,
            "clips": clips,
        }

    def _parse_clip(self, offset: int) -> dict:
        b = self.data
        volume = b[offset]
        clip_offset = struct.unpack_from("<I", b, offset + 1)[0]
        o = clip_offset
        num_events = b[o]
        o += 1
        events = []
        for _ in range(num_events):
            event_info = struct.unpack_from("<I", b, o)[0]
            o += 4
            o += 2  # random offset
            event_id = event_info & 0x1F

            if event_id in (1, 4):
                o += 1  # unknown
                o += 1  # event flags
                track, wave_bank = struct.unpack_from("<HB", b, o)
                o += 3
                loop_count = b[o]
                o += 1
                o += 4  # pan angle + arc
                if event_id == 4:
                    o += 4  # min/max pitch
                    o += 2  # min/max volume
                    o += 16  # four floats
                    o += 2  # unknown + variation flags
                events.append(
                    {
                        "event": event_id,
                        "track": track,
                        "wave_bank": wave_bank,
                        "loop": loop_count,
                    }
                )
            elif event_id in (3, 6):
                o += 1
                o += 1
                loop_count = b[o]
                o += 1
                o += 4
                if event_id == 6:
                    o += 4 + 2 + 16 + 2
                num_tracks = struct.unpack_from("<H", b, o)[0]
                o += 2
                o += 1 + 5
                for _ in range(num_tracks):
                    track, wave_bank = struct.unpack_from("<HB", b, o)
                    o += 3
                    o += 2
                    events.append(
                        {
                            "event": event_id,
                            "track": track,
                            "wave_bank": wave_bank,
                            "loop": loop_count,
                        }
                    )
            elif event_id == 8:
                o += 2 + 1 + 4 + 9
            else:
                raise XactError(f"unknown XACT clip event {event_id}")
        return {"volume": volume, "events": events}

    def _parse_variation(self, offset: int) -> list[dict]:
        b = self.data
        num_entries, flags = struct.unpack_from("<HH", b, offset)
        o = offset + 4
        o += 1 + 2 + 1
        table_type = (flags >> 3) & 7
        result = []
        for _ in range(num_entries):
            if table_type == 0:
                track, wave_bank = struct.unpack_from("<HB", b, o)
                o += 3 + 2
                result.append(
                    {
                        "track": track,
                        "wave_bank": wave_bank,
                        "clips": None,
                    }
                )
            elif table_type == 4:
                track, wave_bank = struct.unpack_from("<HB", b, o)
                o += 3
                result.append(
                    {
                        "track": track,
                        "wave_bank": wave_bank,
                        "clips": None,
                    }
                )
            elif table_type == 1:
                sound_offset = struct.unpack_from("<I", b, o)[0]
                o += 4 + 2
                result.append(self._parse_sound(sound_offset))
            elif table_type == 3:
                sound_offset = struct.unpack_from("<I", b, o)[0]
                o += 4 + 8 + 4
                result.append(self._parse_sound(sound_offset))
            else:
                raise XactError(f"unknown XACT variation table type {table_type}")
        return result

    def wave_refs(self, sound: dict) -> list[tuple[int, int]]:
        refs = []
        if sound.get("track") is not None:
            refs.append((sound["wave_bank"], sound["track"]))
        for clip in sound.get("clips") or []:
            for event in clip["events"]:
                refs.append((event["wave_bank"], event["track"]))
        return refs

    def cue_mapping(self) -> dict[str, list[tuple[int, int]]]:
        result: dict[str, list[tuple[int, int]]] = {}
        for index, name in enumerate(self.cues):
            if index < self.num_simple:
                sounds = [self.simple[index][1]]
            else:
                sounds = self.complex[index - self.num_simple][1]
            refs: list[tuple[int, int]] = []
            for sound in sounds:
                refs.extend(self.wave_refs(sound))
            result[name] = refs
        return result


class WaveBank:
    """Minimal XWB parser for the 24-byte entry format used by Stardew."""

    def __init__(self, path: Path) -> None:
        self.data = path.read_bytes()
        b = self.data
        if b[:4] != b"WBND":
            raise XactError(f"{path}: not an XWB wave bank")
        self.version, self.header_version = struct.unpack_from("<II", b, 4)
        self.segments = [
            struct.unpack_from("<II", b, 12 + i * 8) for i in range(5)
        ]
        bank_data_offset, _ = self.segments[0]
        self.entry_offset, _ = self.segments[1]
        self.wave_data_offset, _ = self.segments[4]
        self.flags, self.entry_count = struct.unpack_from("<II", b, bank_data_offset)
        self.bank_name = (
            b[bank_data_offset + 8 : bank_data_offset + 72]
            .split(b"\0")[0]
            .decode("utf-8", "replace")
        )
        (
            self.entry_size,
            self.entry_name_size,
            self.alignment,
            self.compact_format,
            self.build_time,
        ) = struct.unpack_from("<IIIIQ", b, bank_data_offset + 72)
        if self.entry_size != 24:
            raise XactError(
                f"{path}: unexpected XWB entry size {self.entry_size} (need 24)"
            )

    def entry(self, index: int) -> dict:
        if index < 0 or index >= self.entry_count:
            raise XactError(f"wave track {index} is outside the bank")
        o = self.entry_offset + index * 24
        flags_duration, fmt, play_offset, play_length, loop_start, loop_length = (
            struct.unpack_from("<6I", self.data, o)
        )
        return {
            "flags": flags_duration & 0xF,
            "duration": flags_duration >> 4,
            "format": fmt,
            "format_tag": fmt & 3,
            "channels": (fmt >> 2) & 7,
            "sample_rate": (fmt >> 5) & 0x3FFFF,
            "block_align": (fmt >> 23) & 0xFF,
            "bits": (fmt >> 31) & 1,
            "play_offset": play_offset,
            "play_length": play_length,
            "loop_start": loop_start,
            "loop_length": loop_length,
        }


def make_adpcm_wav(wave_bank: WaveBank, info: dict) -> bytes:
    channels = info["channels"]
    sample_rate = info["sample_rate"]
    align = info["block_align"]
    block_align = (align + 22) * channels
    samples_per_block = ((block_align - 7 * channels) * 8) // (4 * channels) + 2
    data = wave_bank.data[
        wave_bank.wave_data_offset
        + info["play_offset"] : wave_bank.wave_data_offset
        + info["play_offset"]
        + info["play_length"]
    ]

    fmt = struct.pack(
        "<HHIIHHH",
        2,  # WAVE_FORMAT_ADPCM
        channels,
        sample_rate,
        sample_rate * block_align // samples_per_block,
        block_align,
        4,
        32,
    )
    fmt += struct.pack("<H", samples_per_block)
    fmt += struct.pack("<H", len(ADPCM_COEFFICIENTS))
    for coefficient1, coefficient2 in ADPCM_COEFFICIENTS:
        fmt += struct.pack("<hh", coefficient1, coefficient2)

    return (
        b"RIFF"
        + struct.pack("<I", 4 + 8 + len(fmt) + 8 + len(data))
        + b"WAVE"
        + b"fmt "
        + struct.pack("<I", len(fmt))
        + fmt
        + b"data"
        + struct.pack("<I", len(data))
        + data
    )


def make_pcm_wav(wave_bank: WaveBank, info: dict) -> bytes:
    channels = info["channels"]
    sample_rate = info["sample_rate"]
    # XACT stores 0 for 16-bit PCM in its one-bit width field.
    bits = 16
    block_align = channels * (bits // 8)
    data = wave_bank.data[
        wave_bank.wave_data_offset
        + info["play_offset"] : wave_bank.wave_data_offset
        + info["play_offset"]
        + info["play_length"]
    ]
    fmt = struct.pack(
        "<HHIIHH", 1, channels, sample_rate, sample_rate * block_align, block_align, bits
    )
    return (
        b"RIFF"
        + struct.pack("<I", 4 + 8 + len(fmt) + 8 + len(data))
        + b"WAVE"
        + b"fmt "
        + struct.pack("<I", len(fmt))
        + fmt
        + b"data"
        + struct.pack("<I", len(data))
        + data
    )


def decode_to_pcm(source: bytes, destination: Path, ffmpeg: str) -> None:
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as handle:
        handle.write(source)
        temp_path = handle.name
    try:
        subprocess.run(
            [
                ffmpeg,
                "-v",
                "error",
                "-y",
                "-i",
                temp_path,
                "-ar",
                "48000",
                "-ac",
                "2",
                "-c:a",
                "pcm_s16le",
                str(destination),
            ],
            check=True,
        )
    finally:
        os.unlink(temp_path)


def decode_to_mp3(source: bytes, destination: Path, ffmpeg: str) -> None:
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as handle:
        handle.write(source)
        temp_path = handle.name
    try:
        subprocess.run(
            [
                ffmpeg,
                "-v",
                "error",
                "-y",
                "-i",
                temp_path,
                "-ar",
                "48000",
                "-ac",
                "2",
                "-c:a",
                "libmp3lame",
                "-b:a",
                "160k",
                str(destination),
            ],
            check=True,
        )
    finally:
        os.unlink(temp_path)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--game-dir",
        default=os.environ.get("STARDEW_GAME_DIR", ""),
        help="Stardew Valley installation directory",
    )
    parser.add_argument(
        "--out",
        default="build/audio",
        help="output directory for local-only WAV/MP3 files (default: build/audio)",
    )
    parser.add_argument(
        "--ffmpeg",
        default=shutil.which("ffmpeg") or "",
        help="ffmpeg executable (default: find on PATH)",
    )
    parser.add_argument(
        "--no-music",
        action="store_true",
        help="extract only the short sound effects",
    )
    parser.add_argument(
        "--set",
        choices=["base", "wave8", "all"],
        default="base",
        help=(
            "which curated cue set to extract: base (default), wave8 (the "
            "AUDIO2 extras) or all"
        ),
    )
    parser.add_argument(
        "--cues",
        default="",
        help="comma-separated extra sound-effect cue names",
    )
    parser.add_argument(
        "--music-cues",
        default="",
        help="comma-separated extra music/ambience cue names",
    )
    parser.add_argument(
        "--list-cues",
        action="store_true",
        help="print every cue name in the sound bank and exit",
    )
    args = parser.parse_args()

    if not args.game_dir:
        print(
            "extract_audio: set STARDEW_GAME_DIR or pass --game-dir", file=sys.stderr
        )
        return 2
    game_dir = Path(args.game_dir)
    xact_dir = game_dir / "Content" / "XACT"
    sound_bank_path = xact_dir / "Sound Bank.xsb"
    wave_bank_path = xact_dir / "Wave Bank.xwb"
    for path in (sound_bank_path, wave_bank_path):
        if not path.is_file():
            print(f"extract_audio: missing {path}", file=sys.stderr)
            return 2
    if not args.ffmpeg:
        print("extract_audio: ffmpeg is required to decode ADPCM", file=sys.stderr)
        return 2

    output_dir = Path(args.out)
    output_dir.mkdir(parents=True, exist_ok=True)

    sound_bank = SoundBank(sound_bank_path)
    wave_bank = WaveBank(wave_bank_path)
    mapping = sound_bank.cue_mapping()

    if args.list_cues:
        for name in sound_bank.cues:
            print(name)
        return 0

    sfx_cues = list(CUES)
    music_cues = list(MUSIC_CUES)
    if args.set in ("wave8", "all"):
        sfx_cues += flatten_groups(EXTRA_SFX_CUES)
        music_cues += flatten_groups(EXTRA_MUSIC_CUES)
    sfx_cues += [c.strip() for c in args.cues.split(",") if c.strip()]
    music_cues += [c.strip() for c in args.music_cues.split(",") if c.strip()]

    # Deduplicate while keeping the first occurrence and the original order.
    sfx_cues = list(dict.fromkeys(sfx_cues))
    music_cues = list(dict.fromkeys(music_cues))
    if args.no_music:
        music_cues = []

    manifest = []
    for cue in sfx_cues:
        refs = mapping.get(cue)
        if not refs:
            print(f"extract_audio: warning: cue {cue!r} not found", file=sys.stderr)
            continue

        # Keep the first occurrence of each track; XACT can list the same wave
        # through more than one path (for example, layered events).
        unique_refs: list[tuple[int, int]] = []
        for ref in refs:
            if ref not in unique_refs:
                unique_refs.append(ref)

        for variant, (bank, track) in enumerate(unique_refs):
            if bank != 0:
                print(
                    f"extract_audio: warning: {cue} uses wave bank {bank}; skipped",
                    file=sys.stderr,
                )
                continue
            info = wave_bank.entry(track)
            if info["format_tag"] == 2:
                source = make_adpcm_wav(wave_bank, info)
            elif info["format_tag"] == 0:
                source = make_pcm_wav(wave_bank, info)
            else:
                print(
                    f"extract_audio: warning: {cue} track {track} has format "
                    f"{info['format_tag']}; skipped",
                    file=sys.stderr,
                )
                continue

            stem = safe_stem(cue)
            if len(unique_refs) != 1:
                stem = f"{stem}_{variant}"
            destination = output_dir / f"{stem}.wav"
            decode_to_pcm(source, destination, args.ffmpeg)
            entry = {
                "kind": "sfx",
                "cue": cue,
                "file": destination.name,
                "track": track,
                "sample_rate": info["sample_rate"],
                "channels": info["channels"],
            }
            category = cue_category(EXTRA_SFX_CUES, cue)
            if category:
                entry["category"] = category
            manifest.append(entry)
            print(f"extract_audio: {destination}")

    if not args.no_music:
        music_dir = output_dir / "music"
        music_dir.mkdir(parents=True, exist_ok=True)
        for cue in music_cues:
            refs = mapping.get(cue)
            if not refs:
                print(
                    f"extract_audio: warning: music cue {cue!r} not found",
                    file=sys.stderr,
                )
                continue
            track = next((track for bank, track in refs if bank == 0), None)
            if track is None:
                print(
                    f"extract_audio: warning: {cue} has no track in wave bank 0",
                    file=sys.stderr,
                )
                continue

            info = wave_bank.entry(track)
            if info["format_tag"] == 2:
                source = make_adpcm_wav(wave_bank, info)
            elif info["format_tag"] == 0:
                source = make_pcm_wav(wave_bank, info)
            else:
                print(
                    f"extract_audio: warning: {cue} track {track} has format "
                    f"{info['format_tag']}; skipped",
                    file=sys.stderr,
                )
                continue

            destination = music_dir / f"{safe_stem(cue)}.mp3"
            decode_to_mp3(source, destination, args.ffmpeg)
            entry = {
                "kind": "music",
                "cue": cue,
                "file": f"music/{destination.name}",
                "track": track,
                "sample_rate": 48000,
                "channels": 2,
                "bitrate": "160k",
            }
            category = cue_category(EXTRA_MUSIC_CUES, cue)
            if category:
                entry["category"] = category
            manifest.append(entry)
            print(f"extract_audio: {destination}")

    (output_dir / "manifest.json").write_text(
        json.dumps(manifest, indent=2) + "\n", encoding="utf-8"
    )
    print(f"extract_audio: wrote {len(manifest)} files to {output_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
