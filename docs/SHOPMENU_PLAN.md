# Plano — ShopMenu 1.6.15 (Fase 4)

**Status: plano aprovado; 4a-1 e 4a-2 implementados, sem hook.** `ui/shop_page`
e `render/menu_layout` + `render/menu_draw` já existem e têm testes host
(commits `3dbf09e` e `c16619d`). Falta apenas o hook no `ps3_main`, que é da UX A
e continua bloqueado até o GameMenu validar. Buyback, moeda e trade são 4b.

Fontes:

- deltas funcionais e de layout fornecidos pela Catadora B (referência
  `ShopMenu.cs` 1.6.15). O dump deste container **não inclui `Menus/`**, então
  nada disso pôde ser reverificado aqui; os pontos marcados **(confirmar)** são
  perguntas abertas para a Catadora;
- código atual do port: `src/ps3_main.nim` (`drawShopMenu`,
  `tickShopInput`, `buySelected`, `sellSelectedSlot`), `sim/shop.nim`,
  `content/data.nim`, `ui/shop_helpers.nim`, `ui/inventory.nim`;
- anchors vanilla já presentes no port (`Game1.cs`, `IClickableMenu.cs`,
  `ShopMenu.cs` citado nos comentários existentes).

## 0. Supera o plano anterior de footers

O plano de migração de footers em `docs/UX_AUDIT.md` §10.1/§10.2 assume rodapé
de texto no painel. O layout 1.6 **não tem rodapé**. Depois do OK, §10.1 (loja)
e §10.2 (crafting overlay) precisam ser reescritos: o catálogo continua valendo
para GameMenu, sono, shipping, diálogo e volume, e as dicas de loja passam a
viver no tooltip (L1 ×5, R1 ×25) em vez de um rodapé.

## 1. Deltas contra o overlay atual

| Área | Port hoje | Alvo 1.6.15 |
|---|---|---|
| Quantidade | seletor "Qty x1..N" com Left/Right (`ps3_main.nim:750-755`, `:806-815`) | **não existe seletor**; clique compra 1, com modificadores 5/25/999 |
| Painel | 760x460, 8 linhas de 40 px (`:790-795`, `:810-830`) | 1080x680, 4 linhas de 106 px em `(x+16, y+16+i*106, 1048, 106)` |
| Sell | pane separado alternado por L1/R1 (`:759-763`, `:779-783`) | **sem pane**: mochila 12x3 sempre visível em `(x+280, y+496)` |
| Dinheiro | "$N" no topo direito (`:804-806`) | à esquerda, em `(x-36, y+460)` |
| Rodapé | literal "Cross confirm   L1/R1 switch pane   Circle back" (`:863-865`) | **sem rodapé** |
| Linha | destaque plano + texto | ícone + animação de escala 0.03 → 1.1 |
| Esgotado | sufixo "[0]"/"(out of season)" no texto | "Sold out" centralizado na linha |
| Tooltip | não existe | no cursor: nome, preço/moeda, requisito de trade |
| Venda | pane de venda, quantidade selecionável | clique no slot vende o stack inteiro; secundário vende 1 |
| Buyback | não existe | item vendido vira linha da loja |
| Circle | fecha o menu sempre (`shop_helpers.nim:17-24`) | com item na mão = CollectOrDrop; fecha só com mão vazia |
| Moeda/trade | `StockEntry` já tem `tradeItemId`/`tradeItemAmount`, `ShopDef.currency` é parseado (`content/data.nim:65-69`, `:86`), mas `purchase()` só cobra ouro (`sim/shop.nim:398-442`) | tooltip e cobrança por moeda/trade |

## 2. Ownership proposto

| Arquivo | Dono | Conteúdo |
|---|---|---|
| `src/stardew_ps3/ui/shop_page.nim` (novo) | UX B | estado e lógica pura: foco, cursor, scroll, quantidade, compra/venda, held, buyback, animação por tick |
| `src/stardew_ps3/render/menu_draw.nim` (novo) | UX B | desenho puro de loja (e depois crafting): retângulos, ícones, textos, tooltip; sem globals |
| `src/ps3_main.nim` | UI A | só o hook de chamada e o preenchimento do view; nenhuma geometria |
| `sim/shop.nim` | Arquitetura | extensões de moeda/trade/buyback quando a fase 4b começar |
| `docs/SHOPMENU_PLAN.md` | UX B | este plano |

