## Profession definitions (Data/Farmer professions, Farmer.cs professions
## NetIntList and LevelUpMenu.getProfessionName, LevelUpMenu.cs:270-306).
##
## Profession ids are `skill * 6 + n` (LevelUpMenu.cs:425-436): farming 0-5,
## fishing 6-11, foraging 12-17, mining 18-23, combat 24-29. At level 5 the two
## options are `base` and `base+1`; at level 10 they depend on the level-5
## pick: `base+2`/`base+3` after the first, `base+4`/`base+5` after the second
## (LevelUpMenu.cs:559-576). Names come from getProfessionName (exact); the
## descriptions are the vanilla text condensed to one line.

import std/options

type
  ProfessionInfo* = object
    id*: int
    name*: string
    description*: string
    skill*: int        ## 0 farming, 1 fishing, 2 foraging, 3 mining, 4 combat
    level*: int        ## 5 or 10

const
  ProfessionTable* = [
    ProfessionInfo(id: 0, name: "Rancher",
      description: "Animal products are worth 20% more.",
      skill: 0, level: 5),
    ProfessionInfo(id: 1, name: "Tiller",
      description: "Crops grown are worth 10% more.",
      skill: 0, level: 5),
    ProfessionInfo(id: 2, name: "Coopmaster",
      description: "Coop animals befriend you faster and their products are worth more.",
      skill: 0, level: 10),
    ProfessionInfo(id: 3, name: "Shepherd",
      description: "Barn animals befriend you faster and their products are worth more.",
      skill: 0, level: 10),
    ProfessionInfo(id: 4, name: "Artisan",
      description: "Artisan goods are worth 40% more.",
      skill: 0, level: 10),
    ProfessionInfo(id: 5, name: "Agriculturist",
      description: "Crops grow 10% faster.",
      skill: 0, level: 10),
    ProfessionInfo(id: 6, name: "Fisher",
      description: "Fish are worth 25% more.",
      skill: 1, level: 5),
    ProfessionInfo(id: 7, name: "Trapper",
      description: "Crab pots need no bait and produce faster.",
      skill: 1, level: 5),
    ProfessionInfo(id: 8, name: "Angler",
      description: "Fish are worth 50% more.",
      skill: 1, level: 10),
    ProfessionInfo(id: 9, name: "Pirate",
      description: "Treasure chests appear more often while fishing.",
      skill: 1, level: 10),
    ProfessionInfo(id: 10, name: "Mariner",
      description: "Crab pots never catch trash.",
      skill: 1, level: 10),
    ProfessionInfo(id: 11, name: "Luremaster",
      description: "Crab pots no longer require bait.",
      skill: 1, level: 10),
    ProfessionInfo(id: 12, name: "Forester",
      description: "Wood is worth 50% more.",
      skill: 2, level: 5),
    ProfessionInfo(id: 13, name: "Gatherer",
      description: "Wild forageables sometimes come in pairs.",
      skill: 2, level: 5),
    ProfessionInfo(id: 14, name: "Lumberjack",
      description: "Hardwood drops from ordinary trees.",
      skill: 2, level: 10),
    ProfessionInfo(id: 15, name: "Tapper",
      description: "Tapped trees produce syrup faster and it is worth more.",
      skill: 2, level: 10),
    ProfessionInfo(id: 16, name: "Botanist",
      description: "Forageables are always iridium quality.",
      skill: 2, level: 10),
    ProfessionInfo(id: 17, name: "Tracker",
      description: "The location of forageables is shown.",
      skill: 2, level: 10),
    ProfessionInfo(id: 18, name: "Miner",
      description: "Ore nodes drop one extra ore.",
      skill: 3, level: 5),
    ProfessionInfo(id: 19, name: "Geologist",
      description: "Stone nodes can drop gems and gems can drop in pairs.",
      skill: 3, level: 5),
    ProfessionInfo(id: 20, name: "Blacksmith",
      description: "Metal bars are worth 50% more.",
      skill: 3, level: 10),
    ProfessionInfo(id: 21, name: "Prospector",
      description: "Geodes are found more often.",
      skill: 3, level: 10),
    ProfessionInfo(id: 22, name: "Excavator",
      description: "Geode treasures are doubled.",
      skill: 3, level: 10),
    ProfessionInfo(id: 23, name: "Gemologist",
      description: "Gems are worth 30% more.",
      skill: 3, level: 10),
    ProfessionInfo(id: 24, name: "Fighter",
      description: "Attack +10% and max health +15.",
      skill: 4, level: 5),
    ProfessionInfo(id: 25, name: "Scout",
      description: "Critical strike chance +50%.",
      skill: 4, level: 5),
    ProfessionInfo(id: 26, name: "Brute",
      description: "Attack +15% and max health +25.",
      skill: 4, level: 10),
    ProfessionInfo(id: 27, name: "Defender",
      description: "Max health +25.",
      skill: 4, level: 10),
    ProfessionInfo(id: 28, name: "Acrobat",
      description: "Skill cooldowns are 15% shorter.",
      skill: 4, level: 10),
    ProfessionInfo(id: 29, name: "Desperado",
      description: "Critical hits deal more damage.",
      skill: 4, level: 10)]

proc professionInfo*(id: int): Option[ProfessionInfo] =
  for info in ProfessionTable:
    if info.id == id:
      return some(info)
  none(ProfessionInfo)

proc professionName*(id: int): string =
  let info = professionInfo(id)
  if info.isSome: info.get.name else: "Profession " & $id

proc professionChoices*(skill: int, level: int, firstPick: bool): (int, int) =
  ## The two ids offered by LevelUpMenu for this milestone. `firstPick` is
  ## whether the level-5 option in the first column was chosen; it only
  ## matters at level 10 (LevelUpMenu.cs:559-576).
  let base = skill * 6
  if level == 5:
    return (base, base + 1)
  if firstPick:
    return (base + 2, base + 3)
  (base + 4, base + 5)
