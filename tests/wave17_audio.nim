## Wave 17 audio lane: cue-table parity and the 64-cue budget.
##
## Pure host tests. Cue registration runs through bones_audio's headless
## backend (platform/audio), so this suite needs no PS3 toolchain and no
## extracted assets on disk.

import std/[sets, strutils, unittest]
import stardew_ps3/host/locations
import stardew_ps3/platform/audio

suite "wave17 cue table: budget and uniqueness":
  test "the Sfx enum plus positional duplicates fits BA_MAX_CUES":
    check audioBoot("")
    # The enum is the cue id source; duplicates start right after it
    # (platform/audio.nim, AttenuatedBase). BA_MAX_CUES is 64.
    check ord(high(Sfx)) < 64
    check ord(high(Sfx)) + 1 <= 64

  test "every Sfx except sfxNone registers at least one file":
    check audioBoot("")
    for sfx in Sfx:
      if sfx == sfxNone:
        continue
      check audioCueFiles(ord(sfx)).len > 0

  test "no two cues share the same file set":
    # A duplicate would mean one cue was mapped twice in gen_audio_cues.py.
    check audioBoot("")
    var seen = initHashSet[string]()
    for sfx in Sfx:
      if sfx == sfxNone:
        continue
      let files = audioCueFiles(ord(sfx)).join("|")
      check files notin seen
      seen.incl files

  test "cue ids are the enum ordinals, not a second table":
    for sfx in Sfx:
      check audioCueIndex(sfx) == ord(sfx)

suite "wave17 animal-tool cues":
  test "milk pail and shears resolve to the XACT clips":
    check audioBoot("")
    check audioCueFiles(ord(sfxMilking)) == @["Milking.wav"]
    check audioCueFiles(ord(sfxScissors)) == @["scissors.wav"]

  test "the new cues are appended, so old ordinals are unchanged":
    # sfxCowboyDie was the last wave-9 cue; the wave-17 cues follow it.
    check ord(sfxMilking) == ord(sfxCowboyDie) + 1
    check ord(sfxScissors) == ord(sfxMilking) + 1

suite "wave17 positional duplicates after the budget cut":
  test "footsteps and the hoe keep a half-gain duplicate":
    check audioBoot("")
    for sfx in [sfxGrassStep, sfxStoneStep, sfxWoodStep, sfxSandyStep,
                sfxThudStep, sfxHoe]:
      let index = attenuatedCueIndex(sfx)
      check index >= 0
      check index < 64
      check audioCueFiles(index) == audioCueFiles(ord(sfx))

  test "coin and pickup lost theirs to make room for the animal tools":
    check attenuatedCueIndex(sfxCoin) == -1
    check attenuatedCueIndex(sfxPickup) == -1

  test "the duplicates are unique and inside the backend limit":
    check audioBoot("")
    var ids = initHashSet[int]()
    for sfx in Sfx:
      let index = attenuatedCueIndex(sfx)
      if index >= 0:
        check index < 64
        check index notin ids
        ids.incl index
    check ids.len == 6

suite "wave17 monster cue families":
  test "the six extracted families keep their own hit/death pair":
    check monsterHitSfx("Green Slime") == sfxSlimeHit
    check monsterDeathSfx("Green Slime") == sfxSlimeDead
    check monsterHitSfx("Skeleton") == sfxSkeletonHit
    check monsterHitSfx("Shadow Brute") == sfxShadowHit
    check monsterHitSfx("Serpent") == sfxSerpentHit
    check monsterHitSfx("Magma Sprite") == sfxMagmaHit
    check monsterHitSfx("Stone Golem") == sfxRockGolemHit

  test "families without an extracted cue stay on the generic pair":
    # Bat/Ghost/Duggy/Dust Spirit/Fly have no separate hit/death cue in
    # vanilla either (they share hitEnemy/monsterdead), so the generic pair
    # is the correct fallback, not a gap.
    check monsterHitSfx("Bat") == sfxHitEnemy
    check monsterDeathSfx("Bat") == sfxMonsterDead
    check monsterHitSfx("Ghost") == sfxHitEnemy