Regra: `ui/shop_page` não importa `render/` nem `ps3_api`; `render/menu_draw`
não importa `sim/` além de tipos de item já usados por `ui/inventory`, e não lê
globals.

## 3. Mapeamento de pad proposto

Não há cursor de mouse: o foco é explícito. O foco começa na vitrine; Down na
última linha entra na mochila; Up na primeira linha da mochila volta para a
última linha da vitrine. Left/Right só movem dentro da mochila (wrap como no
GameMenu, `ui/nav.moveGrid`). Sem pane, L1/R1 ficam livres para quantidade.

### 3.1 Tabela principal (recomendada)

| Entrada | Foco vitrine/buyback | Foco mochila | Com item na mão |
|---|---|---|---|
| D-pad Up/Down | move linha (clamp) | move linha; Up na primeira sai para a vitrine | — |
| D-pad Left/Right | — | move coluna (wrap) | — |
| Cross | compra a quantidade do modificador | vende o **stack inteiro** | coloca no slot focado (se vazio/merge) |
| Square | — | vende **1 unidade** (secundário) | — |
| Circle | fecha (mão vazia) | fecha (mão vazia) | **CollectOrDrop**: devolve ao inventário; nunca fecha |
| L1 (segurar) | quantidade 5 | — | — |
| R1 (segurar) | quantidade 25 | — | — |
| L1+R1 (segurar) | quantidade 999 | — | — |
| Start | abre/fecha GameMenu como no resto do jogo | idem | idem |

Quantidade efetiva = `min(modificador, stock finito, stack máximo, unidades
pagáveis, espaço no inventário)`. Sem modificador = 1. O tooltip mostra a
quantidade **real** que será comprada (não a pedida).

### 3.2 Por que Square e não Circle para o secundário

A Catadora escreve "RMB/Circle secundário vende 1". No pad, o equivalente
vanilla de RMB é **X/Square**: `Game1.cs:5059-5072` mapeia
`Buttons.X` → `receiveRightClick`, exatamente como já fazemos no GameMenu
(`ui/game_menu.nim:144-147`, `platform/ps3/main.c:168-169`). Circle é
`menuButton`/B (`Game1.cs:13379-13384`), que é o botão de fechar.

Recomendação: **Square = vende 1** e **Circle = CollectOrDrop/fechar**, o que
mantém uma única semântica de Circle em todos os modais e evita fechar a loja
no meio de uma venda. Se a coordenação preferir a leitura literal, a
alternativa é Circle vender 1 quando o foco está na mochila e fechar nos demais
focos; o custo é inconsistência com o GameMenu e risco de fechar por engano.
**(decisão pendente)**

### 3.3 Conflitos e custos

- L1/R1 deixam de trocar pane (pane não existe mais). Não há perda funcional;
  há perda de hábito para quem testou o overlay antigo.
- Sem rodapé, a descoberta de L1/R1 depende do tooltip. Proposta: o tooltip
  traz uma linha curta "L1 ×5   R1 ×25" quando o foco está na vitrine, e nada
  quando está na mochila. É a única exceção ao "sem rodapé", ancorada no cursor.
- Segurar L1/R1 não repete a compra: a compra é por borda de Cross. Modificador
  é lido no instante do Cross.

- **Fidelidade dos modificadores (Catadora B, 11/Dez):** no vanilla 1.6.15 eles
  são **estado do teclado**, não ações de gamepad. Metade só existe com
  `Game1.oldKBState.IsKeyDown(Keys.LeftShift)` (`InventoryMenu.cs:414-417`,
  `:428-435`); 5/25/999 vêm de Shift/Ctrl no `ShopMenu.cs:1105`, `:1657`. No
  controle o vanilla compra 1 e vende 1 — não há como alcançar 5/25/999 nem
  metade. L1/R1 (e qualquer metade no pad) são **decisão consciente do port**,
  não fidelidade; a metade segue sem binding aprovado.
- 999 é o equivalente funcional de Shift+Ctrl+1; não existe "999 fixo" sem
  modificador.
- Recipe (`StockEntry.isRecipe`) compra sempre 1 e ignora modificador, porque
  `purchase()` recusa `units > 1` para receita (`sim/shop.nim:412-414`).

## 4. Estado puro — `ui/shop_page.nim`

Esboço do alvo 4b; a 4a implementa o subconjunto sem buyback/moeda/trade
(`ShopFocus = sfStock, sfInventory`, `ShopIntentKind`, `ShopContext`).

