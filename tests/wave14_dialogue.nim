## Wave 14 dialogue edges: portrait variants and slots, %band/%book/%favorite
## from the save, the ProfileMenu gift log and the giftedItems persistence.
##
## Anchors (checked against the decompilation):
##   NPC.cs:1013-1040       Portraits/_Beach fallback in ChooseAppearance
##   Event.cs:2666-2689     changePortrait <actor> <suffix> (e.g. Winter)
##   Dialogue.cs:916-922    divorced + island attire turns $u into neutral
##   Dialogue.cs:1143-1152  %favorite / %band / %book
##   Farmer.cs:766, :2263   giftedItems dictionary
##   Farmer.cs:3176-3200    hasGiftTasteBeenRevealed / hasItemBeenGifted
##   ProfileMenu.cs:133-145 gift-log category tabs
##   ProfileMenu.cs:193-250 / :299-355  revealed items grouped by taste

import std/[strutils, tables, unittest]

import stardew_ps3/[save_xml]
import stardew_ps3/content/data
import stardew_ps3/render/slots
import stardew_ps3/sim/[dialogue, gifting, model]
import stardew_ps3/ui/[menu_data, pages_common, pages_social]

const
  SaveFixture = "<?xml version=\"1.0\" encoding=\"utf-8\"?>" &
    "<SaveGame><player><name>Lin</name><money>10</money>" &
    "<favoriteThing>Coffee</favoriteThing>" &
    "<giftedItems><item><key><string>Abigail</string></key><value><dictionary>" &
    "<item><key><string>18</string></key><value><int>4</int></value></item>" &
    "<item><key><string>346</string></key><value><int>0</int></value></item>" &
    "</dictionary></value></item></giftedItems></player>" &
    "<samBandName>The Alfalfas</samBandName>" &
    "<elliottBookName>Blue Tower</elliottBookName>" &
    "<dayOfMonth>1</dayOfMonth><currentSeason>spring</currentSeason>" &
    "<year>1</year></SaveGame>"

suite "wave14 portrait variants":
  test "island attire prefers the _Beach sheet and falls back to plain":
    # NPC.cs:1025-1037: only when the _Beach asset exists, else the base sheet.
    check portraitCandidates("Abigail", islandAttire = true) ==
      @["Abigail_Beach", "Abigail"]
    check portraitCandidates("Abigail") == @["Abigail"]

  test "an explicit event suffix wins and has no fallback":
    # Event.cs:2666-2689 loads Portraits/<name>_<suffix> directly.
    check portraitCandidates("Abigail", islandAttire = true,
                             overrideSuffix = "Winter") ==
      @["Abigail_Winter"]
    check portraitCandidates("Abigail", overrideSuffix = "Winter") ==
      @["Abigail_Winter"]

  test "empty name has no portrait candidate":
    check portraitCandidates("").len == 0

  test "festival portrait moves off the NPC atlas slot":
    # 13 is ShopPortraitSlot/FestivalNpcSlot; 14 is free during a festival.
    check dialoguePortraitSlot(festival = false, shopOpen = false) ==
      ShopPortraitSlot
    check dialoguePortraitSlot(festival = true, shopOpen = false) ==
      DialogueFestivalPortraitSlot
    check DialogueFestivalPortraitSlot != FestivalNpcSlot
    # A shop keeps 13 for its merchant; the dialogue stays text-only.
    check dialoguePortraitSlot(festival = false, shopOpen = true) == -1

  test "divorced speaker in island attire loses the upset face":
    # Dialogue.cs:916-922.
    check portraitEmotion("$u", islandAttire = true, divorced = true) ==
      "$neutral"
    check portraitEmotion("$u", islandAttire = true, divorced = false) == "$u"
    check portraitEmotion("$u", islandAttire = false, divorced = true) == "$u"
    check portraitEmotion("$h", islandAttire = true, divorced = true) == "$h"

suite "wave14 dialogue tokens":
  test "%band/%book/%favorite come from SaveGame/Farmer values":
    let ctx = DialogueContext(playerName: "Ana", favoriteThing: "Coffee",
                              samBandName: "The Alfalfas",
                              elliottBookName: "Blue Tower")
    check decorateLine("%favorite / %band / %book", ctx) ==
      "Coffee / The Alfalfas / Blue Tower"

  test "empty values leave the guarded tokens instead of inventing text":
    # %band/%book are only replaced when the value exists (sim/dialogue);
    # %favorite has no guard, matching Dialogue.cs:1143 replacing with "".
    let ctx = DialogueContext(playerName: "Ana")
    check decorateLine("%band %book", ctx) == "%band %book"
    check decorateLine("%favorite!", ctx) == "!"

  test "dwarvish conversion covers the full English table":
    # Dialogue.cs:1662-1795: mapped letters, +2 shift for the rest, the kept
    # punctuation set and the final nhu -> doo fix-up.
    check convertToDwarvish("abcde z") == "odtpu b"
    check convertToDwarvish("0 1 5 9") == "Q M X V"
    check convertToDwarvish("lhe") == "doo"

