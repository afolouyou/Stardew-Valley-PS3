## PS3 host entry points. The C shim owns RSX, pad and sysutil; everything
## below is the same save/content/simulation/renderer core used by the host
## tools, driven at an exact 1/60 s step by the C frame loop.

import std/[math, options, sets, strformat, strutils, tables]
from std/private/oscommon import fileExists
import stardew_ps3/fileio
import stardew_ps3/host/[clock, dialogue, locations, services, session]
import stardew_ps3/save_xml
import stardew_ps3/content/[actions, data, map, warps]
import stardew_ps3/content/machines as machine_content
import stardew_ps3/render/[craft_view, dialogue_view, fishing_view, font,
                          hud_view, intro_view, menu_draw, menu_view, scene,
                          shipping_view, shop_view, slots, texture, title_view,
                          uv]
import bones_rhi
import stardew_ps3/sim/[calendar, collision, crafting, festival, items, machines, model, music_director, npc_facade, resources, rng, shop, weather, world]
from stardew_ps3/sim/movement import warpLookahead
import stardew_ps3/platform/ps3
import stardew_ps3/platform/services as platform_services
import stardew_ps3/platform/audio
import stardew_ps3/ui/[dialogue, game_menu, intro, machine_adapter, machine_ui,
                      shipping_summary, shop_helpers, shop_page, shop_session,
                      sleep_prompt, title, ui_scale, ux_hints, ux_machine]

type
  ShopMenuMode = enum
    shopBrowse   ## scrolling the stock list, choosing quantity
    shopSell     ## scrolling the player's inventory to sell

const
  MaxCommands = RhiMaxCommands   ## Owned by bones_rhi (RhiMaxCommands).




var gSession = newSession()

proc sdvError*(): cstring {.exportc: "sdv_error", cdecl.} =
  gSession.error.cstring

proc sdvErrorStage*(): cint {.exportc: "sdv_error_stage", cdecl.} =
  cint(gSession.errorStage)

proc sdvMusicRefresh*() {.exportc: "sdv_music_refresh", cdecl.} =
  if not gSession.world.isNil:
    gSession.refreshMusic()

proc sdvAudioBoot*(root: cstring): cint {.exportc: "sdv_audio_boot", cdecl.} =
  ## Called by platform/ps3/main.c once the runtime asset root is known. Starts
  ## bones_audio and registers the cue table generated from the manifest.
  ## Returns 1 on success; the game keeps running silently otherwise.
  if audioBoot($root): 1 else: 0

proc sdvCueSelect*(): cint {.exportc: "sdv_cue_select", cdecl.} =
  ## The C volume chord needs the select cue id without duplicating the Sfx
  ## enum in main.c.
  cint(audioCueIndex(sfxSelect))

proc sdvIntroActive*(): cint {.exportc: "sdv_intro_active", cdecl.} =
  ## Lets the pad shim keep L2+Cross for the splash poke instead of treating
  ## it as the audio volume chord.
  (if gSession.introActive: 1 else: 0)

const
  ## Vanilla walk animations advance every 200 ms scaled by intervalModifier
  ## (FarmerSprite.cs:1183-1211, Farmer.cs:8551). At run speed the modifier
  ## lands near 165 ms, i.e. ten 60 Hz ticks.
  ## The four-phase sprite cycle interleaves steps with the neutral frame.

proc resolveInstallRoot(): string =
  if pathExists(AppHomeRoot & "/assets/data/shops.json"):
    return AppHomeRoot
  if pathExists(InstalledRoot & "/assets/data/shops.json"):
    return InstalledRoot
  AppHomeRoot

proc sdvInit*(width, height: cint): cint {.exportc: "sdv_init", cdecl.} =
  try:
    installPs3PlatformServices()
    platformLog("sdv_init begin")
    gSession.installRoot = resolveInstallRoot()
    gSession.assetRoot = gSession.installRoot & "/assets"
    locations.AssetRoot = gSession.assetRoot
    gSession.savePath = gSession.installRoot & "/save.xml"
    gSession.defaultSavePath = gSession.installRoot & "/save_default.xml"
    setPs3Paths(gSession.assetRoot, gSession.savePath)
    platformLog(("install root: " & gSession.installRoot).cstring)
    textureFailureHook = proc(path, reason: string) =
      platformLog(("tex fail: " & path & " " & reason).cstring)
    fontLogHook = proc(message: string) =
      platformLog(("[font] " & message).cstring)
    gSession.installLocationHooks()
    gSession.installHostCallbacks()
    if width > 0 and height > 0:
      gSession.screenWidth = int(width)
      gSession.screenHeight = int(height)
      # The UI is authored at 720p; 1080-line modes draw it at 150%. One call
      # sets the scale every ui_* coordinate goes through (ui/ui_scale.nim).
      setUiScaleForScreenHeight(gSession.screenHeight)
    if gSession.initSession():
      return 1
    return 0
  except CatchableError as error:
    gSession.error = "init: " & error.msg
    gSession.errorStage = 3
    return 0
  except Defect as error:
    ## OutOfMemoryDefect/IndexDefect abort the process when uncaught, which is
    ## exactly a black screen with no colour on hardware. Catch it so main.c
    ## can paint the stage instead.
    gSession.error = "defect: " & error.msg
    gSession.errorStage = 4
    return 0