```nim
type
  ShopFocus* = enum sfStock, sfInventory          ## 4b soma o buyback ao stock

  ShopModifier* = enum smOne = 1, smFive = 5, smTwentyFive = 25, smAll = 999

  BuybackEntry* = object      ## um lote vendido, nunca um "cap" arbitrário
    item*: ItemStack          ## stack vendido (dividido se passar do max)
    unitPrice*: int           ## mesmo preço de venda que o jogador recebeu
    stock*: int               ## unidades ainda compráveis; 0 remove a linha

  ShopPageState* = object
    focus*: ShopFocus
    stockCursor*, scroll*: int
    inventoryCursor*: int
    held*: Option[ItemStack]  ## só nasce de compra (ShopMenu.cs:1352)
    buyback*: seq[BuybackEntry] ## sessão do menu; sem persistência
    rowScale*: seq[float32]   ## animação por linha, atualizada por tick

  ShopIntentKind* = enum      ## saída pura para o host aplicar no sim
    siNone, siChanged, siBuy, siSellAll, siSellOne, siCollectOrDrop,
    siClose, siRefused
```

Funções (todas puras, testáveis sem PS3):

- `buyQuantity(entry, money, inventory, modifier): int` — aplica o clamp de
  §3.1. Retorna 0 quando não há como comprar (sem dinheiro/espaço/stock).
- `tickShopPage(state, input): ShopPageIntent` — traduz bordas em intenção;
  não muta `GameSave`.
- `moveStockFocus(state, stockLen, delta)` e `moveInventoryFocus(state, slots,
  dCol, dRow)` — foco/clamp, sem wrap vertical entre regiões além da travessia.
- `sellAll(slot)` / `sellOne(slot)` — encapsulam `sellFromSlot` por unidade vs
  stack, devolvendo intenção + unidades.
- `collectOrDrop()` — resolve o held (merge/space) e só então permite fechar.
- `recordSale(soldItem)` — cria/atualiza o lote de buyback com o preço de venda
  por unidade. Item idêntico **empilha** no lote existente somando `stock`; item
  novo é **anexado no fim** da lista, depois do estoque normal
  (ShopMenu.cs:1191-1206). Sem teto: 1.6 usa `HashSet<ISalable>` (`:259`), não a
  lista limitada do 1.5; o limite prático é o tamanho de `forSale`. A linha some
  quando `stock == 0` (`:1506-1511`).
- `consumeBuyback(index)` — debita 1 unidade (ou o modificador) quando o host
  conclui a recompra.
- `tickRowAnimation(state, focusedRow)` — passos lineares de 0.03 por tick,
  teto 1.1 e piso 1.0 (:1706, :1711).

Invariantes para teste:

1. dinheiro nunca fica negativo e nunca é cobrado quando a compra falha;
2. stock finito nunca fica negativo e não muda em compra recusada;
3. `buyQuantity` nunca excede money/stock/stack/espaço, e devolve 0 quando
   qualquer limite é zero;
4. vender stack inteiro remove o slot; vender 1 preserva o resto; o total
   usa truncamento por unidade antes de multiplicar;
5. Circle com held nunca retorna `spiClose`;
6. foco nunca aponta para índice fora do conjunto atual (inclusive lote de
   buyback removido durante a sessão);
7. o buyback guarda o preço de venda recebido, nunca o preço de compra, e some
   quando `stock` chega a 0.

## 5. Desenho — `render/menu_draw.nim`

### 5.1 Contrato

```nim
```nim
type
  MenuIcon* = object
    slot*, srcX*, srcY*, srcW*, srcH*, texW*, texH*: int
    alpha*: int              ## 128 para receita (ghost)

  ShopRowView* = object
    icon*: Option[MenuIcon]
    name*, priceText*, stockText*: string
    isBuyback*, isRecipe*: bool
    iconScale*: float32      ## 0.75 para receita
    scale*: float32          ## hover 1.0 .. 1.1

  ShopSlotView* = object
    icon*: Option[MenuIcon]
    count*: int

  ShopPageView* = object
    layout*: ShopLayout
    focusInventory*: bool
    focusedRow*, focusedSlot*: int
    rows*: seq[ShopRowView]
    slots*: seq[ShopSlotView]
    moneyText*, currencyText*: string
    tooltip*: Option[string]
    hintText*: string
    hasPrev*, hasNext*: bool
    empty*: bool             ## lista vazia: "Sold out" centralizado

proc drawShopPage*(commands: ptr Rsx2dCmd, index, maxCommands: cint,
                   view: ShopPageView): cint
