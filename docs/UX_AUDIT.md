# Auditoria de UX dos fluxos de input

Referência de código: commit `2daab9b` (Dez/2026). O host do console está em
refatoração (ver `ROADMAP.md`, "Fila técnica"), então números de linha deste
checkout podem andar; as citações valem para o commit acima.

Método: leitura de `src/ps3_main.nim`, `platform/ps3/main.c`, dos módulos
`src/stardew_ps3/ui/*.nim` e da decomplicação 1.6.15 disponível neste container
em `/home/folou/Container/sources/StardewValleyDecompiled/Stardew Valley`.
Limitação registrada: essa árvore não inclui `Menus/` (`DialogueBox`,
`ShopMenu`, `CraftingPage`, `ShippingMenu`), então onde o comportamento vanilla
depende desses arquivos a auditoria usa a referência já registrada no código do
port e marca como **não reverificado aqui**.

## Vocabulário de botões

O port não tem cursor de mouse; tudo passa pelo pad.

| Botão PS3 | Papel no port | Origem |
|---|---|---|
| Cross | usar / confirmar / avançar | `platform/ps3/main.c:138-139` (`use`) |
| Circle | abrir crafting no mundo; voltar/cancelar em todo modal | `platform/ps3/main.c:144-147` (`craft`) |
| L1 / R1 | trocar de pane na loja; paginar shipping/crafting | `platform/ps3/main.c:140-143` |
| D-pad | navegar; esquerda/direita ajustam quantidade | `platform/ps3/main.c:122-133` |
| Start | sair do jogo | `platform/ps3/main.c:163-164` |
| Select / L2 | chord de volume | `platform/ps3/main.c:264-326` |
| Square / Triangle / R2 | save / avançar dia / ciclo de mapa | só em build `SDV_DEBUG` (`platform/ps3/main.c:148-162`) |

Observação importante: os comentários de `ps3_main.nim` tratam Triangle como
"hard close" de modais, mas isso só existe em build de debug
(`platform/ps3/main.c:155-162`). Em release, o único cancelamento é Circle.
O `AGENTS.md` afirma que as teclas de debug estão na build shipped; o código
atual contradiz isso e o `AGENTS.md` é o desatualizado.

## Resumo priorizado

| Prio | ID | Fricção | Impacto | Esforço |
|---|---|---|---|---|
| P0 | F1 | Mensagens de erro são desenhadas **atrás** dos painéis de loja/crafting/diálogo/shipping | alto | pequeno |
| P0 | F2 | Pane de venda da loja limita o cursor pelo número de itens do estoque, não pelo inventário | alto (correção/OOB) | pequeno |
| P1 | F3 | Nenhuma affordance no mundo para falar/comprar/dormir/abrir crafting | alto | médio |
| P1 | F4 | D-pad segurado alterna Yes/No a 60 Hz no prompt de sono | médio | pequeno |
| P1 | F5 | Circle abre crafting no mundo, mas é "voltar" em todo modal; vanilla usa Y/Triangle | médio-alto | pequeno/médio |
| P2 | F6 | Dica de quantidade ausente na loja | médio | pequeno |
| P2 | F7 | Barra de stamina só comunica grandeza por cor | médio | médio |
| P2 | F8 | Fast-forward do diálogo não tem dica enquanto o texto digita | médio | pequeno |
| P3 | F9 | "L1/R1 page" no shipping mesmo com uma página | baixo | pequeno |
| P3 | F10 | Vocabulário divergente entre rodapés (confirm/cancel/back/close/`>>`) | baixo | pequeno |
| P3 | F11 | Comentário da loja diz Square para trocar de pane; o código usa L1/R1 | baixo | pequeno |
| P3 | F12 | Up/Down também alternam Yes/No, além de Left/Right | baixo | pequeno |
| P3 | F13 | Prompt de sono ignora `hasMoved` (TODO no port) | baixo | pequeno |
| P3 | F14 | Shipping aparece **depois** do save do novo dia | baixo | médio |
| P3 | F15 | Dica de volume usa teclas de teclado (`X/V`, `arrows`) em vez de botões | baixo | pequeno |

