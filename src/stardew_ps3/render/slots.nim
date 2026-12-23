## Texture-bank slot map for the 15-slot bank (docs/RHI_CONTRACT.md §1).
##
## One owner per name: every consumer imports this module instead of keeping
## its own literal. The numbers are ABI-ish: the RSX backend encodes them as
## `slot + 1` in a command word and the Vulkan backend indexes a 15-entry
## descriptor array, so changing a value here changes what every backend binds.
##
## Ownership (who binds the slot, and when):
##
##   slot  name(s)                    owner / lifetime
##   ----  -------------------------  ---------------------------------------
##   0     SceneSlot, PlayerSlot      contract base; scene binds the farmer atlas
##   1     UiSlot, CropSlot           contract UI slot; scene binds crops on farm
##   6     DirtSlot                   scene, farm textures only
##   7     FurnitureSlot              scene, indoor only
##         BuildingSlot               scene, farm outdoor only
##         NpcSlot                    scene, non-farm outdoor only
##         MonsterSlot                mine_view, generated mine floor only
##   8     ObjectsSlot                scene, springobjects item icons
##   9     CursorsSlot                scene, every location (HUD + menus)
##   10    CraftablesSlot             scene, farm textures only
##   11    FontSlot                   font pipeline (Fonts_UiFont)
##   12    CloudsSlot                 title screen only
##         ChairTilesSlot             seat overlay while a farmer sits
##   13    TitleSlot                  title screen only (TitleButtons)
##   14    IntroSlot                  splash (TitleButtons crop); festival
##         DialogueFestivalPortraitSlot  dialogue portrait while box is open
##
## Slot 7 is shared by three mutually exclusive roles: a farm indoor map has
## furniture, a farm outdoor map has buildings, and a non-farm outdoor map has
## NPCs. No location needs two of them at once.