suite "wave14 save fields":
  test "root band/book and favoriteThing load from the save":
    let save = loadSaveXml(SaveFixture)
    check save.state.samBandName == "The Alfalfas"
    check save.state.elliottBookName == "Blue Tower"
    check save.state.farmer.favoriteThing == "Coffee"

  test "giftedItems loads the nested serializable dictionary":
    let save = loadSaveXml(SaveFixture)
    check save.state.farmer.giftedItems["Abigail"]["18"] == 4
    check save.state.farmer.giftedItems["Abigail"]["346"] == 0
    check save.state.hasItemBeenGifted("Abigail", "18")
    check not save.state.hasItemBeenGifted("Abigail", "346")
    # A zero count still means the taste was revealed (revealGiftTaste).
    check save.state.hasGiftTasteBeenRevealed("Abigail", "346")
    check not save.state.hasGiftTasteBeenRevealed("Abigail", "999")

  test "an untouched save round-trips byte-for-byte":
    check loadSaveXml(SaveFixture).toXml() == SaveFixture

  test "a recorded gift is written back and reloads":
    var save = loadSaveXml(SaveFixture)
    recordGiftGiven(save.state, "Abigail", "18")
    recordGiftGiven(save.state, "Abigail", "221")
    let written = save.toXml()
    check "<string>18</string></key><value><int>5</int>" in written
    check "<string>221</string></key><value><int>1</int>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.giftedItems["Abigail"]["18"] == 5
    check reloaded.state.farmer.giftedItems["Abigail"]["221"] == 1

  test "band/book and favoriteThing are edited in place":
    var save = loadSaveXml(SaveFixture)
    save.state.samBandName = "The New Band"
    save.state.elliottBookName = "Planet Yazzo"
    save.state.farmer.favoriteThing = "Tea"
    let written = save.toXml()
    check "<samBandName>The New Band</samBandName>" in written
    check "<elliottBookName>Planet Yazzo</elliottBookName>" in written
    check "<favoriteThing>Tea</favoriteThing>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.samBandName == "The New Band"
    check reloaded.state.elliottBookName == "Planet Yazzo"
    check reloaded.state.farmer.favoriteThing == "Tea"

suite "wave14 gift log":
  proc contentWithCorn(): ContentData =
    result = ContentData()
    result.objects["18"] = ObjectData(itemId: "18", name: "Corn",
                                      displayName: "Corn", category: -75,
                                      price: 50, edibility: 25)
    result.objects["221"] = ObjectData(itemId: "221", name: "Red Mushroom",
                                       displayName: "Red Mushroom",
                                       category: -81, price: 75,
                                       edibility: 12)
    result.giftTastes = emptyGiftTable()
    result.giftTastes.npcs["Abigail"] = GiftTastes(loves: @["18"],
                                                  likes: @["221"])

  test "revealed items fill every matching tab and the liked tab":
    var save = initGameSave()
    save.farmer.giftedItems["Abigail"] = {"18": 2, "221": 1}.toTable
    let log = buildGiftLog(save, contentWithCorn(), "Abigail")
    check log.len == 10
    # Tab 0 is Liked Gifts: loved and liked both belong.
    check log[0].items.len == 2
    # Tab 1 Fruits & Vegetables keeps the corn; tab 5 Foraged keeps mushroom.
    check log[1].items.len == 1
    check log[1].items[0].name == "Corn"
    check log[5].items.len == 1
    check log[5].items[0].name == "Red Mushroom"
    # Misc only takes what no other tab claimed.
    check log[9].items.len == 0

  test "unrevealed items are not listed":
    var save = initGameSave()
    let log = buildGiftLog(save, contentWithCorn(), "Abigail")
    for category in log:
      check category.items.len == 0

  test "a gated item with no category lands in Misc":
    var content = contentWithCorn()
    content.objects["74"] = ObjectData(itemId: "74", name: "Prismatic Shard",
                                       displayName: "Prismatic Shard",
                                       category: 0, price: 2000)
    var save = initGameSave()
    save.farmer.giftedItems["Abigail"] = {"74": 1}.toTable
    let log = buildGiftLog(save, content, "Abigail")
    check log[9].items.len == 1
    check log[9].items[0].name == "Prismatic Shard"

  test "the social page opens and closes the profile overlay":
    var state: SocialPageState
    let data = MenuData(social: @[
      SocialEntry(name: "Abigail", giftLog: @[
        GiftLogCategory(key: "liked", name: "Liked Gifts"),
        GiftLogCategory(key: "fish", name: "Fish")])])
    check state.handleSocial(GameMenuInput(confirm: true), data)
    check state.profileOpen
    check state.handleSocial(GameMenuInput(down: true), data)
    check state.profileCategory == 1
    check state.handleSocial(GameMenuInput(up: true), data)
    check state.profileCategory == 0
    check state.handleSocial(GameMenuInput(back: true), data)
    check not state.profileOpen