**Menor correção com maior ganho: F1.** Mover o bloco de aviso para depois dos
modais no `sdvFrame` (extrair `ps3_main.nim:2134-2149` para um proc e chamá-lo
após `:2187-2199`, antes do fade) restaura o retorno de compra, craft e venda com
poucas linhas de mudança.

---

## 1. Prompt de sono

Abrir: encarar a cama na FarmHouse e apertar Cross
(`ps3_main.nim:1572-1583`). A lógica pura está em `ui/sleep_prompt.nim:17-31`.

| Ação | Botão | Código | Vanilla |
|---|---|---|---|
| abrir | Cross na cama | `ps3_main.nim:1572-1583` | `GameLocation.cs:3786` |
| alternar Yes/No | qualquer direção do D-pad | `ps3_main.nim:1482-1484` | respostas Yes/No com hotkeys Y/Escape (`GameLocation.cs:4445-4446`) |
| confirmar | Cross | `ps3_main.nim:1471-1475` | `Sleep_Yes` é o único ramo que chama `startSleep` (`GameLocation.cs:12380`) |
| cancelar | Circle (Triangle só em debug) | `ps3_main.nim:1471-1480` | — |

Input inválido: ignorado; direções alternam a escolha. Retorno visível: destaque
no Yes/No, dica "Cross confirm   Circle cancel" (`ps3_main.nim:1086-1089`) e
`sfxSelect`/`sfxCancel` ao alternar/cancelar.

Fricções:

- **S1 (F4, média) D-pad segurado alterna a 60 Hz.** `up/down/left/right` são
  estados *held* (`platform/ps3/main.c:122-133`, passados em `:356-358`) e
  `ps3_main.nim:1482-1484` alterna a cada passo fixo. Um toque de 100 ms troca
  ~6 vezes; o resultado final depende da paridade da duração do toque. O
  diálogo de questão da vanilla usa press/repeat, não cada frame.
- **S2 (F12, baixa) Up/Down também alternam** o par horizontal Yes/No. O layout
  horizontal sugere Left/Right; restringir a Left/Right remove surpresa.
- **S3 (baixa) A dica não anuncia o D-pad.** `ps3_main.nim:1086-1089` só mostra
  confirmar/cancelar, embora a escolha só mude pelo D-pad.
- **S4 (F13, baixa) Falta o gate `hasMoved`.** TODO explícito em
  `ps3_main.nim:1576-1579`; vanilla exige `player.hasMoved`
  (`GameLocation.cs:3786`).
- **S5 (baixa) Confirmar Yes não toca SFX.** Alternar e cancelar tocam
  (`ps3_main.nim:1479`, `:1484`), dormir não.
- **Sem fricção:** o mesmo Cross que abre o prompt não o confirma. O tick que
  abre retorna (`ps3_main.nim:1583`) e `use` é edge-triggered
  (`platform/ps3/main.c:138-139`).

## 2. Shipping summary

Abrir: automático após dormir, somente quando há itens (`ps3_main.nim:1383-1391`;
dinheiro já creditado em `beginNextDay`, `Game1.cs:8050-8078`; vanilla empurra a
`ShippingMenu` em `Game1.cs:9121`). Estado puro em `ui/shipping_summary.nim`.

| Ação | Botão | Código |
|---|---|---|
| fechar | Cross **ou** Circle | `ps3_main.nim:1493-1498`; `shipping_summary.nim:49-52` |
| paginar | L1/R1, sem wrap | `ps3_main.nim:1499-1502`; `shipping_summary.nim:87-93` |

Input inválido: ignorado; movimento, ferramenta, loja e crafting ficam bloqueados
(`ps3_main.nim:1488-1504`). Retorno visível: contador `n/N` quando há mais de uma
página (`ps3_main.nim:1137-1143`) e `sfxCancel` ao fechar.

Fricções:

- **H1 (F9, baixa) "L1/R1 page" sempre aparece**, mesmo com uma página
  (`ps3_main.nim:1133-1136`), enquanto o contador só aparece com >1
  (`:1137-1143`). `ux_hints.pageHintApplies` já modela a condição.
- **H2 (F10, baixa) Fechar com Cross toca som de cancelamento**
  (`ps3_main.nim:1497`) e o rodapé usa "Cross/Circle close", vocabulário
  diferente de "Circle back" (loja/crafting) e "Circle cancel" (sono).
