#!/usr/bin/env python3
"""Generate src/stardew_ps3/platform/audio_cues.nim from the audio manifest.

The manifest (build/audio/manifest.json, written by tools/extract_audio.py)
lists every extracted sfx file grouped by cue name. The Sfx enum in
src/stardew_ps3/host/locations.nim is the game's cue id. This script joins the
two, applying the per-cue gain the old C bridge hard-coded in g_cue_defs, and
fails loudly if a Sfx value has no cue in the manifest.

Usage: tools/gen_audio_cues.py [--manifest PATH] [--out PATH]
"""

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOCATIONS = ROOT / "src/stardew_ps3/host/locations.nim"
MANIFEST = ROOT / "build/audio/manifest.json"
OUTPUT = ROOT / "src/stardew_ps3/platform/audio_cues.nim"

# Sfx enum member -> manifest cue name, plus the gain the old PS3 bridge used
# (platform/ps3/audio_bridge.c g_cue_defs). sfxNone is silence.
SFX_CUES = {
    "sfxHoe": ("hoeHit", 0.92),
    "sfxWater": ("wateringCan", 0.86),
    "sfxSeeds": ("seeds", 0.86),
    "sfxHarvest": ("harvest", 0.95),
    "sfxPickup": ("pickUpItem", 0.86),
    "sfxCoin": ("coin", 0.80),
    "sfxDoorOpen": ("doorOpen", 0.88),
    "sfxDoorClose": ("doorClose", 0.88),
    "sfxToolSwap": ("toolSwap", 0.74),
    "sfxSelect": ("smallSelect", 0.74),
    "sfxShip": ("Ship", 0.95),
    "sfxBusDoor": ("busDoorOpen", 0.86),
    "sfxCancel": ("cancel", 0.66),
    "sfxGrassStep": ("grassyStep", 0.42),
    "sfxWoodStep": ("woodyStep", 0.44),
    "sfxStoneStep": ("stoneStep", 0.42),
    # Terrain-aware steps (FarmerSprite.cs:905-925). They were extracted but
    # had no Sfx, so the pipeline produced dead WAVs.
    "sfxSandyStep": ("sandyStep", 0.42),
    "sfxThudStep": ("thudStep", 0.44),
    "sfxFootstep": ("Cowboy_Footstep", 0.40),
    "sfxGunshot": ("Cowboy_gunshot", 0.55),
    "sfxBigSelect": ("bigDeSelect", 0.80),
    "sfxMouseClick": ("mouseClick", 0.55),
    "sfxDuck": ("Duck", 0.62),
    "sfxFishSlap": ("fishSlap", 0.62),
    "sfxMossCut": ("moss_cut", 0.60),
    # Random outdoor ambience (GameLocation.cs:4230-4242). They had no entry
    # in the old bridge, so they keep XACT's neutral gain.
    "sfxBirds": ("SpringBirds", 1.00),
    "sfxCrickets": ("crickets", 1.00),
    "sfxRainSound": ("rainsound", 1.00),
    # Wave 9: the remaining wave8 cues. Terrain/tool sounds reuse the footstep
    # and tool gains above; combat and thunder keep XACT's neutral-ish level.
    "sfxSnowStep": ("snowyStep", 0.42),
    "sfxWaterSlosh": ("waterSlosh", 0.44),
    "sfxAxe": ("axchop", 0.92),
    "sfxHammer": ("hammer", 0.92),
    "sfxThunder": ("thunder", 0.80),
    "sfxThunderSmall": ("thunder_small", 0.70),
    "sfxSwordSwipe": ("swordswipe", 0.62),
    "sfxDaggerSwipe": ("daggerswipe", 0.62),
    "sfxClubSwipe": ("clubswipe", 0.66),
    "sfxHitEnemy": ("hitEnemy", 0.70),
    "sfxMonsterDead": ("monsterdead", 0.70),
    "sfxSlimeHit": ("slimeHit", 0.70),
    "sfxSlimeDead": ("slimedead", 0.70),
    "sfxShadowHit": ("shadowHit", 0.70),
    "sfxShadowDie": ("shadowDie", 0.70),
    "sfxSkeletonHit": ("skeletonHit", 0.70),
    "sfxSkeletonDie": ("skeletonDie", 0.70),
    "sfxSerpentHit": ("serpentHit", 0.70),
    "sfxSerpentDie": ("serpentDie", 0.70),
    "sfxMagmaHit": ("magma_sprite_hit", 0.70),
    "sfxMagmaDie": ("magma_sprite_die", 0.70),
    "sfxRockGolemHit": ("rockGolemHit", 0.70),
    "sfxRockGolemDie": ("rockGolemDie", 0.70),
    "sfxClubHit": ("clubhit", 0.66),
    "sfxDirtyHit": ("dirtyHit", 0.60),
    "sfxCowboyHit": ("cowboy_monsterhit", 0.55),
    "sfxCowboyDie": ("Cowboy_monsterDie", 0.55),
    # Wave 17: animal-tool feedback. Vanilla plays these from beginUsing
    # (MilkPail.cs:46, Shears.cs:51) before the coin on success.
    "sfxMilking": ("Milking", 0.80),
    "sfxScissors": ("scissors", 0.80),
}