const
  ## Contract base slots (docs/RHI_CONTRACT.md §1).
  SceneSlot* = 0       ## Default slot of a command that carries none.
  UiSlot* = 1          ## Legacy UI texture slot.

  ## World atlases, bound by render/scene.
  PlayerSlot* = 0      ## Characters/Farmer appearance atlas.
  CropSlot* = 1        ## TileSheets/crops.
  DirtSlot* = 6        ## TerrainFeatures/hoeDirt.
  FurnitureSlot* = 7   ## TileSheets/furniture (indoor).
  BuildingSlot* = 7    ## Buildings/farm_atlas (farm outdoor).
  NpcSlot* = 7         ## Characters_NPCs_atlas (non-farm outdoor).
  MonsterSlot* = 7     ## Monsters_atlas while a generated mine floor is live.
                       ## Mutually exclusive with NpcSlot: the mine floor has no
                       ## NPCs, and useLocation rebinds the bank on every map
                       ## switch, so the NPC atlas is restored on exit.
  ## Movie theater overlays (wave 12). The theater interiors only claim map
  ## sheets at 1..2, so 3 and 4 are free there; both are released with the map
  ## bank on the next warp (RHI_CONTRACT §8.3 R5).
  ConcessionsSlot* = 3 ## LooseSprites/Concessions in the theater lobby.
  MoviesSlot* = 4     ## LooseSprites/Movies: posters (lobby) and screen frames
                       ## (auditorium), MovieTheater.cs:672-690.
  ObjectsSlot* = 8     ## Maps/itemIcons: springobjects, tools, weapons and the
                       ## appended tree/grass/bush sheets (docs/TERRAIN_ART.md).
                       ## Terrain art shares this slot because no world slot is
                       ## free on the Farm and 12..14 are the overlay pool.
  CursorsSlot* = 9     ## LooseSprites/Cursors: HUD, menus and the 1.6 strip.
  CraftablesSlot* = 10 ## TileSheets/craftables.

  ## UI and title atlases.
  FontSlot* = 11       ## Fonts_UiFont: both SPRITEFONT faces on one sheet.
  CloudsSlot* = 12     ## Minigames/Clouds (title).
  TitleSlot* = 13      ## Minigames/TitleButtons (title).
  ShopPortraitSlot* = 13 ## Portraits/<merchant>, while a shop is open.
                        ## Same number as TitleSlot on purpose: the title and
                        ## the shop never draw together, so the world keeps one
                        ## free slot for whichever is on screen. Bind it only
                        ## while the shop owns the screen and clear it when the
                        ## shop closes, so the title never inherits stale art.
  IntroSlot* = 14      ## Minigames/TitleButtons (splash).
  SocialPortraitSlot* = 14
                       ## Portraits strip for the Social page while the
                       ## GameMenu is open. Shares IntroSlot /
                       ## DialogueFestivalPortraitSlot: the splash is long over
                       ## and a dialogue box cannot be open while the GameMenu
                       ## owns the pad, so the overlay pool has one owner at a
                       ## time (RHI_CONTRACT §8.3 R2). Cleared on page leave.
  MenuChromeSlot* = 12 ## Maps/MenuTiles 9-slice while a menu is open. Shares
                        ## 12 with CloudsSlot on purpose: the overlay pool
                        ## (RHI_CONTRACT §8.3 R2) has one owner per slot at a
                        ## time, released on close (R5).
  ChairTilesSlot* = 12 ## TileSheets/ChairTiles for the occupied-seat overlay
                        ## (MapSeat.Draw, MapSeat.cs:271-309). Borrows the same
                        ## overlay slot only while a farmer is seated and every
                        ## other owner is idle; render/seat_view.planSeatOverlaySlot
                        ## decides, and the binding is released on stand-up. The
                        ## overlay is part of the world depth sort, so it is
                        ## bound before the scene is built, not after.
  BuffIconsSlot* = 12  ## TileSheets/BuffsIcons for the active-buff HUD. Borrows
                        ## the same overlay slot only while every other owner
                        ## is idle (menu, shop, festival, title, rain, cinema);
                        ## render/buff_view.planBuffIconSlot decides and the
                        ## HUD falls back to text otherwise.
  FestivalNpcSlot* = 13 ## NPC atlas while a festival map is active. The
                        ## festival map needs eight map sheets at slots 1..8,
                        ## so the usual NpcSlot (7) and ObjectsSlot (8) are
                        ## taken; 13 is free in the world (title/shop/fishing
                        ## overlays never draw during a festival).
  DialogueFestivalPortraitSlot* = 14
                       ## Portraits/<speaker> while a dialogue box is open on a
                       ## festival map. FestivalNpcSlot (13) holds the NPC
                       ## atlas there and must not be stolen, so the portrait
                       ## takes IntroSlot instead: the splash is over by the
                       ## time a festival runs, and the cutscene slot reuses it
                       ## only while an event owns the screen (a dialogue box
                       ## is released before an event starts, session
                       ## releaseDialoguePortrait). Cleared when the box closes.
  BobbersSlot* = 13    ## TileSheets/bobbers (39 styles, 16x32) - RESERVED for
                        ## the fishing view once tools/assetdump emits it
                        ## (requested from Arq C). Unused today: the bobber is
                        ## a procedural placeholder. Shares 13 with TitleSlot
                        ## and ShopPortraitSlot because the title, the shop and
                        ## the fishing minigame never draw together.

proc dialoguePortraitSlot*(festival, shopOpen: bool): int =
  ## Slot the open dialogue box may use for its speaker portrait, or -1 when
  ## it must stay text-only. A shop owns 13 for its merchant portrait, so the
  ## dialogue never steals it; a festival owns 13 for the NPC atlas, so the
  ## portrait moves to 14 (DialogueFestivalPortraitSlot). Pure so the policy
  ## is pinned by host tests without constructing a Session.
  if shopOpen: -1
  elif festival: DialogueFestivalPortraitSlot
  else: ShopPortraitSlot

proc eventSpriteSlot*(cutsceneOpen, festival, menuOpen, rainPass,
                      buffIcons: bool, dialoguePortraitSlot: int): int =
  ## Texture slot for the event TemporaryAnimatedSprite sheet
  ## (TileSheets/animations), or -1 when every overlay-pool slot is busy.
  ##
  ## The three candidates are the overlay pool's slots 14, 13, 12:
  ##   14 - cutscene art (CutsceneSlotA) or the festival dialogue portrait;
  ##   13 - the festival NPC atlas, or a shop/dialogue portrait;
  ##   12 - menu chrome, the rain wash, or buff icons.
  ## Pure so the rebind policy is testable without a Session. The caller must
  ## bind only while an event is active and stop using the slot at event end.
  if not cutsceneOpen and dialoguePortraitSlot != DialogueFestivalPortraitSlot:
    return DialogueFestivalPortraitSlot
  if not festival and dialoguePortraitSlot != ShopPortraitSlot:
    return ShopPortraitSlot
  if not (menuOpen or rainPass or buffIcons):
    return MenuChromeSlot
  -1