- **H3 (F14, baixa) O resumo é mostrado depois do save do novo dia**
  (`performSleep` salva em `ps3_main.nim:1400` e só então abre o resumo em
  `:1411`). Na vanilla a `ShippingMenu` entra na fila antes da `SaveGameMenu`
  (`Game1.cs:9121` vs `:9128`). É informativo e o dinheiro já foi creditado,
  mas o jogador não consegue revisar antes de a noite ser persistida.
- **Sem fricção:** paginação não vaza o L1/R1 para o mundo; o fechamento
  retorna antes de qualquer outra ação (`ps3_main.nim:1493-1498`).

## 3. Loja

Abrir: encarar o balcão e apertar Cross (`ps3_main.nim:1178-1206`,
`:1545-1568`). Estado em `gShopOpen`; helpers puros em `ui/shop_helpers.nim`.

| Ação | Botão | Código |
|---|---|---|
| navegar | Up/Down (held, repete) | `ps3_main.nim:673-680`, `:695-702` |
| quantidade | Left/Right (held, repete) | `ps3_main.nim:681-685`, `:703-706` |
| comprar/vender | Cross | `ps3_main.nim:686-688`, `:707-709` |
| trocar buy/sell | L1/R1 | `ps3_main.nim:689-693`, `:709-713` |
| sair | Circle (Triangle só em debug) | `ps3_main.nim:1444-1450` |

Input inválido: as compras falham com texto + `sfxCancel`
(`ps3_main.nim:643-654`) e a venda vazia com "Nothing to sell"
(`:659-662`); o cursor apenas trava nos limites.

Fricções:

- **P1 = F1 (P0, alta) O texto de erro é invisível.** `drawHud` desenha o aviso
  em `ps3_main.nim:2134-2149` **antes** de `drawShopMenu` (`:2187-2189`). Em
  720p o painel da loja ocupa y=130..590 (`:721-724`) e o aviso fica em
  y=556..586: coberto pelo fundo 88% opaco (`0xE0201810`, `:725-726`). "Not
  enough gold", "Inventory full", "Out of stock" e "Nothing to sell" nunca
  chegam ao jogador; só o som de cancelamento.
- **P2 = F2 (P0, alta) Cursor da venda limitado pelo estoque.** `clampShopCursor`
  sempre usa `gShopEntries.len` (`ps3_main.nim:612-618`), inclusive no modo de
  venda (`:694-713`), mas a lista desenhada é `inventory.slots`
  (`:764-782`), hoje 36 slots (`sim/items.nim:84`, `sim/model.nim:132`). Com
  estoque menor que 36, a maior parte do inventário é inalcançável; com
  estoque maior que 36, o loop de desenho indexa `slots[i]` fora dos limites
  (em device `--checks:off`, então é UB silenciosa). Correção: passar o tamanho
  da lista da pane ativa para o clamp.
- **P3 = F6 (média) A dica não mostra quantidade.** `ps3_main.nim:787-789` vs
  Left/Right em `:681-685`/`:703-706`. O catálogo já cobre
  `Left/Right quantity`.
- **P4 (média) Sem affordance para abrir a loja.** Só existe aviso de falha
  (`ps3_main.nim:584-598`); nada indica que o balcão é interativo.
- **P5 = F11 (baixa) Comentário mentiroso.** `ps3_main.nim:668-669` diz "Square
  toggles buy/sell panes"; o código e a dica usam L1/R1 (`:689-693`, `:709-713`,
  `:788`).
- **P6 (baixa) Quantidade a 60 Hz enquanto Left/Right seguram** (`:681-685`),
  sem repeat delay; fácil passar do valor desejado.
- **P7 (baixa) Painel de 760 px não cabe em 640.** `ps3_main.nim:721-722` gera
  x=-60 em 640x480; vários comentários tratam 640x480 como alvo legível
  (`ui/stamina_hud.nim:9` e `ps3_main.nim:2032-2033`).

## 4. Crafting

Abrir: Circle em qualquer lugar do mundo (`ps3_main.nim:1506-1510`).

| Ação | Botão | Código |
|---|---|---|
| navegar | Up/Down | `ps3_main.nim:863-883` |
| paginar | L1/R1 | `ps3_main.nim:875-880` |
| craftar | Cross | `ps3_main.nim:883-884` |
| fechar | Circle (Triangle só em debug) | `ps3_main.nim:1455-1463` |