```

Sem `gWorld`, sem `gContent`, sem slots globais: o `icon`/`SrcRect` chega
resolvido pelo host, como o GameMenu já faz com `objectSourceRect`
(`ps3_main.nim:1128-1158`). `drawCraftPage` entra no mesmo módulo quando a aba
crafting do GameMenu precisar.

### 5.2 Retângulos de referência (escala 1)

| Elemento | Retângulo |
|---|---|
| painel | centrado, 1080x680 |
| linha i (vitrine) | `(x+16, y+16+i*106, 1048, 106)`, i 0..3 |
| painel da mochila | `(x+256, y+424, 824, 252)` |
| mochila (grid) | origem `(x+280, y+476)` — 496 absoluto em 720p |
| dinheiro | `(x-36, y+460)` |
| setas/scroll | 44x48 |
| tooltip | no cursor/foco, acima ou ao lado da linha |
| "Sold out" | centralizado na linha |
| rodapé | **nenhum** |

Medição fechada pela Catadora B (09/Dez): o painel é **680**, e o bleed é real
no vanilla — o último slot chega a `y+692` e os bounds do `InventoryMenu` vão
até `y+704`. **Decisão: o port não reproduz o bleed e mantém 8 px de margem.**
O painel continua 680, o painel da mochila fica em `(x+256, y+424, 824, 252)` e
a origem do grid fica em `y+476` (496 absoluto em 720p; 308 em 480p). Com as
células contíguas de 64 px do port, a última linha fica em `y+604..668`:
8 px até o fundo do painel da mochila (`y+676`) e 12 px até o menu (`y+680`).
O "fechar fora" continua usando 680. Desvio documentado no header de
`render/menu_layout` e coberto por teste de fit nas duas escalas.

Nota de coordenadas (para não reabrir a dúvida do 696): o `y+696` do port é
ABSOLUTO — 20 (topo do painel) + 676 (fundo do painel da mochila) — e o relativo
é `y+676`; portanto não há sangria. A grade usa células contíguas de 64 px
(span 192), não o span de 196 do modelo com gap de 4 px da Catadora; por isso a
última linha em 720p fica em 604..668 relativo (688 absoluto), com 8 px até o
fundo do painel da mochila (676 relativo / 696 absoluto) e 12 px até o menu
(680/700). Se um dia o gap de 4 px for adotado, os números passam a bater com os
dela.

Nota de hitbox: o port usa `inventoryCellRect` como fonte única de desenho e de
hitbox, então normalizar a origem move os dois juntos. O aviso da Catadora sobre
rects clicáveis presos ao `y+496` (`InventoryMenu.cs:103`, usado por
`leftClick`/hover) não se aplica: não há rect paralelo ao desenho. A constante
base é `ShopInventoryY = 480` em `render/menu_layout.nim`, sempre clampada pela
margem de 8 px; desenho e hitbox usam o resultado do clamp.

### 5.3 Escala

O alvo primário é 1280x720, onde 1080x680 cabe com margem (escala 1). Em
640x480 a escala 0.5 cabe (540x340). Proposta: escolher a maior entre
{1.0, 0.5} que caiba com 8 px de margem; nada de escala fracionária
intermediária, para evitar seams de textura. Texto em 480p usa o mesmo
`uiText` escala 1 já usado nos rodapés atuais, com risco de legibilidade
documentado.

### 5.4 Ordem de desenho

1. fundo escurecido da tela (o host já desenha);
2. painel e bordas;
3. linhas da vitrine/buyback, com ícone, nome, preço e stock;
4. mochila 12x3, com ícones e quantidades;
5. dinheiro/moeda;
6. setas de scroll;
7. tooltip (por último, para não ser coberto);
8. nada depois: o aviso global do HUD já é desenhado acima dos painéis
   (`ps3_main.nim:2671-2688`).

### 5.5 Animação da linha

Confirmado pela Catadora B: linear, por update, `scale = min(scale + 0.03,
1.1)` na linha focada e `max(1, scale - 0.03)` nas demais (`ShopMenu.cs:1706`,
`:1711`). O `tickRowAnimation` do port implementa exatamente esses passos por
tick fixo, sem easing, e a hitbox permanece o bounds fixo de 106 px (`:1096`).

## 6. Integração no `ps3_main` (feita pela UX A)

Hook mínimo, sem geometria no host:

```nim
if gShopOpen:
  let view = buildShopPageView(gShopPage, gShopEntries, gWorld.state,
                               gContent, gView, gScreenWidth, gScreenHeight)
  count = int(menu_draw.drawShopPage(commands, cint(count), maxCommands, view))
