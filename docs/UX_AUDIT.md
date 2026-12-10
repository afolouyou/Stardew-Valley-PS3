# Auditoria de UX dos fluxos de input

Atualizado em 09/Dez/2026 contra a worktree das frentes de UI/UX (último commit
base `156fae5`, mais as mudanças não commitadas de `ps3_main.nim`, `game_menu`,
`modal` e `machine_*`). O host está em refatoração (ver `ROADMAP.md`, "Fila
técnica"), então números de linha envelhecem rápido; os anchors abaixo foram
conferidos na worktree, não em commits antigos.

Método: leitura de `src/ps3_main.nim`, `platform/ps3/main.c`, dos módulos
`src/stardew_ps3/ui/*.nim` e da decomplicação 1.6.15 em
`/home/folou/Container/sources/StardewValleyDecompiled/Stardew Valley`.
Limitação registrada: essa árvore não inclui `Menus/` (`DialogueBox`,
`ShopMenu`, `CraftingPage`, `ShippingMenu`, `GameMenu`, `InventoryMenu`), então
o comportamento vanilla desses menus é citado pela referência já usada no código
do port e marcado **não reverificado aqui** quando a fonte não existe no dump.

## Vocabulário de botões (release)

O port não tem cursor de mouse; tudo passa pelo pad.

| Botão PS3 | Papel no port | Origem |
|---|---|---|
| Cross | usar / confirmar / avançar / pegar-soltar item | `platform/ps3/main.c:139-140` |
| Circle | abrir/fechar GameMenu; voltar/cancelar em todo modal | `platform/ps3/main.c:149-150`, `ps3_main.nim:1904-1915` |
| Square | clique secundário (mover 1 item / split) | `platform/ps3/main.c:168-169` |
| Triangle | abrir GameMenu na aba crafting (vanilla Y) | `platform/ps3/main.c:170-171` |
| Start | abrir/fechar GameMenu (vanilla Start); sair agora é a aba Exit | `platform/ps3/main.c:173-174`, `ps3_main.nim:1808-1815` |
| L1 / R1 | trocar de aba (GameMenu); paginar listas; trocar pane na loja | `ps3_main.nim:1815` |
| D-pad | navegar; esquerda/direita ajustam quantidade | `platform/ps3/main.c:122-133` |
| Select / L2 | chord de volume | `platform/ps3/main.c:265-330` |
| Square / Triangle / R2 | save / avançar dia / ciclo de mapa | só em build `SDV_DEBUG` (`platform/ps3/main.c:160-167`) |

Sair do jogo mudou: não é mais Start. Fica na aba Exit do GameMenu, que pede
confirmação em dois passos (`ps3_main.nim:1819-1820`, `ui/game_menu.nim:142-151`)
e chega ao C por `sdv_exit_requested()` (`platform/ps3/main.c:271`).

## Resumo por status

| Status | ID | Fricção | Impacto |
|---|---|---|---|
| **Resolvido** | F1 | Avisos desenhados atrás dos painéis | — |
| **Resolvido** | F2 | Cursor de venda limitado pelo estoque | — |
| **Resolvido** | F4 | D-pad segurado alternava Yes/No a 60 Hz | — |
| **Resolvido** | F5 | Circle abria crafting no mundo (agora Triangle/Y) | — |
| Aberto | F3 | Mundo sem affordance de interação | alto |
| Aberto | F6 | Loja não anuncia `Left/Right quantity` | médio |
| Aberto | F7 | Stamina só comunica grandeza por cor | médio |
| Aberto | F8 | Fast-forward do diálogo sem dica durante a digitação | médio |
| Aberto | G1 | Footer do GameMenu diz "L1/R1 page" para trocar aba | médio |
| **Regressão** | G2 | Crafting inacessível no jogo normal (aba vazia, overlay debug-only) | alto |
| Aberto | G3 | "Square split" é falso em build debug | médio (QA) |
| Aberto | F9-F15, G4-G5 | Vocabulário, página única, comentários, volume, etc. | baixo |

Evidência dos resolvidos está nas seções de cada fluxo, com o código atual.

---

## 1. Prompt de sono

Abrir: encarar a cama na FarmHouse e apertar Cross (`ps3_main.nim:1979-1988`).
Lógica pura em `ui/sleep_prompt.nim`.

| Ação | Botão | Código | Vanilla |
|---|---|---|---|
| abrir | Cross na cama | `ps3_main.nim:1979-1988` | `GameLocation.cs:3786` |
| alternar Yes/No | D-pad, **na borda do toque** | `ps3_main.nim:1865-1874` (`sleepPromptDelta`) | respostas Yes/No (`GameLocation.cs:4445-4446`) |
| confirmar | Cross | `ps3_main.nim:1857-1860` | `Sleep_Yes` chama `startSleep` (`GameLocation.cs:12380`) |
| cancelar | Circle (Triangle só em debug) | `ps3_main.nim:1849-1864` | — |

Input inválido: ignorado. Retorno visível: destaque no Yes/No, dica em
`ps3_main.nim:1325-1330` e `sfxSelect`/`sfxCancel`.

- **F4 resolvido.** O toggle agora usa paridade de borda (`sleepPromptDelta`,
  `ui/sleep_prompt.nim:21`), então segurar não alterna a 60 Hz. O comentário em
  `ps3_main.nim:1866-1868` registra a fonte (`Game1.cs:4995-5007`).
- **S2 encerrado por design.** `navUp = up or left` / `navDown = down or right`
  (`ps3_main.nim:1869-1870`) mantém Up/Down como atalho do par horizontal. É
  intencional e documentado, não é bug.
- **S3 (aberto, baixa) A dica não anuncia o D-pad.** `ps3_main.nim:1325-1330`
  ainda mostra só "Cross confirm   Circle cancel", embora a escolha só mude pelo
  D-pad (o catálogo já tem `hintChoose` = "D-pad select").
- **S4 (aberto, baixa) Falta o gate `hasMoved`.** Vanilla exige
  `player.hasMoved` (`GameLocation.cs:3786`); o port não rastreia o flag.
- **S5 (aberto, baixa) Confirmar Yes não toca SFX**; alternar e cancelar tocam.
- **Sem fricção:** o Cross que abre o prompt não o confirma (tick consumido em
  `ps3_main.nim:1988`; `use` é borda em `platform/ps3/main.c:139-140`).

## 2. Shipping summary

Abrir: automático após dormir, só com itens (`ps3_main.nim:1627-1635`; dinheiro
creditado em `beginNextDay`, `Game1.cs:8050-8078`; vanilla empurra a
`ShippingMenu` em `Game1.cs:9121`). Estado puro em `ui/shipping_summary.nim`.

| Ação | Botão | Código |
|---|---|---|
| fechar | Cross **ou** Circle | `ps3_main.nim:1886-1891`; `shipping_summary.nim:49-52` |
| paginar | L1/R1, sem wrap | `ps3_main.nim:1892-1894`; `shipping_summary.nim:87-93` |

- **H1 (aberto, baixa) "L1/R1 page" sempre aparece** (`ps3_main.nim:1374-1377`),
  mesmo com uma página, enquanto o contador `n/N` só aparece com >1
  (`:1378-1384`). `ux_hints.pageHintApplies` modela a condição.
- **H2 (aberto, baixa) Fechar com Cross toca som de cancelamento**
  (`ps3_main.nim:1890`) e o rodapé usa "Cross/Circle close", vocabulário
  diferente de "Circle back" (loja/crafting).
- **H3 (aberto, baixa) Resumo depois do save do novo dia**:
  `ps3_main.nim:1646` salva e `:1657` abre o resumo. Vanilla enfileira a
  `ShippingMenu` antes da `SaveGameMenu` (`Game1.cs:9121` vs `:9128`).

## 3. Loja

Abrir: encarar o balcão e apertar Cross (`ps3_main.nim:1419-1447`, com
`openShopMenu` em `:1443-1446`). Helpers puros em `ui/shop_helpers.nim`.

| Ação | Botão | Código |
|---|---|---|
| navegar | Up/Down (held, repete) | `ps3_main.nim:736-783` |
| quantidade | Left/Right (held, repete) | `ps3_main.nim:750-755`, `:772-777` |
| comprar/vender | Cross | `ps3_main.nim:756-759`, `:776-779` |
| trocar buy/sell | L1/R1 | `ps3_main.nim:759-763`, `:779-783` |
| sair | Circle (Triangle só em debug) | `ps3_main.nim:1827-1837` |

- **F1 resolvido.** `drawNotice` agora roda **depois** de loja/crafting/diálogo/
  sono/shipping e **antes** do GameMenu (`ps3_main.nim:2671-2688`), então
  "Not enough gold", "Inventory full" e "Crafted X" ficam visíveis sobre os
  painéis. O GameMenu cobre o aviso por design (é tela opaca, comentário em
  `:2686-2687`).
- **F2 resolvido.** `clampShopCursor` escolhe o tamanho da pane ativa:
  `gShopEntries.len` no buy, `inventory.slots.len` no sell
  (`ps3_main.nim:665-677`). Sem cursor preso e sem indexação fora dos limites.
- **F6 (aberto, médio) A dica ainda não mostra quantidade.** O rodapé é literal
  em `ps3_main.nim:863-865` ("Cross confirm   L1/R1 switch pane   Circle back")
  e omite Left/Right; alvo em §10.
- **F11 (aberto, baixa) Comentário desatualizado.** `ps3_main.nim:737-739` diz
  "Square toggles buy/sell panes"; o código usa L1/R1 (`:759-763`, `:779-783`).
- **P6 (aberto, baixa) Quantidade a 60 Hz** enquanto Left/Right seguram, sem
  repeat delay.
- **P7 (aberto, baixa) Painel de 760 px não cabe em 640x480**
  (`ps3_main.nim:784-790`).

## 4. Crafting (overlay do mundo)

**Atenção: hoje não há caminho de jogo normal para o overlay.** Circle abre o
GameMenu (`ps3_main.nim:1904-1915`) e Triangle abre a aba crafting desse menu,
que ainda está vazia (§7, G2). `openCraftMenu()` só é chamado no boot quando
`debug_start.txt` diz `craftmenu` (`ps3_main.nim:2143`, `:2285-2288`). O overlay
descrito abaixo continua vivo e testado (`gCraftOpen`, `:1839-1847`, `:2674`),
mas é debug-only hoje.

| Ação | Botão | Código |
|---|---|---|
| navegar | Up/Down | `ps3_main.nim:939-959` |
| paginar | L1/R1 (janela de 7) | `ps3_main.nim:945-950` |
| craftar | Cross | `ps3_main.nim:953-954` |
| fechar | Circle (Triangle só em debug) | `ps3_main.nim:1839-1847` |

- **F5 resolvido.** O atalho de crafting no mundo agora segue a vanilla:
  Triangle = aba crafting (`platform/ps3/main.c:170-171`, `Game1.cs:13420-13436`)
  e Circle = abrir menu/voltar (`Game1.cs:13379-13384`). O overlay de crafting
  por Circle continua existindo como atalho do port.
- **C1 resolvido** junto com F1 (aviso acima do painel).
- **C3 (aberto, baixa) "L1/R1 page" sempre**, mesmo com ≤7 receitas
  (`ps3_main.nim:1022-1025`).
- **C4 (aberto, baixa) Comentário diz que o relógio continua**, mas
  `shouldTimePass` congela com modal aberto (`ps3_main.nim:1542-1549`).
- **C5 (aberto, baixa) Sem scrollbar**; o cursor trava nas pontas sem feedback.

## 5. Diálogo

Abrir: Cross encarando NPC (`ps3_main.nim:500-600`, gatilho em `:1962-1970`).
Só Cross avança (`ps3_main.nim:1386-1416`, ramo do modal em `:1790-1806`).

| Ação | Botão | Código |
|---|---|---|
| fast-forward da página | Cross | `ps3_main.nim:1395-1399` |
| próxima página / fechar | Cross | `:1400-1416` |
| cancelar | nenhum em release; Triangle em debug | `:1790-1806` |

- **D1 = F8 (aberto, médio) Fast-forward indiscoverable.** A dica "Cross >>"
  só aparece com a página inteira revelada (`ps3_main.nim:1284-1295`), mas Cross
  já adianta enquanto digita.
- **D2 (aberto, baixa) `Cross >>` é o único rodapé sem verbo**; "Cross next"
  (`hintAdvance`) alinharia com os outros.
- **D3 (aberto, baixa) Sem cancelar em release.** É fiel à vanilla: B não fecha
  diálogo (`CanShowPauseMenu` exige `!dialogueUp`, `Game1.cs:13447-13455`), mas
  num port sem pause menu isso precisa ser dito pela dica.
- **D4 (aberto, baixa) Só Cross avança.** Vanilla também aceita o botão de usar
  ferramenta durante diálogo (`Game1.cs:12973`).

## 6. Barra de stamina

Desenho em `ps3_main.nim:2451-2524`; política pura em `ui/stamina_hud.nim`.

| Aspecto | Estado | Vanilla |
|---|---|---|
| visibilidade | sempre com `maxStamina > 0` | `Game1.cs:14497-14531` desenha incondicionalmente |
| cor | lerp vermelho→verde | `Utility.getRedToGreenLerpColor` (`Game1.cs:14520`) |
| esgotado | texto `EXHAUSTED` se `stamina <= 0` | ícone se `player.exhausted` (`Game1.cs:14526-14530`) |
| número | nunca | só no hover do mouse (`Game1.cs:14516-14519`) |

- **F7 (aberto, médio) Grandeza só por cor.** Sem número nem marcador de
  fração, daltonismo perde a magnitude até o `EXHAUSTED`.
- **T2 (aberto, baixa-média) Sem aviso de stamina baixa.** Vanilla treme a barra
  (`Game1.cs:14507-14511`); o port só reage em zero.
- **T3 (aberto, baixa) Desmaio sem pré-aviso**, igual a `Game1.cs:6452`.

## 7. GameMenu (novo)

Abrir: Start ou Circle (`ps3_main.nim:1904-1915`, `platform/ps3/main.c:173-174`);
Triangle abre direto em `gmCrafting` (`platform/ps3/main.c:170-171`). Estado puro
em `ui/game_menu.nim`; shell e página de inventário desenhados em
`ps3_main.nim:1080-1190`.

| Ação | Botão | Código |
|---|---|---|
| navegar inventário | D-pad (grid 12x3, wrap) | `ps3_main.nim:1808-1825`; `ui/game_menu.nim:137-143` |
| pegar/soltar/merge | Cross (`primaryClick`) | `ui/game_menu.nim:141-143` |
| mover 1 item | Square (`secondaryClick`) | `platform/ps3/main.c:168-169`; `ui/game_menu.nim:144-147` |
| trocar aba | L1/R1, **clamp** nas pontas | `ps3_main.nim:1815`; `ui/game_menu.nim:56-60`, `:111-129` |
| fechar | Circle ou Start | `ui/game_menu.nim:96-109` |
| sair do jogo | aba Exit + Cross duas vezes | `ps3_main.nim:1817-1820`; `ui/game_menu.nim:130-136` |

Vanilla correspondente: Start/B abre o menu (`Game1.cs:13379-13384`), Y abre a
aba crafting (`:13420-13436`), A = clique esquerdo (pacote inteiro) e X =
clique direito (um item) nos menus sem controle nativo
(`Game1.cs:5059-5072`). O port reproduz essa divisão com Cross/Square.

Fricções:

- **G1 (aberto, médio) "L1/R1 page" está errado para abas.** O footer usa
  `flowHintText(flowGameMenu)` (`ps3_main.nim:1170-1173`), cuja última ação é
  `hintPage` = "L1/R1 page". Mas L1/R1 no GameMenu troca **aba** e trava nas
  pontas (`ui/game_menu.nim:62-67`), não pagina. O catálogo já ganhou
  `hintSwitchTab` = "L1/R1 tab" (`ui/ux_hints.nim:117`, `:147`); falta trocar a
  ação em `flowGameMenu` e reordenar (§10). O mesmo erro de substantivo aparece
  em texto solto na aba não implementada (`ps3_main.nim:1189`).
- **G2 (regressão, alto) Crafting inacessível no jogo normal.** Triangle abre
  `gmCrafting`, que desenha "Not implemented yet" (`ps3_main.nim:1185-1190`) e
  `handle` não trata a aba (`ui/game_menu.nim:151-155`). O overlay antigo de
  crafting continua em `ps3_main.nim:1839-1847`, mas `openCraftMenu()` só é
  chamado com `debug_start.txt = craftmenu` (`:2143`, `:2285-2288`). Antes do
  GameMenu, Circle abria o overlay; agora o jogador não crafta em release. É a
  única regressão funcional desta auditoria.
- **G6 (novo, médio) Triangle promete crafting e entrega tela morta.** Mesmo
  depois de ligar a aba, o rótulo do botão precisa continuar verdadeiro; até
  então a dica de `flowGameMenu` não deve citar crafting.
- **G3 (aberto, médio, QA) "Square split" é falso em build debug.** Em
  `SDV_DEBUG`, Square vira save e `secondary` fica zero
  (`platform/ps3/main.c:160-169`). Em release está correto. A dica do catálogo
  só vale para release; um teste de build debug deve lembrar disso.
- **G4 (aberto, baixa) Sem retorno textual ao pegar/soltar.** O item segurado é
  desenhado no slot focado (`ps3_main.nim:1152-1158`) e toca `sfxToolSwap`
  (`:1821-1822`); não há linha de status.
- **G5 (aberto, baixa) Fechar com item na mão e bolsa cheia é silencioso.**
  `closeMenu` recusa (`ui/game_menu.nim:76-94`) e o host só toca um SFX; falta
  "Inventory full".
- **Bom:** abas clampam como `GameMenu.cs:250-264`; Exit pede confirmação em dois
  passos; o menu pausa relógio/NPCs (`ps3_main.nim:1542-1549`) e cobre avisos do
  mundo por design.

## 8. Transversais

- **F3 (aberto, alto) Mundo sem affordance de interação.** Encostar em NPC,
  cama, porta, balcão ou máquina não mostra "Cross talk/sleep/enter/buy/use".
  O catálogo já tem `flowWorld` = "Cross interact   Circle craft"; falta a linha
  de contexto no HUD.
- **X3 = F15 (aberto, baixa) Dica de volume com teclas de teclado.** Ainda
  imprime "Select/L2 + arrows, X/V" (`ps3_main.nim:2576-2578`), enquanto o resto
  usa nomes do pad. Alvo: `flowHintText(flowVolumeHud)`.
- **X4 (resolvido) Documentação de debug.** `main.c` agora separa claramente
  release (Square/Triangle/Start funcionais) de `SDV_DEBUG`
  (`platform/ps3/main.c:153-174`). O `AGENTS.md` continua desatualizado.

## 9. O que já está correto

- Nenhum modal aceita o mesmo press que o abriu: sono retorna após abrir
  (`ps3_main.nim:1993`), GameMenu consome a abertura (`:1904-1915`) e todos os
  botões de ação são borda (`platform/ps3/main.c:122-174`).
- Fechar modal consome o botão antes de devolver o pad ao mundo
  (`ps3_main.nim:1827-1847`, `:1850-1878`, `:1879-1890`).
- Relógio e NPCs congelam com modal aberto (`ps3_main.nim:1542-1549`), como
  `Game1.shouldTimePass` (`Game1.cs:9277-9301`).
- Avisos ficam acima de todos os painéis exceto o GameMenu, que é opaco
  (`ps3_main.nim:2671-2688`).
- GameMenu: squash de 10 abas, clamp de L1/R1, confirmação de saída e recusa de
  fechar com item na mão seguem o modelo vanilla (`ui/game_menu.nim:56-160`).

## 10. Migração de footers para o catálogo (entrega para a UI A)

Texto e ordem prontos para aplicar quando o draw estabilizar. Nada aqui foi
editado em `ps3_main.nim` por esta frente.

### 10.1 Loja — `ps3_main.nim:863-865`

Substituir o literal por:

```nim
let footer =
  if gShopMode == shopBrowse: flowHintText(flowShopBuy)
  else: flowHintText(flowShopSell)
result = uiText(commands, result, maxCommands, px + cint(24),
                py + panelH - cint(32), footer.cstring, cint(1),
                0xFFB0A898'u32)
```

Ordem entregue:

- buy: `Cross buy   Left/Right quantity   L1/R1 switch pane   Circle back`
- sell: `Cross sell   Left/Right quantity   L1/R1 switch pane   Circle back`

Racional: compra/venda nomeadas (em vez de "confirm"), quantidade anunciada
(F6), pane antes da saída e Circle sempre por último.

### 10.2 Crafting overlay — `ps3_main.nim:1022-1025`

```nim
var actions = @[hintCraft]
if gCraftRecipes.len > CraftVisibleRows:
  actions.add hintPage
actions.add hintBack
result = uiText(commands, result, maxCommands, px + cint(24),
                py + panelH - cint(32), hintText(actions).cstring,
                cint(1), 0xFFB0A898'u32)
```

Ordem entregue: `Cross craft   L1/R1 page   Circle back` com >7 receitas;
`Cross craft   Circle back` sem paginação (resolve C3).

### 10.3 GameMenu — `ps3_main.nim:1170-1173`

Trocar `flowGameMenu` (ou usar a lista direta) para:

```nim
hintText([hintMove, hintSplit, hintSwitchTab, hintBack])
```

Ordem entregue: `Cross move   Square split   L1/R1 tab   Circle back`.

Racional: corrige G1 ("tab" em vez de "page"), mantém primária → secundária →
navegação → saída, e alinha a posição do Circle com loja/crafting. Se o
coordenador preferir congelar `flowGameMenu` como está, a alternativa é
redefinir `flowGameMenu` para
`@[hintMove, hintSplit, hintSwitchTab, hintBack]` — o texto é o mesmo.

### 10.4 Aba crafting do GameMenu (quando existir)

```nim
hintText([hintChoose, hintCraft, hintSwitchTab, hintBack])
```

Ordem entregue: `D-pad select   Cross craft   L1/R1 tab   Circle back`.

Não reutilizar `flowCrafting`: lá L1/R1 pagina a janela de 7 receitas e Circle
fecha o overlay; aqui L1/R1 troca de aba e Circle fecha o menu inteiro. A aba
precisa de `hintChoose` porque o cursor de receita anda no D-pad. A aba Exit
continua com `hintConfirm`/`hintCancel` (`ps3_main.nim:1178-1184`).

### 10.5 Textos soltos que devem sair junto

- `ps3_main.nim:1189`: "L1/R1 page switches tabs" → usar `hintText(hintSwitchTab)`
  e reescrever a frase ("use L1/R1 para trocar de aba").
- `ps3_main.nim:1284-1295`: "Cross >>" → `hintText(hintAdvance)` ("Cross next"),
  e mostrar já durante a digitação (F8).
- `ps3_main.nim:1374-1377`: mostrar `hintPage` só com
  `pageHintApplies(gShippingPages.len)` (H1).
- `ps3_main.nim:2576-2578`: "Select/L2 + arrows, X/V" →
  `flowHintText(flowVolumeHud)` (X3).
- `ps3_main.nim:1325-1330`: acrescentar `hintChoose` à dica do sono (S3).

## 11. Recomendações, em ordem

1. **G2** (alto, médio): religar crafting em release — ou a aba crafting do
   GameMenu consumindo `rebuildCraftList`/`tryCraft`, ou um atalho de volta ao
   overlay. Enquanto não decidir, não deixar Triangle levar a tela morta.
2. **F3** (alto, médio): linha de contexto no mundo usando `flowWorld` e
   variantes por alvo (talk/shop/sleep/door/use).
3. **G1 + §10** (médio, pequeno): aplicar a migração de footers; corrige G1,
   F6, C3, H1 e X3 de uma vez.
4. **F8** (médio, pequeno): dica de fast-forward visível durante a digitação.
5. **F7** (médio, médio): número curto de stamina ou marcadores de quartil.
6. **G3/G5/G6/S3/S4** (baixos): aviso em debug sobre Square; "Inventory full"
   ao recusar fechar; rótulo de Triangle; D-pad na dica do sono; `hasMoved`.