Input inválido: receita sem ingredientes, inventário cheio e receita
desconhecida geram `sfxCancel` + status (`ps3_main.nim:848-860`); falta de
receitas conhecidas gera aviso ao abrir (`:822-831`). A lista mostra
`Ready`/`Missing` por linha e `x/y` dos ingredientes (`:920-945`), o que é bom.

Fricções:

- **C1 = F1 (P0, alta) O resultado do craft é invisível.** `drawCraftMenu` roda
  em `ps3_main.nim:2190-2191`, depois de `drawHud`; o painel 760x560 ocupa
  y=80..640 (`:890-893`) e cobre o aviso em y=556..586. "Crafted X", "Missing
  ingredients" e "Inventory full" (`:849-860`) não aparecem; sobra o som.
- **C2 = F5 (P1, médio-alto) Circle como atalho de crafting.** No mundo Circle
  abre crafting (`ps3_main.nim:1506-1510`; `platform/ps3/main.c:144-147`), mas
  em todo modal Circle é voltar/cancelar. Na vanilla de controle, Y/Triangle
  abre a aba de crafting (`Game1.cs:13420-13436`) e B/Circle é o botão de
  menu/cancelar (`Game1.cs:13379-13384`). O port inverte o significado e não
  mostra dica no mundo.
- **C3 (baixa) "L1/R1 page" sempre**, mesmo com ≤7 receitas (`ps3_main.nim:791-795`,
  `:946-949`).
- **C4 (baixa) Comentário diz que o relógio continua** (`ps3_main.nim:863-865`),
  mas `shouldTimePass` congela tudo com modal aberto (`:1300-1307`).
- **C5 (baixa) Sem scrollbar e cursor trava nas pontas** sem feedback
  (`ps3_main.nim:797-803`).

## 5. Diálogo

Abrir: Cross encarando NPC (`ps3_main.nim:452-535`, `:1545-1564`). Só Cross
avança (`:1145-1176`).

| Ação | Botão | Código |
|---|---|---|
| fast-forward da página | Cross | `ps3_main.nim:1154-1158` |
| próxima página / fechar | Cross | `ps3_main.nim:1159-1176` |
| cancelar | nenhum em release; Triangle em debug | `ps3_main.nim:1431-1439` |

Input inválido: ignorado. Retorno visível: typewriter, contador `n/N` e
"Cross >>" quando a página terminou (`ps3_main.nim:1044-1054`).

Fricções:

- **D1 = F8 (média) O fast-forward é indiscoverable.** A dica "Cross >>" só
  aparece com a página inteira revelada (`ps3_main.nim:1044-1054`), mas Cross
  já adianta o texto enquanto digita (`:1154-1158`). Quem espera não sabe que
  pode acelerar.
- **D2 = F10 (baixa) `Cross >>` é o único rodapé sem verbo**; "Cross next"
  alinharia com loja/crafting.
- **D3 (baixa) Sem cancelar em release.** É fiel à vanilla: B não fecha diálogo
  e nem abre o menu (`CanShowPauseMenu` exige `!dialogueUp`, `Game1.cs:13447-13455`;
  `Game1.cs:13379-13384`). Mas num port sem pause menu, Circle não fazer nada
  precisa ser explicado pela dica; Triangle fechar só em debug é inconsistente.
- **D4 (baixa) Só Cross avança.** Vanilla também aceita o botão de usar ferramenta
  durante diálogo (`Game1.cs:12973`).
- **Sem fricção:** NPCs congelam durante o diálogo via `shouldTimePass`
  (`ps3_main.nim:1300-1307`, `:1352-1356`). Retrato/face continua lacuna
  conhecida, fora do escopo de input.

## 6. Barra de stamina

Desenho em `ps3_main.nim:2029-2076`; política pura em `ui/stamina_hud.nim`.

| Aspecto | Estado | Vanilla |
|---|---|---|
| visibilidade | sempre com `maxStamina > 0` | `Game1.cs:14497-14531` desenha incondicionalmente |
| cor | lerp vermelho→verde | `Utility.getRedToGreenLerpColor` (`Game1.cs:14520`) |
| esgotado | texto `EXHAUSTED` se `stamina <= 0` | ícone se `player.exhausted` (`Game1.cs:14526-14530`) |
| número | nunca | só no hover do mouse (`Game1.cs:14516-14519`) |

