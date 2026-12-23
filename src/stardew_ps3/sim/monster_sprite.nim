## Monster sprite-sheet geometry and the basic animation state machine.
##
## Pure presentation math: no textures, no map, no render imports. The atlas
## itself is packed by tools/assetdump (content/monster_data owns the JSON
## rects); this module only says which 16xH cell of a monster's sheet a given
## state shows.
##
## Reference decompilation (read-only):
##   SV/StardewValley/AnimatedSprite.cs  default frame grid (4 columns,
##       SpriteWidth 16, SpriteHeight 24)
##   SV/StardewValley.Monsters/GreenSlime.cs:302,338   SpriteHeight = 24
##   SV/StardewValley.Monsters/Bug.cs:38,80            SpriteHeight = 16
##   SV/StardewValley.Monsters/Grub.cs:74              SpriteHeight = 24
##   SV/StardewValley.Monsters/RockCrab.cs:78          SpriteHeight = 24
## Every other mine monster keeps AnimatedSprite's 24 px default.
##
## Row meaning in the packed sheets is art data, not gameplay. The port uses
## row 0 for walking/idle and row 1 for the attack pose, clamped to the rows the
## packed rect actually contains, so a trimmed sheet can never sample outside
## its rectangle.

import ./mine_monsters

type
  MonsterAnimState* = enum
    masWalk
    masAttack
    masFlash
    masDeath

const
  MonsterFrameWidth* = 16
  MonsterFrameMs* = 100          ## four-frame cycle, 100 ms per frame
  MonsterDeathMs* = 500         ## fade-out used by beginDeath

proc monsterFrameHeight*(kind: MonsterKind): int =
  ## Per-class SpriteHeight from the anchors above; 24 is the AnimatedSprite
  ## default.
  case kind
  of mkBug:
    16
  else:
    24

proc monsterSpriteKey*(dataName: string): string =
  ## Atlas sheet name (without the "Characters/Monsters/" prefix) for a
  ## monster. The packed atlas currently ships eight sheets; slime colour
  ## variants share the Green Slime sheet geometry, so Frost Jelly (levels
  ## 40-79) and Sludge (80+) fall back to it instead of drawing the debug
  ## silhouette. Shadow Guy and Skeleton Warrior have no packed sheet yet
  ## (the atlas is owned by the asset lane) and keep the silhouette fallback.
  case dataName
  of "Frost Jelly", "Sludge": "Green Slime"
  else: dataName

proc monsterFrameColumn*(animMs: int): int =
  ## Four-frame loop. Negative time (uninitialised) clamps to frame 0.
  if animMs <= 0: 0
  else: (animMs div MonsterFrameMs) mod 4

proc monsterFrameRow*(state: MonsterAnimState): int =
  ## Row 0 is the idle/walk cycle shared by every monster sheet; row 1 is the
  ## attack pose when the sheet has one.
  case state
  of masAttack: 1
  else: 0

proc monsterFrameRect*(spriteX, spriteY, spriteH, frameH, column, row: int):
    tuple[x, y, w, h: int] =
  ## Source rect inside a packed atlas for one frame, given the sheet origin,
  ## its trimmed height, the per-class frame height and the wanted
  ## column/row. Both are clamped so a trimmed sheet can never sample outside
  ## its rectangle. Shared by the mine (MonsterKind) and the volcano
  ## (VolcanoMonsterKind), whose frame heights differ per class.
  let rows = max(1, spriteH div max(1, frameH))
  let clampedRow = min(max(0, row), rows - 1)
  let clampedColumn = max(0, column) mod 4
  (x: spriteX + clampedColumn * MonsterFrameWidth,
   y: spriteY + clampedRow * frameH,
   w: MonsterFrameWidth,
   h: frameH)

proc monsterFrame*(spriteX, spriteY, spriteH: int, kind: MonsterKind,
                   state: MonsterAnimState, animMs: int):
    tuple[x, y, w, h: int] =
  ## Source rect inside the packed atlas for one frame. `spriteX/spriteY` are
  ## the monster's rect origin from monster_atlas.json and `spriteH` its
  ## trimmed height. The row is clamped to the remaining rows so trimmed
  ## sheets stay inside their rect.
  monsterFrameRect(spriteX, spriteY, spriteH, monsterFrameHeight(kind),
                   monsterFrameColumn(animMs), monsterFrameRow(state))

proc flashVisible*(invincibleMs, animMs: int): bool =
  ## Monster invincibility blinks the sprite. 80 ms on / 80 ms off during the
  ## 450 ms post-hit window (Monster.cs:72, :588).
  if invincibleMs <= 0:
    return true
  (animMs div 80) mod 2 == 0

proc deathAlpha*(deathMs: int): uint8 =
  ## Fade the corpse out over MonsterDeathMs. `deathMs` is the remaining time:
  ## 500 is the first frame (fully opaque), 1 the last (transparent), and 0
  ## means "not dying" (no fade started) so the sprite stays opaque.
  if deathMs <= 0:
    return 255
  let remaining = min(MonsterDeathMs, deathMs)
  uint8(255 * (remaining - 1) div (MonsterDeathMs - 1))
