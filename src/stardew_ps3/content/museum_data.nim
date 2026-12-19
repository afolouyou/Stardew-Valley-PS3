## Real museum data for the port.
##
## `MuseumRewards` below is Data/MuseumRewards, dumped from the game content
## (StardewValley.GameData.Museum.MuseumRewards) and transcribed without
## edits. Vanilla reads it in LibraryMuseum.getRewardsForPlayer
## (LibraryMuseum.cs:263-305); the evaluation rules live in sim/museum.
##
## There is no runtime JSON file for this table in the asset dump yet, so the
## rows are compiled in. Regenerate them from the game's Content/Data/
## MuseumRewards.xnb if a future version changes the data.

import std/[tables]
import ../sim/museum
import ./data

const MuseumRewards* = [
  MuseumRewardDef(id: "dwarf",
    requirements: @[MuseumRequirement(tag: "id_o_96", count: 1), MuseumRequirement(tag: "id_o_97", count: 1), MuseumRequirement(tag: "id_o_98", count: 1), MuseumRequirement(tag: "id_o_99", count: 1)],
    rewardItemId: "(O)326",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "chicken",
    requirements: @[MuseumRequirement(tag: "id_o_113", count: 1), MuseumRequirement(tag: "item_type_arch", count: 5)],
    rewardItemId: "(F)1305",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "arch15",
    requirements: @[MuseumRequirement(tag: "item_type_arch", count: 15)],
    rewardItemId: "(F)1304",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "arch20",
    requirements: @[MuseumRequirement(tag: "item_type_arch", count: 20)],
    rewardItemId: "(BC)139",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "burnt_offering",
    requirements: @[MuseumRequirement(tag: "id_o_108", count: 1), MuseumRequirement(tag: "id_o_122", count: 1), MuseumRequirement(tag: "item_type_arch", count: 11)],
    rewardItemId: "(F)1545",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "flute",
    requirements: @[MuseumRequirement(tag: "id_o_119", count: 1), MuseumRequirement(tag: "item_type_arch", count: 3)],
    rewardItemId: "(O)464",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "drum",
    requirements: @[MuseumRequirement(tag: "id_o_123", count: 1), MuseumRequirement(tag: "item_type_arch", count: 3)],
    rewardItemId: "(O)463",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "ancient_seed",
    requirements: @[MuseumRequirement(tag: "id_o_114", count: 1)],
    rewardItemId: "(O)499",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "ancient_seed_recipe",
    requirements: @[MuseumRequirement(tag: "id_o_114", count: 1)],
    rewardItemId: "(O)499",
    rewardItemCount: 1,
    rewardItemIsSpecial: true,
    rewardItemIsRecipe: true),
  MuseumRewardDef(id: "sloth_l",
    requirements: @[MuseumRequirement(tag: "id_o_579", count: 1), MuseumRequirement(tag: "id_o_581", count: 1), MuseumRequirement(tag: "id_o_582", count: 1)],
    rewardItemId: "(F)1301",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "sloth_2",
    requirements: @[MuseumRequirement(tag: "id_o_583", count: 1), MuseumRequirement(tag: "id_o_584", count: 1)],
    rewardItemId: "(F)1302",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "sloth_3",
    requirements: @[MuseumRequirement(tag: "id_o_580", count: 1), MuseumRequirement(tag: "id_o_585", count: 1)],
    rewardItemId: "(F)1303",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "mineral11",
    requirements: @[MuseumRequirement(tag: "item_type_minerals", count: 11)],
    rewardItemId: "(F)1298",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "mineral21",
    requirements: @[MuseumRequirement(tag: "item_type_minerals", count: 21)],
    rewardItemId: "(BC)94",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "mineral31",
    requirements: @[MuseumRequirement(tag: "item_type_minerals", count: 31)],
    rewardItemId: "(F)1299",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "mineral40",
    requirements: @[MuseumRequirement(tag: "item_type_minerals", count: 40)],
    rewardItemId: "(F)131",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "mineral50",
    requirements: @[MuseumRequirement(tag: "item_type_minerals", count: 50)],
    rewardItemId: "(BC)21",
    rewardItemCount: 1,
    rewardItemIsSpecial: true),
  MuseumRewardDef(id: "museum5",
    requirements: @[MuseumRequirement(tag: "", count: 5)],
    rewardItemId: "(O)474",
    rewardItemCount: 9,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum10",
    requirements: @[MuseumRequirement(tag: "", count: 10)],
    rewardItemId: "(O)479",
    rewardItemCount: 9,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum15",
    requirements: @[MuseumRequirement(tag: "", count: 15)],
    rewardItemId: "(O)486",
    rewardItemCount: 1,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum20",
    requirements: @[MuseumRequirement(tag: "", count: 20)],
    rewardItemId: "(F)1541",
    rewardItemCount: 1,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum25",
    requirements: @[MuseumRequirement(tag: "", count: 25)],
    rewardItemId: "(F)1554",
    rewardItemCount: 1,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum30",
    requirements: @[MuseumRequirement(tag: "", count: 30)],
    rewardItemId: "(F)1669",
    rewardItemCount: 1,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum35",
    requirements: @[MuseumRequirement(tag: "", count: 35)],
    rewardItemId: "(O)490",
    rewardItemCount: 9,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum40",
    requirements: @[MuseumRequirement(tag: "", count: 40)],
    rewardItemId: "(BC)140",
    rewardItemCount: 1,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum50",
    requirements: @[MuseumRequirement(tag: "", count: 50)],
    rewardItemId: "(F)1671",
    rewardItemCount: 1,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum60",
    requirements: @[MuseumRequirement(tag: "", count: 60)],
    rewardItemCount: 1,
    flagOnCompletion: true,
    rewardActions: @["MarkEventSeen Host 295672"]),
  MuseumRewardDef(id: "museum70",
    requirements: @[MuseumRequirement(tag: "", count: 70)],
    rewardItemId: "(O)253",
    rewardItemCount: 3,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum80",
    requirements: @[MuseumRequirement(tag: "", count: 80)],
    rewardItemId: "(O)688",
    rewardItemCount: 5,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museum90",
    requirements: @[MuseumRequirement(tag: "", count: 90)],
    rewardItemId: "(O)279",
    rewardItemCount: 1,
    flagOnCompletion: true),
  MuseumRewardDef(id: "museumComplete",
    requirements: @[MuseumRequirement(tag: "", count: -1)],
    rewardItemId: "(O)434",
    rewardItemCount: 1,
    flagOnCompletion: true)
]

proc defaultMuseumRewards*(): seq[MuseumRewardDef] =
  ## The full table, in data order (dictionary order from the dump).
  for reward in MuseumRewards:
    result.add reward

proc museumTotalArtifacts*(objects: Table[string, ObjectData]): int =
  ## LibraryMuseum.totalArtifacts (LibraryMuseum.cs:22-37): every Object that
  ## IsItemSuitableForDonation accepts before checking donated items. The
  ## dump's ObjectData carries Data/Objects' Type and ContextTags, which is
  ## all isDonatable needs.
  for itemId, data in objects:
    if isDonatable(itemId, data.kind, data.contextTags, false):
      inc result

proc museumItemTags*(objects: Table[string, ObjectData]):
    Table[string, seq[string]] =
  ## Context tags per donated item id, fed to sim/museum.countByTag.
  result = initTable[string, seq[string]]()
  for itemId, data in objects:
    result[itemId] = baseItemTags(itemId, data.kind, data.contextTags)