Fricções:

- **T1 = F7 (média) Grandeza só por cor.** Sem número e sem marcador de
  fração, jogadores com daltonismo perdem a magnitude até o texto `EXHAUSTED`.
  Como o hover da vanilla não existe no pad, o port precisa de outra saída
  (número curto ou ticks na barra).
- **T2 (baixa-média) Sem aviso de stamina baixa.** Vanilla treme a barra
  enquanto `staminaShakeTimer > 0` (`Game1.cs:14507-14511`); o port só reage em
  zero com texto estático (`ps3_main.nim:2067-2076`). Um pulso ou som perto de
  zero ajudaria.
- **T3 (baixa) Desmaio sem pré-aviso.** Acontece e só depois reporta
  (`ps3_main.nim:1309-1341`), como `Game1.cs:6452`. Paridade, mas o relógio de
  2:00 não tem aviso além do HUD de hora.
- **Sem fricção:** fração e cor clampam no piso `-15`
  (`ui/stamina_hud.nim:20-48`), o mesmo predicado do pass-out
  (`Game1.cs:6452`).

## 7. Transversais

- **X1 = F1 (P0)**: aviso sempre antes dos modais no `sdvFrame`
  (`ps3_main.nim:2187-2199`). Afeta loja, crafting, diálogo e shipping.
- **X2 = F3 (P1)**: o mundo não tem cursor nem linha de contexto. Ao encarar
  NPC, cama, porta ou balcão não há "Cross talk", "Cross sleep" etc. A vanilla
  tem cursor/highlight de interação; o port só tem o aviso de falha. O catálogo
  `ux_hints` já define `flowWorld` para essa linha.
- **X3 = F15 (baixa)**: a dica de volume imprime teclas do teclado de teste
  ("arrows, X/V", `ps3_main.nim:2128-2130`) enquanto todas as outras usam nomes
  do pad. O mapeamento real está em `platform/ps3/main.c:264-326`.
- **X4 (baixa)**: `AGENTS.md` e comentários de `ps3_main.nim` assumem Triangle
  disponível; em release ele é zero (`platform/ps3/main.c:155-162`).

## 8. O que já está correto

- Nenhum modal aceita o mesmo press que o abriu: sono retorna em
  `ps3_main.nim:1583`, loja/crafting/diálogo retornam após abrir
  (`:1509-1510`, `:1564`), e `use`/`craft` são edge-triggered
  (`platform/ps3/main.c:138-147`).
- Fechar qualquer modal consome o botão antes de devolver o pad ao mundo
  (`ps3_main.nim:1448-1451`, `:1458-1461`, `:1477-1481`, `:1493-1498`).
- O relógio e os NPCs congelam com modal aberto (`ps3_main.nim:1300-1307`,
  `:1352-1356`), como `Game1.shouldTimePass` (`Game1.cs:9277-9301`).
- A paz do relógio é restaurada ao fechar (o mesmo tick não avança duas vezes).

## 9. Recomendações de correção, em ordem

1. **F1** (P0, pequeno): extrair o bloco de aviso e desenhá-lo depois dos modais,
   antes do fade. Sem isso, todo erro de loja/craft é mudo na prática.
2. **F2** (P0, pequeno): fazer `clampShopCursor` receber o tamanho da lista da
   pane ativa (estoque no buy, `inventory.slots.len` no sell).
3. **F4** (P1, pequeno): edge-trigger ou repeat delay no toggle Yes/No do sono.
4. **F3** (P1, médio): linha de contexto no HUD usando `ux_hints.flowWorld` e
   variantes por alvo (talk/shop/sleep/door).
5. **F5** (P1, pequeno/médio): no mínimo mostrar "Circle craft" no mundo; se o
   debug liberar Triangle, remapear o atalho para o botão que a vanilla usa.
6. **F6/F8/F9/F10** (P2/P3, pequenos): migrar os rodapés para `ux_hints`, com
   `pageHintApplies` e dica de fast-forward durante a digitação.
7. **F7** (P2, médio): número curto de stamina ou marcadores de quartil na barra.
