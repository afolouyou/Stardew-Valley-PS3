## Taste data shared by the content loader and the gift rules.
##
## Leaf module on purpose: content/data.nim loads Data/NPCGiftTastes into these
## types, and sim/gifting consumes them. If the types lived in gifting, data
## would import gifting -> model -> crops -> items -> data (a cycle); here they
## only need std/tables.

import std/tables

type
  GiftTastes* = object
    ## One set of taste lists. Tokens are item ids ("66"), category numbers
    ## ("-5") or context tags ("book_item", "category_trinket"), exactly like
    ## the groups of Data/NPCGiftTastes (DataLoader.cs:399-405).
    loves*, likes*, dislikes*, hates*, neutral*: seq[string]

  GiftTable* = object
    ## Data/NPCGiftTastes: the per-NPC lists plus the five Universal_* lists.
    npcs*: Table[string, GiftTastes]
    universal*: GiftTastes

proc emptyGiftTable*(): GiftTable =
  GiftTable(npcs: initTable[string, GiftTastes]())

proc tastesFor*(table: GiftTable, npcName: string): GiftTastes =
  ## One NPC's lists, or empty lists (everything neutral) when absent.
  if table.npcs.hasKey(npcName): table.npcs[npcName] else: GiftTastes()
