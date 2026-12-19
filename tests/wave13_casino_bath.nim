## Wave 13 lane CASINO-BATH: the Club and BathHouse gameplay rules.
##
## Host-only and asset-free: the map-backed flows are exercised through the
## pure parsers/rules, not through staged map files.

import std/[unittest]
import stardew_ps3/content/actions
import stardew_ps3/content/map
import stardew_ps3/sim/[bathhouse, casino, collision]

const swimMapJson = """{
  "format": "sdv-map-1",
  "width": 3,
  "height": 1,
  "tileWidth": 64,
  "tileHeight": 64,
  "properties": {},
  "tileSheets": [
    {"id": "sheet", "image": "test", "sheetWidth": 1, "sheetHeight": 1,
     "tileWidth": 16, "tileHeight": 16, "tileCount": 2,
     "tileProperties": {"1": {"Water": "T"}}}
  ],
  "layers": [
    {"id": "Back", "width": 3, "height": 1, "properties": {},
     "tiles": [0,2,0]}
  ]
}"""

suite "wave13 club actions":
  test "Club Buildings actions parse to their own kinds":
    check parseMapAction("ClubSlots").kind == mapActionClubSlots
    check parseMapAction("ClubShop").kind == mapActionClubShop
    check parseMapAction("BuyQiCoins").kind == mapActionBuyQiCoins
    check parseMapAction("QiCoins").kind == mapActionQiCoins
    check parseMapAction("ClubSeller").kind == mapActionClubSeller
    check parseMapAction("ClubComputer").kind == mapActionClubComputer
    check parseMapAction("FarmerFile").kind == mapActionClubComputer
    let normal = parseMapAction("ClubCards")
    check normal.kind == mapActionClubCards
    check normal.targetName.len == 0
    let high = parseMapAction("ClubCards 1000")
    check high.kind == mapActionClubCards
    check high.targetName == "1000"
    check parseMapAction("BlackJack").kind == mapActionClubCards

  test "Message keeps the quoted key without the quotes":
    let message = parseMapAction("Message \"Club.1\"")
    check message.kind == mapActionMessage
    check message.targetName == "Club.1"
    check parseMapAction("Message \"BathHouse_MensLocker.2\"").targetName ==
      "BathHouse_MensLocker.2"

  test "wave-12 action ordinals did not move":
    # Appending the wave-13 kinds must never renumber the old ones.
    check ord(mapActionWarp) < ord(mapActionClubSlots)
    check ord(mapActionMasteryRoom) < ord(mapActionClubSlots)

suite "wave13 bath house touch actions":
  test "pool and locker TouchActions parse":
    check parseTouchAction("PoolEntrance").kind == mapActionPoolEntrance
    check parseTouchAction("ChangeIntoSwimsuit").kind ==
      mapActionChangeIntoSwimsuit
    check parseTouchAction("ChangeOutOfSwimsuit").kind ==
      mapActionChangeOutOfSwimsuit
    check parseTouchAction("MensLocker").kind == mapActionMensLocker
    check parseTouchAction("WomensLocker").kind == mapActionWomensLocker

  test "swimming toggles and seeds the 800 ms timer":
    var swimming = false
    var timer = 0
    check toggleSwimming(swimming, timer)
    check swimming
    check timer == 800
    check not toggleSwimming(swimming, timer)
    check not swimming
    check timer == 800

  test "idle swimming recovers one stamina and one health per 100 ms":
    var stamina = 10
    var health = 50
    var maxStamina = 270
    var maxHealth = 100
    var timer = 5
    let first = tickSwimming(stamina, health, maxStamina, maxHealth, timer, false, 16)
    check first.staminaGain == 1
    check first.healthGain == 1
    check stamina == 11
    check health == 51
    check timer == 100
    # The next 16 ms tick is inside the 100 ms window: no recovery.
    let second = tickSwimming(stamina, health, maxStamina, maxHealth, timer, false, 16)
    check second.staminaGain == 0
    check stamina == 11

  test "moving resets the timer and never recovers":
    var stamina = 10
    var health = 50
    var maxStamina = 270
    var maxHealth = 100
    var timer = -1
    let gains = tickSwimming(stamina, health, maxStamina, maxHealth, timer, true, 16)
    check gains.staminaGain == 0
    check gains.healthGain == 0
    check stamina == 10
    check health == 50
    check timer == 800

  test "recovery clamps at the maxima":
    var stamina = 270
    var health = 100
    var maxStamina = 270
    var maxHealth = 100
    var timer = -1
    let gains = tickSwimming(stamina, health, maxStamina, maxHealth, timer, false, 16)
    check gains.staminaGain == 0
    check gains.healthGain == 0
    check stamina == 270
    check health == 100

  test "swimming makes pool water passable, walking does not":
    let map = loadMapFromString(swimMapJson)
    check map.hasTileProperty("Back", 1, 0, "Water")
    check not map.isTilePassable(1, 0)
    check map.isTilePassable(1, 0, swimming = true)
    check map.isTilePassable(0, 0, swimming = true)

suite "wave13 casino wallet":
  test "100 Qi coins cost 1000g":
    var money = 1500'i64
    var coins = 0
    check buyClubCoins(money, coins)
    check money == 500
    check coins == 100
    check not buyClubCoins(money, coins)
    check money == 500
    check coins == 100

  test "the starter pack is 10 coins for 1000g":
    var money = 1000'i64
    var coins = 0
    check buyClubCoins(money, coins, StarterCoinCount, StarterCoinPrice)
    check money == 0
    check coins == 10

  test "Calico Jack gates on the table's stake":
    check not canPlayCalico(99, false)
    check canPlayCalico(100, false)
    check not canPlayCalico(999, true)
    check canPlayCalico(1000, true)
    check calicoStake(false) == 100
    check calicoStake(true) == 1000

  test "slot spin buttons need their bet in the wallet":
    check not canSpinSlots(9, 10)
    check canSpinSlots(10, 10)
    check not canSpinSlots(99, 100)
    check canSpinSlots(100, 100)
    check not canSpinSlots(1000, 0)

  test "the wallet line is the raw Qi coin count":
    check clubCoinLine(0) == "0 Qi coins"
    check clubCoinLine(137) == "137 Qi coins"