def parse_sfx_enum(path: Path) -> list[str]:
    text = path.read_text(encoding="utf-8")
    match = re.search(r"Sfx\* = enum(.*?)(?:\n\s*\n|\Z)", text, re.S)
    if not match:
        sys.exit(f"gen_audio_cues: Sfx enum not found in {path}")
    names = []
    for line in match.group(1).splitlines():
        line = line.split("#", 1)[0].strip()
        if not line:
            continue
        name = line.split("=", 1)[0].strip()
        if name:
            names.append(name)
    return names


def load_manifest(path: Path) -> dict[str, list[str]]:
    entries = json.loads(path.read_text(encoding="utf-8"))
    cues: dict[str, list[str]] = {}
    for entry in entries:
        if entry.get("kind") != "sfx":
            continue
        cues.setdefault(entry["cue"], []).append(entry["file"])
    return cues


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--manifest", type=Path, default=MANIFEST)
    parser.add_argument("--out", type=Path, default=OUTPUT)
    args = parser.parse_args()

    enum_names = parse_sfx_enum(LOCATIONS)
    manifest = load_manifest(args.manifest)

    known = set(enum_names)
    for name in SFX_CUES:
        if name not in known:
            sys.exit(f"gen_audio_cues: {name} is not in the Sfx enum")
    for name in enum_names:
        if name != "sfxNone" and name not in SFX_CUES:
            sys.exit(f"gen_audio_cues: Sfx.{name} has no cue mapping")

    lines = [
        "## Generated by tools/gen_audio_cues.py from build/audio/manifest.json.",
        "## Do not edit by hand: re-run the generator after changing the manifest",
        "## or the Sfx enum.",
        "",
        "import ../host/locations",
        "",
        "type",
        "  AudioCueDef* = object",
        "    ## Per-cue gain and the WAV variants played round-robin.",
        "    gain*: float32",
        "    files*: seq[string]",
        "",
        "const AudioCueDefs*: array[Sfx, AudioCueDef] = [",
        "  sfxNone: AudioCueDef(gain: 0.0, files: @[]),",
    ]
    for name in enum_names:
        if name == "sfxNone":
            continue
        cue, gain = SFX_CUES[name]
        files = manifest.get(cue)
        if not files:
            sys.exit(f"gen_audio_cues: no cue '{cue}' for Sfx.{name} "
                     f"in {args.manifest}")
        quoted = ", ".join(json.dumps(f) for f in files)
        lines.append(f"  {name}: AudioCueDef(gain: {gain:.2f}, "
                     f"files: @[{quoted}]),")
    lines.append("]")
    lines.append("")

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text("\n".join(lines), encoding="utf-8")
    print(f"gen_audio_cues: wrote {args.out} "
          f"({len(enum_names) - 1} cues)")


if __name__ == "__main__":
    main()
