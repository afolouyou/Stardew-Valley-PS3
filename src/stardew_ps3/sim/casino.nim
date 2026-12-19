## Casino wallet rules, kept pure so the host and the tests share them.
##
## Vanilla anchors (Stardew Valley 1.6.15):
##   GameLocation.cs:9929-9975  Club tile actions (Slots, shop, Calico Jack)
##   GameLocation.cs:12267-12278 BuyQiCoins: 100 club coins for 1000g
##   GameLocation.cs:12461-12498 Calico Jack stakes and the 10-coin starter
##
## Club coins (a.k.a. Qi coins) live on Farmer.clubCoins and are persisted by
## the existing <clubCoins> XML node (Farmer.cs:619). This module never touches
## the save; it only answers "can this purchase/table run" and applies it to
## plain integers.

const
  ClubCoinPackCoins* = 100   ## GameLocation.cs:12272
  ClubCoinPackPrice* = 1000  ## GameLocation.cs:12268
  StarterCoinCount* = 10    ## GameLocation.cs:12492
  StarterCoinPrice* = 1000  ## GameLocation.cs:12489
  CalicoNormalStake* = 100   ## CalicoJack.cs default bet
  CalicoHighStake* = 1000    ## CalicoJack.cs high-stakes bet

proc calicoStake*(highStakes: bool): int =
  if highStakes: CalicoHighStake else: CalicoNormalStake

proc canPlayCalico*(clubCoins: int; highStakes: bool): bool =
  ## GameLocation.cs:12469 (>= 1000) and :12479 (>= 100).
  clubCoins >= calicoStake(highStakes)

proc canSpinSlots*(clubCoins, bet: int): bool =
  ## Slots.cs:240/:252 only enable the 10 and 100 spin buttons when the wallet
  ## covers them.
  bet > 0 and clubCoins >= bet

proc buyClubCoins*(money: var int64; clubCoins: var int;
                   coins = ClubCoinPackCoins; price = ClubCoinPackPrice): bool =
  ## Shared body of BuyQiCoins_Yes (GameLocation.cs:12267-12278) and
  ## BuyClubCoins_Yes (:12488-12498). Charges only when the player can pay.
  if money < int64(price):
    return false
  money -= int64(price)
  clubCoins += coins
  true

proc clubCoinLine*(clubCoins: int): string =
  ## The QiCoins tile's balance line (GameLocation.cs:9955-9959) and the
  ## Club drawOverlays wallet (Club.cs:40-46).
  $clubCoins & " Qi coins"