```

`buildShopPageView` pode morar em `render/menu_draw.nim` ou num adapter fino
`ui/shop_adapter.nim` (mesmo padrão de `machine_adapter.nim`), desde que só
leia estado e devolva dados planos. O host continua dono de
`gShopEntries`/`gShopOpen`; `ui/shop_page` substitui `gShopCursor`,
`gShopScroll`, `gShopQuantity` e `gShopMode`.

Enquanto o hook não entrar, `drawShopMenu`/`tickShopInput` atuais ficam
intocados. Nada de implementação parcial no `ps3_main`.

### 6.1 Cache de texto (obrigatório no hook)

O GameMenu mediu ~21 FPS com o menu aberto porque `uiText` emite um quad por
glifo a cada frame. A loja tem 4 linhas + 36 slots + dinheiro + tooltip, então
o hook **não pode** redesenhar texto estático por frame.

Divisão proposta:

- **Camada estática** (cacheada em `seq[Rsx2dCmd]`, como o HUD já faz em
  `ps3_main.nim:2526`): painel, painel da mochila, bordas, nomes, preços,
  "Sold out", ícones e contagens dos slots, rótulo de dinheiro. Reconstruída
  **somente** quando a chave muda: abertura/fechamento, compra/venda concluída,
  troca de foco que altere o texto do tooltip não conta, mudança de dinheiro,
  troca de moeda (4b) ou mudança de estoque.
- **Camada dinâmica** (emitida por frame, poucos comandos): realce da linha/slot
  focado, escala 0.03→1.1, setas de scroll e o tooltip/quantidade. Se o tooltip
  mudar só quando o foco muda, dá para cachear por linha focada.
- **Sem alocação por frame**: a chave é comparada por campos primitivos
  (contador de abertura, hash simples de linhas/dinheiro/estoque/versão do
  inventário), nunca por `$` de strings grandes.
- **Orçamento**: cache da loja com 40 slots ≈ 250–350 comandos; o pior caso
  (tooltip + 4 linhas + 36 ícones) precisa caber nos 8192 sem truncar. Medir no
  RPCS3 com o mesmo método que flagrou o GameMenu.
- Se o texto do tooltip for caro, cachear as variantes por linha (nome+preço+
  requisito) na abertura, porque elas não mudam durante o hover.

Esse cache entra junto com o hook, na mesma entrega; sem ele, a loja repete o
problema de FPS já conhecido.

### 6.2 Contrato com `sim/shop` (combinado com a Arquitetura B)

A assinatura já no HEAD (`fb514d0`) é a que a UI consome:

```nim
type
  PurchaseResult* = object
    outcome*: PurchaseOutcome
    held*: Option[ItemStack]

proc purchaseToHand*(state: var GameSave, entry: var StockEntry,
                     units: int): PurchaseResult
