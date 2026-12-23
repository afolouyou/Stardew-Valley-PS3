## Wave 18: terrain collision speed changes.
##
## Grass.doCollisionAction (Grass.cs:214-220) and HoeDirt.doCollisionAction
## (HoeDirt.cs:353-365) set Farmer.temporarySpeedBuff to -0.33 with the
## Book_Grass stat and -1 without it; HoeDirt only for a crop past phase 0.
## Farmer.Update resets it every movement (Farmer.cs:8543), so the world
## recomputes it from the tile the farmer stands on.

import std/[options, tables, unittest]

const Assets = "build/ps3/run/assets"

import stardew_ps3/content/[data, map]
import stardew_ps3/sim/[crops, model, terrain_features, types, world]

proc testWorld(): FarmWorld =
  var save = initGameSave()
  save.farmer.positionX = 5 * 64
  save.farmer.positionY = 5 * 64
  newFarmWorld(loadMap(Assets & "/maps/Farm.json"), save,
               default(ContentData), 1)

suite "wave18 terrain speed buff":
  test "tall grass slows to -1 without Book_Grass":
    var world = testWorld()
    world.state.farm.grasses.add GrassState(tileX: 5, tileY: 5)
    check world.terrainSpeedBuff() == -1.0

  test "Book_Grass softens grass and crop penalties to -0.33":
    var world = testWorld()
    world.state.farm.grasses.add GrassState(tileX: 5, tileY: 5)
    var save = world.state
    save.farmer.playerStats["Book_Grass"] = 1
    world.state = save
    check world.terrainSpeedBuff() == -0.33

  test "a grown crop on hoe dirt slows, an empty dirt does not":
    var world = testWorld()
    world.state.farm.terrain.add HoeDirtState(tileX: 5, tileY: 5)
    check world.terrainSpeedBuff() == 0.0
    var dirt = HoeDirtState(tileX: 5, tileY: 5, crop: some(CropState(currentPhase: 1)))
    world.state.farm.terrain[0] = dirt
    check world.terrainSpeedBuff() == -1.0

  test "the buff reaches the movement context":
    var world = testWorld()
    world.state.farm.grasses.add GrassState(tileX: 5, tileY: 5)
    check abs(world.movementContext().temporarySpeedBuff + 1.0) < 1e-6
    world.state.farmer.playerStats["Book_Grass"] = 1
    check abs(world.movementContext().temporarySpeedBuff + 0.33) < 1e-6
