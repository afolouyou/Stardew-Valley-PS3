## Chair overlay drawn while a farmer sits, port of MapSeat.Draw
## (MapSeat.cs:271-309).
##
## Vanilla draws the seat a second time as an overlay once it is occupied: the
## back/arm rest goes over the sitting farmer instead of behind them. The
## geometry is pure, so it lives here and is unit-tested without a Session;
## scene.nim only turns a SeatOverlay into a depth-sorted quad.
##
## Slot policy (RHI_CONTRACT §8.3): the overlay borrows one of the overlay-pool
## slots only while it is actually needed. planSeatOverlaySlot returns -1 as
## soon as any other owner of the pool is active, so the texture is bound for
## the seated frames and released when the farmer stands up.

import std/strutils
import ../sim/map_seat
import ./slots

const
  SeatOverlayScale* = 4
    ## MapSeat.Draw draws the 16 px source rect at 4x (MapSeat.cs:305).
  SeatOverlaySlot* = ChairTilesSlot
    ## Preferred overlay-pool slot. See slots.nim for the ownership table.

type
  SeatOverlay* = object
    ## One occupied seat's overlay quad, precomputed from MapSeat.Draw.
    draw*: bool
    slot*: int
    tileX*, tileY*: int
    sizeX*, sizeY*: int
    num*: float32
      ## Vanilla's `num`: MapSeat.customDrawValues.Z or 1 for highback chairs
      ## and ccdesks (MapSeat.cs:286-294).
    worldX*, worldY*: int
      ## GlobalToLocal position before the camera: (tileX*64, (tileY-num)*64).
    layerDepth*: float64
      ## ((tileY + sizeY) + 0.1) * 64 / 10000 (MapSeat.cs:296).
    srcX*, srcY*, srcW*, srcH*: int
    textureFile*: string
      ## MapSeat.textureFile; empty means TileSheets/ChairTiles.

proc seatOverlayNum*(seat: MapSeat): float32 =
  ## The `num` local of MapSeat.Draw (MapSeat.cs:286-294). customDrawValues
  ## wins when GetSeatPositions set it; otherwise only highback chairs and the
  ## community-center desk shift the source up by one tile.
  if seat.hasCustom:
    seat.customZ
  elif seat.seatType.startsWith("highback_chair") or
       seat.seatType.startsWith("ccdesk"):
    1.0'f32
  else:
    0.0'f32

proc seatOverlaySource*(seat: MapSeat, seasonIndex: int):
    tuple[x, y, w, h: int] =
  ## The source Rectangle of MapSeat.Draw (MapSeat.cs:297-304):
  ## (drawX*16, (drawY-num)*16, sizeX*16, (sizeY+num)*16), then the seasonal
  ## column offset `width * GetSeasonIndex()`.
  let num = seatOverlayNum(seat)
  result.x = seat.drawX * 16
  result.y = int(float32(seat.drawY) - num) * 16
  result.w = seat.sizeX * 16
  result.h = int(float32(seat.sizeY) + num) * 16
  if seat.seasonal:
    result.x += result.w * seasonIndex

proc seatOverlayLayerDepth*(seat: MapSeat): float64 =
  ## MapSeat.cs:296: ((tileY + sizeY) + 0.1) * 64 / 10000.
  (float64(seat.tileY + seat.sizeY) + 0.1) * 64.0 / 10000.0

proc seatOverlayUsesChairSheet*(seat: MapSeat): bool =
  ## The overlay slot holds one atlas. TileSheets/ChairTiles (mapChairTexture)
  ## covers every dumped seat; a seat naming another textureFile would need its
  ## own binding, so it is skipped rather than drawn with the wrong art.
  seat.textureFile.len == 0 or
    seat.textureFile.endsWith("ChairTiles")

proc buildSeatOverlay*(seat: MapSeat, seasonIndex, slot: int): SeatOverlay =
  ## MapSeat.Draw's guarded branch (MapSeat.cs:284): only when
  ## drawTilePosition.X >= 0 and HasSittingFarmers().
  result.slot = slot
  result.textureFile = seat.textureFile
  result.tileX = seat.tileX
  result.tileY = seat.tileY
  result.sizeX = seat.sizeX
  result.sizeY = seat.sizeY
  if seat.drawX < 0 or not seat.hasSittingFarmers():
    return
  let num = seatOverlayNum(seat)
  result.draw = true
  result.num = num
  result.worldX = int(float32(seat.tileX) * 64.0'f32)
  result.worldY = int((float32(seat.tileY) - num) * 64.0'f32)
  result.layerDepth = seatOverlayLayerDepth(seat)
  let source = seatOverlaySource(seat, seasonIndex)
  result.srcX = source.x
  result.srcY = source.y
  result.srcW = source.w
  result.srcH = source.h

proc seatOverlayInBounds*(overlay: SeatOverlay, sheetWidth,
                          sheetHeight: int): bool =
  ## Rejects a source rect that would sample outside the bound atlas (a
  ## seasonal seat on a sheet with fewer seasons, or a negative drawY). The
  ## renderer never emits an out-of-bounds quad.
  if not overlay.draw:
    return false
  overlay.srcX >= 0 and overlay.srcY >= 0 and
    overlay.srcW > 0 and overlay.srcH > 0 and
    overlay.srcX + overlay.srcW <= sheetWidth and
    overlay.srcY + overlay.srcH <= sheetHeight

proc planSeatOverlaySlot*(seatedFarmer, menuOpen, shopOpen, festival,
                          titleScreen, rainPass, buffIcons, cinemaOpen,
                          eventOpen, dialogueOpen: bool,
                          slot = SeatOverlaySlot): int =
  ## One owner per overlay slot (RHI_CONTRACT §8.3 R2). The seat overlay is a
  ## world-scene decoration, so it yields to every other pool owner and only
  ## borrows the slot while a farmer is seated and nothing else needs it.
  ## Returns -1 when the overlay must not bind this frame.
  if not seatedFarmer:
    return -1
  if menuOpen or shopOpen or festival or titleScreen or rainPass or
     buffIcons or cinemaOpen or eventOpen or dialogueOpen:
    return -1
  slot