```

Semântica exigida pela UI (e já implementada no sim):

- recusa (`purchaseOutOfStock`, `purchaseNoMoney`, `purchaseInventoryFull`) não
  muta dinheiro, estoque nem inventário;
- receita aprende e devolve `held = none`; `units > 1` é recusa;
- sucesso normal devolve o stack em `held` e **não** grava no inventário;
  mochila cheia não é recusa;
- `purchase()` antigo (depósito direto) fica só para o overlay legado até a
  4a-3 removê-lo.

Fechados com a Arquitetura B (09/Dez), já implementados na UI:

1. **Espaço**: `buyQuantityHeld(entry, money, modifier, held)` substitui o
   clamp de mochila pelo espaço da mão (`heldRoomFor`). Mão vazia aceita um
   stack; item diferente na mão devolve 0, e mão do mesmo item sem espaço
   também devolve 0 — aí o host recusa ou usa o caminho de depósito; receita só
   checa dinheiro/estoque.
   O sim confirmou que `purchaseToHand` não exige espaço no inventário.
2. **Merge na mão**: `mergeHeld(state, item): Option[ItemStack]` devolve o que
   não coube. O clamp acontece **antes da cobrança**, como em
   `ShopMenu.cs:1431-1452`: compra-se só o que cabe na mão, sem comprar N para
   derramar o excedente. Item diferente nunca substitui o held; o host
   deposita/recusa o leftover.

Outras combinações:

- **Out of season** é filtro do resolver (exceto Missing Stock List, ×1.5); a
  UI ignora `outOfSeason` e não desabilita linha.
- **Estabilidade 4b**: trade/moeda podem estender `PurchaseOutcome`/
  `PurchaseResult`, mas sem renomear `outcome`/`held`.

## 7. Buyback, moeda e trade — respostas fechadas

Respostas da Catadora B (09/Dez), com anchors do `ShopMenu.cs`:

- **Buyback (preço):** o mesmo preço de venda que o jogador recebeu, não o preço
  de compra. A venda calcula `num = (int)(sellToStorePrice * sellPercentage)`
  e chama `AddBuybackItem(item, num, stack)` (`:1035`, `:1060`); a entrada é
  criada com `ItemStockInformation(sell_unit_price, stock)` (`:1192`) e a compra
  de volta cobra esse preço (`:1350`, `:1364`).
- **Buyback (quantidade):** 1 por clique, como qualquer linha, com os mesmos
  modificadores 5/25/999 (`:1105`, `:1657`). O "stock" da entrada é o stack
  vendido (`:1192`); item idêntico empilha e soma `Stock`, item novo é anexado
  no fim (`:1196-1204`) e um stack maior que `maximumStackSize` se divide em
  mais de uma entrada (`:1176-1205`). **Não há teto de 12 no 1.6.15** — `buyBackItems` é
  `HashSet<ISalable>` (`:259`), o teto era do 1.5. A linha some quando
  `Stock <= 0` (`:1506-1511`).
- **Buyback (persistência e ordem):** só a sessão do menu — `buyBackItems` é
  campo da instância (`:259`) e o menu é reconstruído do `Data/Shops` a cada
  abertura. A ordem é a de inserção: o último vendido é a última linha, depois
  do estoque normal (`forSale = itemPriceAndStock.Keys.ToList()`, `:1206`).
  Itens comestíveis vendidos podem voltar amanhã como estoque normal
  (`buyBackItemsToResellTomorrow`, `:261`, `:1062-1077`, `:1615-1627`), mas isso
  não é buyback na UI.
- **Buyback (visual):** glifo próprio sobre o ícone, `mouseCursors2` rect
  `(64,240,16,16)` (`:1915-1918`).
- **Moeda:** `ShopData.Currency` é repassado direto (`:304`); valores
  `0 = ouro`, `1 = star tokens`, `2 = Qi coins`, `4 = Qi gems`
  (`:226-227`, `:881-891`, `:1290-1309`). O `Price` já vem na moeda da loja,
  sem conversão (`ShopBuilder.cs:221-237`). São saldos distintos do Farmer;
  ícone 9x10 em `mouseCursors (193 + currency*9, 373)` (`:1938`), também no
  tooltip (`:1999-2003`). Pagar/receber usam `chargePlayer(currency, ±preço)`
  (`:1036`, `:1364`, `:1577`), então vender numa loja de Qi coins credita Qi
  coins.
- **Trade:** o vanilla cobra **ouro E itens de troca** na mesma compra —
  `chargePlayer(Price * stockToBuy)` roda sempre (`:1364`, `:1463`) e
  `ConsumeTradeItem` roda quando `TradeItem != null` (`:1365-1368`,
  `:1475-1478`). `Price 0` é apenas a convenção do `Data/Shops` para entradas de
  troca (`ShopBuilder.cs:226`), não um "grátis". O item de troca consome
  `TradeItemAmount * quantidade` (`:1339-1348`, `:1439-1447`; default 5).
  Faltando o item, a linha continua visível e clicável, o clique é recusado com
  "cancel" e money shake (`:1422-1429`, `:1496-1503`), e o ícone/xN do trade
  fica a 25%/50% de alpha (`:1951-1961`). **O tooltip mostra o requisito**:
  `getHoveredItemExtraItemIndex/Amount` (`:1802-1818`) alimentam `drawToolTip`
  (`:1999-2003`), que desenha ícone + "Requirements: N <item>"
  (`IClickableMenu.cs:1056-1063`); o preço em ouro, quando > 0, aparece junto
  (`hoverPrice`). Exceções: `(O)858` conta QiGems e `(O)73` conta Golden
  Walnuts (`:1518-1530`).
- **Held item:** a **única** origem é a compra — `tryToPurchaseItem` cria
  `heldItem = item.GetSalableInstance()` com o stack comprado (`:1352-1353`).
  Não existe pegar da mochila; vender exige mão vazia (`:1024`). Comprar de
  novo o mesmo item soma no held (`:1431-1458`).
  **Depósito na mochila (corrigido pela Catadora B):** não existe swap de item
  diferente na loja — com a mão ocupada, clicar num slot cujo item não empilha
  é ignorado (`InventoryMenu.cs:318`; `ShopMenu.cs:852-857`), e o held só
  deposita em slot vazio ou empilhável. As quantidades diferem por botão:
  Cross/LMB no slot empilhável deposita **tudo o que couber** e devolve a sobra
  para a mão (`InventoryMenu.cs:330`, `:344`); Square/RMB move **+1**, com
  Shift movendo **metade** (`:426-442`). O equivalente de Shift no pad ainda
  não foi mapeado (L1 já é o modificador de compra); fica aberto para o hook.
  `menuButton`/Circle é outra coisa: `CollectOrDrop` devolve a **mão inteira**
  onde couber (`:967-978`). `readyToClose` exige `heldItem == null`
  (`:1255-1262`).
- **Animação:** linear, por update (não por tempo): `scale = min(scale+0.03,
  1.1)` focado e `max(1, scale-0.03)` fora (`:1706`, `:1711`; base 1 em
  `ClickableComponent.cs:22`). Só a linha focada cresce; a hitbox continua o
  bounds fixo de 106 px (`:1096-1142`). O `tickRowAnimation` do port já segue
  exatamente esses passos.
- **Out of season:** some da lista; o filtro é no `ShopBuilder`
  (`ShopBuilder.cs:45-48`, `:115-129`). Exceção: `SeedShop` com o mail
  `PierreStocklist` aceita a estação, marca `isOutOfSeason` e aplica ×1.5
  (`ShopBuilder.cs:37`, `:122-126`, `:232-235`) — aí aparece normal, com preço
  maior. **"Sold out" é estado global:** só quando a lista inteira está vazia,
  centralizado (`:1964-1968`); não há texto por linha.
- **Receita:** a linha mostra o ícone do **produto** (recipe é um Object com o
  mesmo ItemId), com transparência 0.5 e escala ×0.75 e sem dígitos de stack
  (`Item.cs:458-465`, `:471-474`; `:2034-2038`). Nome = produto + " xN" +
  sufixo " Recipe" (`Object.cs:601-613`). O tooltip mostra descrição/
  ingredientes e **também** o preço (`:1997-2003`).
- **Venda:** clique vende o stack inteiro; secundário vende 1 (metade com
  Shift) (`:1026-1036` vs `:1565-1577`). O preço é truncado **por unidade**
  antes de multiplicar (`:1035-1036`; hover em `:1741`). Qualidade usa
  `sellToStorePrice` com truncamento, depois multiplicadores de profissão,
  dificuldade e o caso `(O)493 ÷ 2` (`Object.cs:7172-7193`, `:7266-7310`);
  ferramentas/armas usam `salePrice()/2` (`Item.cs:530-533`).

Implicações para o port (fora de `ui/shop_page`, que é 4a):

0. **`purchase()` está incompleto para trade:** hoje cobra só ouro e ignora
   `tradeItemId`/`tradeItemAmount` (`sim/shop.nim:398-442`). A 4b precisa
   consumir ouro **e** itens (incluindo as exceções `(O)858`/`(O)73`), devolver a
   recusa com cancel + shake quando faltar o item, e manter a linha clicável.
1. **Held na compra (4a, feito):** `sim/shop.purchaseToHand` cobra ouro,
   estoque e (quando receita) ensina, devolvendo `PurchaseResult.held` sem
   inserir nada no inventário; o host chama `ui/shop_page.holdFromPurchase`.
   `purchase()` antigo continua depositando direto para o overlay legado até a
   4a-3 removê-lo; o `collectOrDrop` já está pronto.
2. **Out of season:** `resolveShopStock`/`ShopBuilder` filtra linhas fora de
   estação (exceto Missing Stock List, ×1.5) antes de montar a lista; a UI não
   desenha selo por linha. Coberto por teste com e sem a lista.
3. **Sold out:** só estado vazio global; `ShopPageView.empty` cobre isso. Linha
   de buyback com stock 0 some da lista (4b).
4. **Moeda:** os quatro saldos (0/1/2/4) e o `chargePlayer` de ida e volta são
   pré-requisito da 4b; trade está no item 0.
5. **Venda:** `sellTotal` já fixa o truncamento por unidade; multiplicadores de
   profissão continuam ausentes no port (documentado em `sim/shop`).

### 7.1 Checklist de execução da 4b

1. `sim/shop`: `purchase` cobra ouro + `TradeItemAmount * qtd`; `chargePlayer`
   por moeda (0/1/2/4); saldos separados; recusa de trade não altera nada.
2. `sim/shop`/resolver: filtrar itens fora de estação (exceto Missing Stock
   List, ×1.5) antes de montar a lista; não desabilitar na UI.
3. `ui/shop_page`: buyback por sessão, preço de venda, 1 por clique com
   modificadores, estoque = stack vendido, item igual empilha, item novo anexa
   no fim, **sem teto**, linha some em 0; held só de compra; tooltip com
   ingredientes e preço para receita; depósito sem swap (slot divergente
   ignorado), Cross deposita tudo-que-cabe com sobra na mão, Square +1 (Shift
   metade, binding no pad pendente), Circle CollectOrDrop da mão inteira.
4. `render/menu_draw`: glifo de buyback (`mouseCursors2` 64,240,16,16), ícone de
   moeda (`mouseCursors` 193+currency*9,373), alpha 25%/50% no requisito de
   trade, linha "Requirements: N <item>" no tooltip (com o preço em ouro quando
   > 0), "Sold out" só global.
5. Verificação: vender em loja de Qi coins credita Qi coins; comprar em loja de
   Qi gems debita gems; trade com item faltando recusa sem cobrar ouro; buyback
   não sobrevive a fechar/reabrir.
6. Venda: truncamento por unidade (já pinado por `sellTotal`) + multiplicadores
   de profissão quando o port os tiver.
7. Buyback sem cap: não reintroduzir teto de 12 (era 1.5); `HashSet` + ordem de
   inserção no 1.6.15.

**Notas para o sim (4b):** saldo por moeda (0/1/2/4) no host/save, com
`chargePlayer` de ida e volta; `TradeItemAmount * qtd` consumido na mesma
transação da compra (exceções `(O)858`/`(O)73`), recusando sem cobrar ouro;
buyback é estado de sessão do menu (não persiste), com preço igual ao
`sellUnitPrice` pago na venda. Nada disso entra na 4a.

## 8. Testes host

- `ui/shop_page`: matriz de quantidade (4 modificadores × dinheiro/stock/stack/
  espaço), dinheiro negativo, compra recusada, venda stack/1, CollectOrDrop com
  bolsa cheia, buyback adiciona/consome, foco atravessa vitrine↔mochila e nunca
  sai dos limites.
- `render/menu_draw`: `shopLayout(scale)` exposto como função pura para golden
  tests de retângulos em 1280x720 e 640x480; nenhum literal de botão (o guard do
  catálogo passa a varrer `menu_draw.nim` também).
- Integração: nenhum teste host chama `ps3_main`; o hook é validado no smoke
  RPCS3 pela device lane.

## 9. Fases e definição de pronto

1. **4a-1** `ui/shop_page` + testes host, sem tocar no host do console;
2. **4a-2** `render/menu_draw` + golden de layout, ainda sem hook;
3. **4a-3** hook da UX A, remoção do overlay antigo (`drawShopMenu`,
   `tickShopInput`, `gShopMode`, `gShopQuantity`), smoke RPCS3;
4. **4b** moeda/trade/buyback depois das respostas da Catadora.

Pronto quando: testes host verdes, uma única fonte de strings (catálogo ou
tooltip), `ps3_main` sem geometria de loja, e smoke no RPCS3 com compra/venda/
quantidade/CollectOrDrop/buyback.

## 10. Riscos

- Vender por engano ao atravessar foco: mitigar com confirmação apenas em
  venda de stack inteiro? **(decisão: vanilla não confirma; propor não
  confirmar, mas exigir foco explícito na mochila)**.
- Sem rodapé, L1/R1 ficam menos descobríveis; o tooltip é a única pista.
- 1080x680 em 640x480 exige escala 0.5 e texto pequeno.
- Ícones de item na vitrine exigem `ObjectsSlot` já carregado (o GameMenu usa;
  a loja hoje é texto puro). Sem atlas novo, sem custo de slot.
- Orçamento de comandos: ~4 linhas + 36 slots + tooltip ≈ 200 comandos, dentro
  dos 8192, mas o pior caso com tooltip e animação precisa ser medido.
- `purchase()` recusa compra quando o inventário não cabe inteiro
  (`sim/shop.nim:436-438`); a quantidade efetiva tem que ser clampada antes para
  não transformar um pedido grande em recusa silenciosa.