proc sdvTick*(up, down, left, right, use, useHeld, prevSlot, nextSlot,
              saveIt, advanceDay, warp, openCraft, menu, craftTab, secondary,
              audioModifier: cint)
    {.exportc: "sdv_tick", cdecl.} =
  if gSession.world.isNil:
    return
  if gSession.introActive:
    # The splash runs on the fixed step; Cross or Start ends it early
    # (TitleMenu.cs skip is a mouse click in vanilla, pad skip is a port
    # addition). L2+Cross pokes the logo instead (the vanilla easter egg).
    # The press is consumed here and never reaches the world.
    if use != 0:
      if audioModifier != 0:
        # Easter egg (TitleMenu.cs:912-945): L2+Cross pokes the logo instead of
        # skipping. The roll picks Duck, fishSlap or the 2% special.
        if not gSession.introRngReady:
          gSession.introRngReady = true
          gSession.introRng = initCompatRandom(int32(gSession.intro.elapsedMs * 7919 + 0x5D5A1))
        case gSession.intro.introPoke(gSession.introRng.nextDouble())
        of ipDuck:
          gSession.playSfx(sfxDuck)
        of ipFishSlap:
          gSession.playSfx(sfxFishSlap)
        of ipSpecial:
          gSession.playSfx(sfxMossCut)
        of ipNone:
          discard
      else:
        introSkip(gSession.intro)
    elif menu != 0:
      introSkip(gSession.intro)
    introStep(gSession.intro, int(FixedStepSeconds * 1000.0))
    # The logo ticks at 1.0/2.5/3.0 s; a skipped splash plays none of them.
    if gSession.intro.skipped:
      gSession.introClickIdx = 3
    while gSession.introClickIdx < 3 and
        gSession.intro.elapsedMs >= [1000, 2500, 3000][gSession.introClickIdx]:
      gSession.playSfx(sfxMouseClick)
      inc gSession.introClickIdx
    if introDone(gSession.intro):
      gSession.introActive = false
      platformLog("intro finished")
      if gSession.introBound:
        # Release the CPU-side atlas; the RSX slot stays allocated but is not
        # referenced by anything after this point.
        gView.bank[IntroSlot] = default(Texture)
        gSession.introBound = false
      # The title is the next screen; load its sheets now that the splash is
      # done and hand it the pad.
      if gSession.bindTitleAtlases():
        gSession.titleBound = true
        platformLog("title atlases bound")
      gSession.title.openTitle()
      gSession.titleActive = true
      gSession.titleMusicSwapped = false
      gSession.titleShownButtons = 0
      gSession.titleAmbient()
      platformLog("title screen")
    return
  inc gSession.tickCount
  if gSession.tickCount in [60, 120, 180, 240, 300, 360, 420, 480, 540, 600, 1200]:
    platformLog(("tick " & $gSession.tickCount).cstring)
  if not gSession.loggedFirstWorldTick:
    gSession.loggedFirstWorldTick = true
    platformLog("first world tick")
  if audioModifier != 0:
    gSession.volumeHudTicks = 180
    return
  if gFadeDirection != 0:
    advanceFade(gSession.world)
    return
  if warp != 0:
    switchLocation(gSession.world)
    advanceClockAndTickNpcs()
    return
  gSession.world.fishingLocation = gSession.fishingLocationName()
  gSession.world.timeOfDay = gClock.timeOfDay
  gSession.tick(up != 0, down != 0, left != 0, right != 0, use != 0, useHeld != 0,
       prevSlot != 0, nextSlot != 0, saveIt != 0, advanceDay != 0,
       openCraft != 0, menu != 0, craftTab != 0, secondary != 0)
  advanceClockAndTickNpcs()
  gSession.driveMusic()

proc sdvExitRequested*(): cint {.exportc: "sdv_exit_requested", cdecl.} =
  ## Polled by platform/ps3/main.c. The GameMenu's Exit tab sets this after a
  ## confirmation; Start no longer quits directly.
  (if gSession.exitRequested: 1 else: 0)

proc sdvFrame*(commands: ptr RhiCmd, maxCommands: cint): cint
    {.exportc: "sdv_frame", cdecl.} =
  ## ABI adapter: the frame is built by the shared session.
  gSession.drawFrame(commands, maxCommands)

proc sdvShutdown*() {.exportc: "sdv_shutdown", cdecl.} =
  platformLog("shutdown requested")
  # Kill switch for gates (same pattern as sdv-noaudio): a file at
  # /dev_hdd0/tmp/sdv-nosave keeps the runtime from overwriting the packaged
  # baseline save with the test session.
  if fileExists("/dev_hdd0/tmp/sdv-nosave"):
    platformLog("save skipped by sdv-nosave")
  else:
    gSession.saveNow()
  gView = default(FarmView)
  gSession.world = nil
  gSession.saveDocument = nil
