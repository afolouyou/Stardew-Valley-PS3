## Which screen owns the pad and whether the world clock advances.
##
## Vanilla pauses the clock whenever any ClickableMenu is open:
## `shouldTimePass` returns false for `activeClickableMenu != null`
## (Game1.cs:9293-9297). The intro is a pre-game screen with no world clock,
## so it owns the pad but does not participate in time pausing.

type
  ModalKind* = enum
    modalNone
    modalIntro          ## ConcernedApe/boot splash (pre-game)
    modalGameMenu       ## Start/Circle GameMenu (inventory and tabs)
    modalShop           ## ShopMenu
    modalCraft          ## Legacy crafting overlay until it moves into the tab
    modalDialogue       ## DialogueBox
    modalSleep          ## Sleep confirmation
    modalShipping       ## End-of-day shipping summary
    modalMachineConfirm ## Machine load/collect confirmation

proc isModal*(kind: ModalKind): bool =
  kind != modalNone

proc ownsPad*(kind: ModalKind): bool =
  ## Every modal routes input exclusively; the world below never sees the pad.
  kind != modalNone

proc isPreGame*(kind: ModalKind): bool =
  kind == modalIntro

proc pausesTime*(kind: ModalKind): bool =
  ## Mirrors Game1.shouldTimePass for the port's modal set. The intro is
  ## excluded because it runs before gameplay exists.
  kind in {modalGameMenu, modalShop, modalCraft, modalDialogue,
           modalSleep, modalShipping, modalMachineConfirm}
