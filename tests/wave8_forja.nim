## Wave 8 lane FORJA: the Forge, Geode, Dye and Tailoring rules plus the
## shared station UI. Every expectation cites the vanilla anchor it mirrors.

import std/[options, unittest]
import std/xmltree
import std/xmlparser
import std/strtabs
import bones_rhi
import stardew_ps3/sim/[buffs, calendar, enchantments, equipment, forge, geode,
                       items, rng, tailoring, weapon_data]
import stardew_ps3/ui/forge_ui
import stardew_ps3/render/[forge_view, menu_box]
import stardew_ps3/save_player
import stardew_ps3/save_dom
import std/xmltree

proc stack(itemType, id: string, n = 1): ItemStack =
  initItemStack(itemType, id, n)

proc weapon(id: string, name = ""): ItemStack =
  result = stack("MeleeWeapon", id)
  result.name = name

suite "enchantments":
  test "tags round-trip and preserve unrelated context tags":
    var item = weapon("1")
    item.contextTags = @["custom:keep"]
    check item.addEnchantment(ekRuby)
    check item.addEnchantment(ekRuby)
    # Same kind levels up instead of duplicating (Tool.cs:1193-1204).
    check item.enchantments.len == 1
    check item.enchantments[0].level == 2
    check item.hasEnchantment(ekRuby)
    check "custom:keep" in item.contextTags
    item.removeEnchantment(ekRuby)
    check not item.hasEnchantment(ekRuby)
    check "custom:keep" in item.contextTags

  test "forge levels count gems, skip diamonds, and stop at a diamond for-unforge":
    var item = weapon("1")
    discard item.addEnchantment(ekRuby)       # level 1
    discard item.addEnchantment(ekEmerald)    # level 1
    check item.totalForgeLevels() == 2
    discard item.addEnchantment(ekDiamond)
    check item.totalForgeLevels() == 2        # Diamond never adds (Tool.cs:1172-1178)
    check item.totalForgeLevels(forUnforge = true) == 2
    discard item.addEnchantment(ekJade)
    check item.totalForgeLevels() == 3
    # for_unforge returns the count before the diamond.
    discard item.addEnchantment(ekDiamond)
    check item.totalForgeLevels() == 3
    check item.totalForgeLevels(forUnforge = true) == 2

  test "MeleeWeapon has three forge slots, other tools none":
    check weapon("1").maxForges == 3
    check stack("Hoe", "1").maxForges == 0

  test "canAddEnchantment respects the forge cap and level caps":
    var item = weapon("1")
    for gem in [ekEmerald, ekAquamarine, ekRuby]:
      check item.canAddEnchantment(gem)
      discard item.addEnchantment(gem)
    check not item.canAddEnchantment(ekTopaz)  # 3/3 forge levels used
    var capped = weapon("2")
    discard capped.addEnchantment(ekAttack)
    discard capped.addEnchantment(ekAttack)
    for _ in 0 ..< 10:
      discard capped.addEnchantment(ekAttack)
    check capped.enchantmentLevel(ekAttack) == 5  # AttackEnchantment cap

  test "secondary enchantments contribute their attribute effects":
    var item = weapon("1")
    discard item.addEnchantment(ekAttack)
    discard item.addEnchantment(ekDefense)
    discard item.addEnchantment(ekCrit)
    var attributes = BuffAttributes()
    applyEnchantmentEffects(attributes, item)
    check int(attributes.attack) == 1
    check int(attributes.defense) == 1
    check abs(attributes.criticalChanceMultiplier - 0.02'f32) < 0.0001'f32

  test "weapon enchantments only apply to melee weapons":
    check ekArtful.canApplyTo(weapon("1"))
    check not ekArtful.canApplyTo(stack("Hoe", "1"))
    check ekArchaeologist.canApplyTo(stack("Hoe", "1"))
    check not ekArchaeologist.canApplyTo(weapon("1"))

suite "forge":
  test "cost table matches GetForgeCost":
    let sword = weapon("1")
    check forgeCost(sword, stack("Object", "72")) == 10   # diamond
    check forgeCost(sword, stack("Object", "74")) == 20   # prismatic
    check forgeCost(sword, stack("Object", "896")) == 20  # galaxy soul
    check forgeCost(sword, stack("Object", "852")) == 10  # dragon tooth
    check forgeCost(sword, stack("Object", "64")) == 10   # base level 0
    check forgeCostAtLevel(3) == 25
    let ring = stack("Object", "527")
    check forgeCost(ring, stack("Object", "530")) == 20
    check forgeCost(ring, stack("Object", "64")) == 1

  test "gem forging adds and levels its enchantment":
    var rng = initCompatRandom(1)
    let left = weapon("1")
    let right = stack("Object", "64")  # ruby
    check canForge(left, right)
    let outcome = craft(left, right, rng)
    check outcome.kind == fokCrafted
    check outcome.shards == 10
    check outcome.result.get.enchantmentLevel(ekRuby) == 1
    let again = craft(outcome.result.get, right, rng)
    check again.result.get.enchantmentLevel(ekRuby) == 2

  test "diamond fills every open forge slot with distinct gems":
    var rng = initCompatRandom(7)
    let outcome = craft(weapon("1"), stack("Object", "72"), rng)
    check outcome.kind == fokCrafted
    let item = outcome.result.get
    check item.hasEnchantment(ekDiamond)
    check item.totalForgeLevels() == 3
    var gems = 0
    for entry in item.enchantments:
      if entry.kind in {ekEmerald, ekAquamarine, ekRuby, ekAmethyst, ekTopaz,
                        ekJade}:
        inc gems
    check gems == 3

  test "prismatic picks an available enchantment deterministically":
    var a = initCompatRandom(11)
    var b = initCompatRandom(11)
    let first = craft(weapon("1"), stack("Object", "74"), a)
    let second = craft(weapon("1"), stack("Object", "74"), b)
    check first.kind == fokCrafted
    check first.result.get.contextTags == second.result.get.contextTags

  test "rings combine into 880 with both nested ids":
    let a = stack("Object", "527")
    let b = stack("Object", "530")
    check canCombineRings(a, b)
    check not canCombineRings(a, a)
    let combined = combineRings(a, b)
    check combined.isSome
    check combined.get.itemId == "880"
    check combined.get.contextTags == @[CombinedRingTag & "527",
                                        CombinedRingTag & "530"]

  test "combining an already-combined ring is rejected":
    var combined = stack("Object", "880")
    combined.category = -96
    check not canCombineRings(combined, stack("Object", "530"))

  test "unforge refunds half the forge value and strips forge enchantments":
    var item = weapon("1")
    discard item.addEnchantment(ekRuby)
    discard item.addEnchantment(ekEmerald)
    discard item.addEnchantment(ekDiamond)
    check unforgeValid(item)
    let outcome = unforge(item)
    check outcome.kind == fokUnforged
    # 10 (level 0) + 15 (level 1) + 10 (diamond) = 35, refund 17.
    check outcome.shards == 17
    check not outcome.result.get.hasEnchantment(ekRuby)
    check not outcome.result.get.hasEnchantment(ekDiamond)

  test "unforging a combined ring returns both rings and ten shards":
    let combined = combineRings(stack("Object", "527"),
                                stack("Object", "530")).get
    let outcome = unforge(combined)
    check outcome.shards == 10
    check outcome.refunded.len == 2

  test "dragon tooth raises the weapon level only below 15":
    var rng = initCompatRandom(3)
    var item = weapon("1")
    item.upgradeLevel = 14
    check canForge(item, stack("Object", "852"), weaponLevel = 14)
    let outcome = craft(item, stack("Object", "852"), rng, weaponLevel = 14)
    check outcome.result.get.upgradeLevel == 15
    check not canForge(outcome.result.get, stack("Object", "852"),
                       weaponLevel = 15)

  test "galaxy soul only forges galaxy weapons and transforms at level 3":
    var rng = initCompatRandom(5)
    check not canForge(weapon("1"), stack("Object", "896"))
    var galaxy = weapon("4")
    for _ in 0 ..< 3:
      let outcome = craft(galaxy, stack("Object", "896"), rng)
      check outcome.kind == fokCrafted
      galaxy = outcome.result.get
    check galaxy.itemId == "62"
    check not galaxy.hasEnchantment(ekGalaxySoul)

  test "weapon item level follows MeleeWeapon.getItemLevel":
    let data = WeaponData(itemId: "1", minDamage: 1, maxDamage: 5,
                          speed: 0, precision: 0, defense: 0,
                          kind: wtDefenseSword, critChance: 0.02,
                          critMultiplier: 3.0)
    check weaponItemLevel(data) == 1

suite "geodes":
  test "isGeode follows the Data/Objects flags":
    let infos = [GeodeInfo(itemId: "535", dropsDefaultItems: true,
                           drops: @[GeodeDrop(chance: 1.0)]),
                 GeodeInfo(itemId: "275", drops: @[GeodeDrop(chance: 1.0)]),
                 GeodeInfo(itemId: "999", drops: @[])]
    check isGeode(stack("Object", "535"), infos)
    check isGeode(stack("Object", "275"), infos)   # DropsDefaultItems false
    check not isGeode(stack("Object", "999"), infos)
    check not isGeode(stack("Hoe", "1"), infos)
    check isGeode(stack("Object", "MysteryBox"), infos)

  test "drop conditions use the supported GameStateQuery subset":
    var ctx = GeodeContext(geodesCracked: 20)
    check conditionHolds("", ctx)
    check conditionHolds("PLAYER_STAT Current GeodesCracked 16", ctx)
    check not conditionHolds("PLAYER_STAT Current GeodesCracked 21", ctx)
    check not conditionHolds("SOME_UNMODELLED_QUERY", ctx)

  test "a forced drop resolves its RandomItemId deterministically":
    let info = GeodeInfo(itemId: "535", dropsDefaultItems: false,
      drops: @[GeodeDrop(chance: 1.0, randomItemIds: @["538"])])
    let ctx = GeodeContext(uniqueGameId: 1234)
    let geode = stack("Object", "535")
    var a = geodeRandom(geode, ctx)
    var b = geodeRandom(geode, ctx)
    let first = crackGeode(geode, some(info), ctx, a)
    let second = crackGeode(geode, some(info), ctx, b)
    check first.isSome
    check first.get.itemId == "538"
    check first.get.itemId == second.get.itemId

  test "the generic tail is deterministic per seed":
    let ctx = GeodeContext(season: Spring, uniqueGameId: 9,
                           lowGradeCrops: @["24"])
    let geode = stack("Object", "535")
    var a = geodeRandom(geode, ctx)
    var b = geodeRandom(geode, ctx)
    let first = crackGeode(geode, none(GeodeInfo), ctx, a)
    let second = crackGeode(geode, none(GeodeInfo), ctx, b)
    check first.isSome
    check first.get.itemId == second.get.itemId
    check GeodeCost == 25

  test "low-grade crop branch needs the seasonal crop table":
    let ctx = GeodeContext(uniqueGameId: 4, lowGradeCrops: @[])
    var rng = geodeRandom(stack("Object", "MysteryBox"), ctx)
    # Force the mystery tail by giving no info; whatever branch it lands on,
    # an empty crop table must not invent a crop id.
    let result = crackGeode(stack("Object", "MysteryBox"), none(GeodeInfo), ctx, rng)
    if result.isSome and result.get.itemId.len == 0:
      check false

suite "tailoring":
  test "the six dye pot groups are the vanilla tables":
    check DyePotGroups.len == 6
    check DyePotGroups[0][0] == "color_red"
    check DyePotGroups[5][^1] == "color_iridium"
    var red = stack("Object", "390")
    red.contextTags = @["color_red"]
    check potIndexFor(red) == 0
    var iridium = stack("Object", "390")
    iridium.contextTags = @["color_iridium"]
    check potIndexFor(iridium) == 5
    check potIndexFor(stack("Object", "390")) == -1

  test "dye strength follows the dye_medium/dye_strong tags":
    check dyeStrength(stack("Object", "390")) == 0.25
    var medium = stack("Object", "390")
    medium.contextTags = @["dye_medium"]
    check dyeStrength(medium) == 0.5
    var strong = stack("Object", "390")
    strong.contextTags = @["dye_strong"]
    check dyeStrength(strong) == 1.0

  test "colour tags map to the vanilla palette":
    check colorFromTags(@["color_red"]).get == RgbColor(r: 220, g: 0, b: 0, a: 255)
    check colorFromTags(@["color_iridium"]).get ==
      RgbColor(r: 105, g: 15, b: 255, a: 255)
    check colorFromTags(@["not_a_color"]).isNone

  test "Clothing.Dye moves each channel toward the dye":
    let white = RgbColor(r: 255, g: 255, b: 255, a: 255)
    let red = RgbColor(r: 220, g: 0, b: 0, a: 255)
    check dyeTowards(white, red, 0.25) ==
      RgbColor(r: 220, g: 191, b: 191, a: 255)
    check dyeTowards(white, red, 1.0) == red

  test "dyeing clothes keeps the item and records the colour tag":
    var shirt = stack("Shirt", "1000")
    var dye = stack("Object", "390")
    dye.contextTags = @["color_red"]
    check dyeItems(shirt, dye)
    check shirt.clothesColor == RgbColor(r: 220, g: 191, b: 191, a: 255)
    check clothesColor(shirt) == shirt.clothesColor

  test "prismatic dye marks the clothing prismatic":
    var shirt = stack("Shirt", "1000")
    check dyeItems(shirt, stack("Object", "74"))
    check PrismaticTag in shirt.contextTags

  test "boots merge copies the applied stats":
    var left = stack("Boots", "504")
    left.defenseBonus = 1
    left.immunityBonus = 1
    var right = stack("Boots", "505")
    right.defenseBonus = 4
    right.immunityBonus = 3
    right.price = 900
    let result = craftItem(left, right, @[])
    check result.kind == trkMergeBoots
    check result.item.get.defenseBonus == 4
    check result.item.get.immunityBonus == 3
    check result.item.get.price == 900

  test "recipe matching requires every tag":
    let recipe = TailorRecipe(firstItemTags: @["cloth"],
                              secondItemTags: @["color_red"],
                              craftedItemId: "(S)1001")
    var cloth = stack("Object", "338")
    cloth.contextTags = @["cloth"]
    var red = stack("Object", "390")
    red.contextTags = @["color_red"]
    check recipeForItems([recipe], cloth, red).isSome
    check recipeForItems([recipe], red, cloth).isNone
    check not requiredTagsMatch(cloth, [])
    check isValidCraft(cloth, red, [recipe])
    let made = craftItem(cloth, red, [recipe])
    check made.kind == trkItem
    check made.item.get.itemType == "Shirt"
    check made.item.get.itemId == "1001"

  test "legacy tailoring ids convert like the vanilla helper":
    check convertLegacyItemId("1000") == "(S)1000"
    check convertLegacyItemId("2005") == "(H)5"
    check convertLegacyItemId("12") == "(P)12"
    check convertLegacyItemId("-24") == "(O)24"
    check convertLegacyItemId("(S)1000") == "(S)1000"

  test "the dye bench needs all six pots and averages their colours":
    var pots: array[6, Option[ItemStack]]
    check not canDyePots(pots)
    for i in 0 ..< 6:
      var pot = stack("Object", "390")
      pot.contextTags = @[DyePotGroups[i][0]]
      pots[i] = some(pot)
    check canDyePots(pots)
    let color = averagePotColor(pots)
    check color.a == 255
    check color.r > 0

suite "forge station UI":
  test "slot counts per station":
    var ui = ForgeUiState()
    ui.openForgeUi(fskGeode)
    check ui.slotCount == 1
    ui.openForgeUi(fskDye)
    check ui.slotCount == 6
    ui.openForgeUi(fskForge)
    check ui.slotCount == 2

  test "Cross moves the selected bag stack into the next slot":
    var ui = ForgeUiState()
    ui.openForgeUi(fskForge)
    var inventory = initInventory(36)
    inventory.slots[0] = some(stack("Object", "64"))
    let event = ui.handleForgeInput(ForgeInput(confirm: true), inventory)
    check event.kind == fekPlace
    check event.inventoryIndex == 0
    check ui.slots[0].isSome
    # The bag still holds it: the host removes it on fekPlace.
    check inventory.slots[0].isSome

  test "Circle returns filled slots before closing":
    var ui = ForgeUiState()
    ui.openForgeUi(fskForge)
    var inventory = initInventory(36)
    inventory.slots[0] = some(stack("Object", "64"))
    discard ui.handleForgeInput(ForgeInput(confirm: true), inventory)
    let event = ui.handleForgeInput(ForgeInput(cancel: true), inventory)
    check event.kind == fekReturnAll
    check ui.open
    ui.clearSlots()
    let closed = ui.handleForgeInput(ForgeInput(cancel: true), inventory)
    check closed.kind == fekClose
    check not ui.open

  test "Square emits the action and L1/R1 unforge on the Forge":
    var ui = ForgeUiState()
    ui.openForgeUi(fskForge)
    var inventory = initInventory(36)
    check ui.handleForgeInput(ForgeInput(action: true), inventory).kind ==
      fekAction
    check ui.handleForgeInput(ForgeInput(prev: true), inventory).kind ==
      fekUnforge
    ui.openForgeUi(fskDye)
    let before = ui.colorIndex
    discard ui.handleForgeInput(ForgeInput(next: true), inventory)
    check ui.colorIndex == (before + 1) mod 6

suite "enchantment save persistence":
  proc itemNode(inner: string): XmlNode =
    parseXml("<Item xsi:type=\"MeleeWeapon\">" & inner & "</Item>")

  test "existing enchantment XML parses into tags":
    let node = itemNode("<enchantments>" &
      "<BaseEnchantment xsi:type=\"RubyEnchantment\"><level>2</level></BaseEnchantment>" &
      "</enchantments>")
    check parseEnchantmentTags(childNamed(node, "enchantments")) ==
      @["enchant:Ruby:2"]

  test "an unchanged enchantment list leaves the node untouched":
    let node = itemNode("<enchantments>" &
      "<BaseEnchantment xsi:type=\"RubyEnchantment\"><level>2</level></BaseEnchantment>" &
      "</enchantments>")
    var item = weapon("1")
    item.contextTags = @["enchant:Ruby:2"]
    syncEnchantments(node, item)
    check childNamed(node, "enchantments")[0].attrs["xsi:type"] ==
      "RubyEnchantment"

  test "a changed level is written back":
    let node = itemNode("<enchantments>" &
      "<BaseEnchantment xsi:type=\"RubyEnchantment\"><level>2</level></BaseEnchantment>" &
      "</enchantments>")
    var item = weapon("1")
    item.contextTags = @["enchant:Ruby:3"]
    syncEnchantments(node, item)
    check nodeText(childNamed(childNamed(node, "enchantments")[0], "level")) == "3"

  test "an unknown mod enchantment is preserved, never dropped":
    let node = itemNode("<enchantments>" &
      "<BaseEnchantment xsi:type=\"ModEnchantment\"><level>1</level></BaseEnchantment>" &
      "</enchantments>")
    var item = weapon("1")
    syncEnchantments(node, item)
    check not childNamed(node, "enchantments").isNil

  test "new item nodes carry their enchantments":
    var item = weapon("1")
    discard item.addEnchantment(ekEmerald)
    let node = createItemNode(item)
    check not childNamed(node, "enchantments").isNil
    check parseEnchantmentTags(childNamed(node, "enchantments")) ==
      @["enchant:Emerald:1"]

suite "forge view budget":
  test "a full panel stays well under the command FIFO":
    var buffer = newSeq[RhiCmd](8192)
    var view = ForgePanelView(
      screenWidth: 1280, screenHeight: 720,
      title: "The Forge", moneyText: "12345g",
      actionLabel: "Forge", actionEnabled: true,
      footer: "D-pad select  X place  Square act  Circle back",
      menuTiles: MenuBoxAtlas())
    for i in 0 ..< 10:
      view.slotLines.add "Row " & $i & ": Ruby Enchantment x2"
    view.detailLines.add "Cinder shards: 20"
    view.resultText = "Result: Infinity Blade"
    let count = int(drawForgePanel(addr buffer[0], 0, cint(buffer.len), view))
    check count > 0
    check count < 6000
