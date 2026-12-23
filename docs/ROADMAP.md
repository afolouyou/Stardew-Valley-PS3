# Roadmap operacional

> **Nota (dez/2026):** este roadmap descreve o plano das primeiras semanas
> (estado de 2026-12-02) e está desatualizado como "plano ativo". O estado
> atual do port está em [`../README.md`](../README.md), as medições de aceite
> em [`ACCEPTANCE.md`](ACCEPTANCE.md) e os gaps de fidelidade restantes em
> [`FIDELITY_GAPS.md`](FIDELITY_GAPS.md). O histórico por waves continua em
> [`WAVE_TRACKING.md`](WAVE_TRACKING.md).

Este foi o plano ativo do projeto no início. O ciclo de trabalho era semanal:
uma semana termina com um resultado verificável, não apenas com módulos
parcialmente implementados.

## Regras de planejamento

- Cada objetivo tem escopo fechado, dono e critério de aceite.
- Toda regra nova de gameplay deve citar a decompilação 1.6.15 (`arquivo.cs:linha`).
- Mudanças em `sim/` precisam de testes host determinísticos.
- Uma entrega que toque PS3/RSX só está concluída após build e smoke test no
  RPCS3; `nimble test` sozinho não substitui esse gate.
- Há apenas uma device lane: nunca executar builds PS3 concorrentes.
- O backlog é reavaliado ao fim de cada semana. O próximo objetivo só é
  comprometido após o gate da semana atual.

## Estado de partida — 2026-12-02

O port já excede o MVP histórico Farm/FarmHouse. O `main` contém, entre outros:

- Farm, FarmHouse, Bus Stop, Town e SeedShop; warps e colisão oriundos do mapa;
- agricultura, ferramentas, recursos/litter, crafting e comércio;
- NPCs, schedules, pathfinding, diálogo e amizade;
- clima data-driven, festivais passivos e diálogo de festival;
- save XML conservador, RNG compatível e testes host;
- HUD/UI Fase 0 em commits locais após `origin/main`.

O risco imediato é técnico: a validação PS3 não é uma baseline confiável. O
trabalho de rewind do FIFO RSX está pendente e há alterações não commitadas de
investigação de furniture/texture padding. Elas precisam ser revisadas, não
sobrescritas.

## Semana 1 — baseline PS3/RPCS3 e integração da UI

**Status:** concluída em 2026-12-02. A baseline PS3/RPCS3 foi aceita; os
gaps funcionais encontrados no smoke foram transferidos para o próximo ciclo.

**Objetivo:** o estado integrado atual inicia no RPCS3 e permite validar o loop
já implementado sem depender de artefatos antigos.

### Entregas

1. Concluir ou descartar justificadamente a correção de FIFO/RSX e eliminar o
   erro de link `undefined reference to '__sync'`.
2. Revisar as alterações locais de furniture e padding de textura; manter só
   mudanças com causa, reprodução e teste definidos.
3. Criar uma build PS3 serializada a partir do código revisado.
4. Executar smoke test no RPCS3:
   - boot e carregamento de save;
   - Farm, FarmHouse, Bus Stop, Town e SeedShop;
   - HUD de hora/data/dinheiro;
   - diálogo, loja e crafting congelam o relógio;
   - NPCs renderizam, bloqueiam e caminham;
   - save cria e substitui o arquivo corretamente.
5. Executar `nimble test` e registrar o resultado, a revisão e o ambiente de
   validação.

### Critério de aceite

- `nimble test` verde;
- build PS3 compila e linka;
- o smoke test acima termina sem crash, corrupção visual crítica ou regressão
  de save;
- mudanças de fonte e renderer são commitadas ou explicitamente retiradas do
  escopo, sem artefatos de build usados como prova de validade.

### Resultado

- `nimble test` passou integralmente;
- release PS3 construiu e linkou com sucesso;
- o FIFO RSX permaneceu estável no RPCS3: nenhum `Dead FIFO` nem `possible
  desync` durante FarmHouse, Farm, Town, Bus Stop e SeedShop;
- a apresentação ficou em aproximadamente 60 FPS após cache da HUD;
- HUD validada no dispositivo: data/hora visíveis e hora em meia-brilho com
  crafting aberto;
- rotas Farm ↔ Bus Stop ↔ Town e Town ↔ SeedShop, crafting e save/reload
  foram exercitados sem crash.

### Gaps transferidos ao próximo ciclo

- a rota automática para o balcão `Buy General` da SeedShop era bloqueada
  pela colisão dos objetos da Farm mantidos em memória durante o warp;
  **resolvido e validado no RPCS3 na Semana 2**;
- nenhum diálogo foi aberto no smoke dirigido de Town; **resolvido e validado
  no RPCS3 na Semana 2**;
- o resumo de localização persiste `FarmHouse` após warps por design: em
  vanilla `Farmer.currentLocation` é `XmlIgnore`, e o port deriva o resumo dos
  campos de sono/home;
- o ciclo de dia, cama/sono, colisão de furniture/árvores, reset de NPCs e
  persistência completa de clima/RNG continuam no backlog técnico da Catadora.

### Responsabilidades

| Frente | Responsabilidade nesta semana |
|---|---|
| Arquitetura | FIFO/RSX, revisão de renderer e suporte à build |
| UI | apoiar a verificação da UI Fase 0 e corrigir somente regressões encontradas |
| Catadora | fornecer referências C# para lacunas que bloqueiem o smoke test |
| UX | definir checklist observável do fluxo de jogador no smoke test |
| Coordenação | serializar a device lane, integrar e decidir o escopo |

## Semana 2 — comércio, diálogo e renderização de NPC

**Status:** concluída em 2026-12-04.

**Objetivo:** tornar o percurso Town → SeedShop um slice jogável e apresentar
NPCs corretamente no mapa, sem regressão do renderer PS3.

### Entregas concluídas

- o parser aceita as chaves PascalCase do `Data/Shops` extraído; SeedShop carrega
  estoque real;
- Circle fecha a loja em release sem vazar para crafting ou para o mundo;
- warps internos usam as bordas do próximo `farmerBox`, permitindo sair do
  corredor da SeedShop;
- diálogo usa o nome interno do NPC para dados e amizade, deixando o
  `displayName` localizado apenas para UI;
- diálogo pagina linhas longas, remove códigos de exibição e não concede amizade
  extra na segunda conversa do dia;
- bloqueio, lookup de diálogo e reset diário de NPCs respeitam a location atual;
- UVs de atlas usam centros de texel, eliminando seams de tiles no RSX;
- o atlas de NPC foi repackado de `64x9536` para `128x4864`, com origem
  `atlasX/atlasY` explícita por personagem;
- testes host: 205 casos verdes; RPCS3 validou loja, crafting, Penny, Kent, HUD,
  farmer, seams de mapa, ~60 FPS e ausência de FIFO/desync.

### Gaps transferidos ao próximo ciclo

- a UI de loja/crafting ainda é funcional, mas não reproduz o chrome, ícones,
  descrições e scrollbar vanilla;
- respostas de diálogo (`$q/$r`), retratos e presentes continuam fora do slice;
- o ciclo de dia, cama/sono, colisão de furniture/árvores e persistência completa
  de clima/RNG permanecem no backlog técnico.

## Semana 3 — ciclo de dia e persistência

**Status:** em andamento. Recortes de sono, persistência, RNG diário e efeitos do
novo dia já têm gate RPCS3; shipping summary e pass-out continuam abertos.

**Objetivo:** vários dias consecutivos preservam progressão e aplicam as regras
que o port já modela.

### Recortes concluídos

- confirmação Yes/No de sono em `FarmHouse`, com pausa de relógio e input
  consumido (`25f6179`);
- persistência de `stepsTaken`, `dailyLuck`, flags de clima e
  `weatherForTomorrow`, sem reescrever save intocado (`095120d`);
- `hasMoved`, tile `Sleep` e `ShiftPositionForBed` da cama single, inclusive no
  reload de `FarmHouse` (`3702786`, `f0e93b1`, `5a7aa0b`);
- ordem de draws pré-weather e `dailyLuck`/forecast determinísticos (`dee84ee`);
- efeitos do novo dia: morte sazonal, remoção de crop não-wild no inverno,
  retenção de água por fertilizante e chuva aplicada somente após o crescimento
  (`379803f`);
- shipping summary: resumo da venda noturna capturado antes de esvaziar o bin
  (`b5b6b8d`), modal informativo sobre o novo dia (`207fe0e`) e leitura de
  `<category>` no loader, sem a qual tudo caía em "Other" (`b029edb`);
- pass-out e esgotamento: piso de stamina em `-15`, predicado
  `passOutDue` (`c64fb41`); desmaio warpa para a cama da FarmHouse antes de
  rodar o dia, como `performPassoutWarp` (`89b3fa0`); gatilho e troca de mapa
  no host de console (`b9e6121`);
- custo de desmaio real: `MaxPassOutCost` extraído do `Data/LocationContexts`
  do jogo (`Default = 1000`, `Island = 2500`) em vez de constante (`56b9650`);
- barra de stamina na HUD com as faixas `getRedToGreenLerpColor` e marcador de
  esgotado (`4cb3300`).

### Evidência RPCS3 dos efeitos diários

Build release em `379803f` mais uma build `--debug` só para dirigir o avanço de
dia com Triangle. Fixture de runtime em `build/ps3/run/save.xml` (fora do
repositório), restaurada ao final:

- Melon seco no verão: ficou na fase 0 e passou a `state=1`, provando que a
  chuva rega depois do crescimento;
- Melon já regado: avançou para a fase 1;
- Parsnip de primavera no verão: `dead=true` e mantido no solo;
- Parsnip de primavera no inverno: crop removido e solo preservado;
- forecast `Rain` promovido para o dia, forecast seguinte re-rolado;
- 60 FPS, sem `Dead FIFO` nem `possible desync`.

### Evidência RPCS3 do shipping summary

Build release em `b029edb`. Fixture com Parsnip 5x35, Wood 10x2 e Tuna 3x100
no `<shippingBin>` de raiz (é lá que a 1.6 serializa o inventário do bin):

- dinheiro 1334 → 1829, exatamente +495 uma vez, e bin esvaziado;
- painel lista os três itens e as categorias corretas — Farming 175, Fishing
  300, Other 20 — com Total 495, na ordem da `ShippingMenu`;
- relógio fica parado em 6:00 por 8 s com o painel aberto e volta a correr
  (6:10) depois de Circle;
- 60 FPS, sem `Dead FIFO` nem `possible desync`.

### Evidência RPCS3 do pass-out

Build release em `b9e6121`. Fixture de runtime com `stamina = -15` e boot na
Farm, para exercitar o gatilho, o warp entre mapas e o latch sem esperar o
relógio chegar a 2:00:

- desmaiou uma única vez e acordou na borda da cama da FarmHouse, não na tile
  do desmaio; save com `lastSleep` FarmHouse/(10,9) e posição (576,608);
- o dia avançou exatamente 1 (Summer 8 → 9) e continuou estável 6 s depois;
- stamina voltou a 270 (máximo) no novo dia;
- controle negativo com `stamina = -14`: nada acontece, o dia e a posição
  permanecem os mesmos;
- 60 FPS, sem `Dead FIFO` nem `possible desync`.

Segundo gate, build release em `4cb3300`, cobrindo o relógio real (`debug_start`
farm, nenhum input por ~14 min) e o custo:

- às 2:00 o dia virou sozinho (Summer 8 → 9), o farmer foi para a borda da cama
  da FarmHouse e a stamina voltou a 270;
- desmaio na Farm com 1334g cobrou 133g (`Min(1000, money/10)` do asset real),
  deixando 1201;
- barra de stamina: metade da barra em amarelo com 135/270; em `-5` vermelha e
  com o marcador `EXHAUSTED`; cheia desenhava barra verde só a partir de
  `a696a4e`, que alinhou o port ao `drawHUD` incondicional da vanilla;
- 60 FPS, sem `Dead FIFO` nem `possible desync` nas três execuções.

Limites registrados: mail de "found by someone" e hospital seguem fora do
recorte.

**Aceite:** save/reload após vários dias conserva os campos que o port possui e
o cenário determinístico reproduz o mesmo resultado.

## Semana 4 — máquinas de processamento

**Status:** entregue no host e validada no device (RPCS3).

**Recorte escolhido:** Furnace, Keg e Preserves Jar, em três etapas — modelo e
persistência, depois UI/UX, depois integração no console. Justificativa: valor
econômico imediato depois de crops e shipping, e reaproveita inventário, save,
calendário e HUD que já existem.

**Entregue**

- modelo e persistência: `sim/machines.nim`, `sim/model.nim`, `save_farm.nim` e
  `save_xml.nim` carregam/sincronizam o `<Object>` da Farm preservando o DOM;
- tempo: tick de 10 minutos por step de relógio e uma única passagem noturna
  (`calculateMinutesUntilMorning`, 1600 min de dia útil; 2:00 → 400) antes do
  day update, igual para sono e pass-out;
- dados: `tools/assetdump` emite `data/machines.json` (regras, triggers,
  outputs) e as flags por máquina; `content/machines.nim` lê o arquivo e
  `sim/machines.nim` só parseia `JsonNode`;
- UI/UX: `ui/machine_ui.nim` (fase, progresso, ETA, frame e source rect 16x32),
  `ui/machine_adapter.nim`, `ui/ux_machine.nim` (fluxo tipado, probes puros,
  `machineStatusNotice`) e o desenho/interação no `ps3_main` (slot 10 da folha
  Craftables, frame de trabalho por flag, coleta e carga via inventário);
- testes host: 315 verdes, incluindo checkout limpo sem assets além dos JSONs
  versionados.
- correções do teste manual: o tile da máquina na Farm agora é sólido
  (`movement.isTilePassable` consulta `machineIndexAt`, espelhando
  `GameLocation.objects`), então o farmer não atravessa o Furnace e o tile da
  frente alinha com a interação; a navegação de menus passou a usar bordas de
  press (D-pad segurado não rola mais a lista de crafting a 60 Hz); o farmer
  usa `autoRun` (velocidade 5), acumula o delta float de `Farmer.Position` e o
  atlas foi refeito com 3 frames de caminhada por direção e as linhas
  up/down corretas.

**Limites conhecidos**

- Preserves Jar: mecânica pronta, mas a tabela de produção fica vazia — os
  triggers usam tags derivadas de `Category` e saídas `FLAVORED_ITEM`
  (preserve, `preservedParentSheetIndex`, preço/cor), que exigem o pipeline de
  preserve ainda não implementado. Furnace e Keg são data-driven e completos.
- O sim ainda não grava `showNextIndex` a partir das flags `Data/Machines`; o
  renderer compensa lendo as flags, então a tela acerta, mas um save escrito no
  meio do trabalho difere do XML da vanilla.
- Gate de device (RPCS3, build release): validado com um pad virtual uinput
  ligado ao input Evdev do RPCS3. O Furnace bloqueia o tile (o farmer parou
  antes de entrar nele), o prompt "Load 5 Copper Ore into Furnace?" aparece,
  a carga consome as 5 unidades, o timer mostra "Copper Bar 20m left" com o
  estado aceso, a coleta entrega a barra no inventário e o save preserva o
  estado. Também validados: 660 px em 2,0 s (velocidade run 5), uma linha por
  toque no crafting mesmo com D-pad segurado por 1 s, e as quatro direções do
  sprite (frente, costas, lado esquerdo) com o walk cycle.

Frentes com dono de arquivo explícito para não colidir:

- Arquitetura B: `sim/machines.nim`, `sim/model.nim`, `save_farm.nim`;
- Arquitetura A: `sim/interaction.nim`, `sim/crops.nim`, `save_xml.nim`,
  `sim/types.nim` e a integração no console;
- UI B: desenho de máquina em `ui/machine_ui.nim`;
- UI A: `ps3_main.nim` e os `ui/*.nim` já existentes;
- UX A: fluxo de interação em `ui/ux_machine.nim`;
- UX B: catálogo de dicas em `ui/ux_hints.nim` e `docs/UX_AUDIT.md`;
- Catadora A: dados e o que falta no assetdump;
- Catadora B: mecânica e passagem de tempo.

## Fila técnica — refatorar o host do console

**Status:** na fila. Não iniciar em paralelo com máquinas.

`src/ps3_main.nim` acumulou boot, estado de localização, loop de input, warps,
áudio, NPCs e o desenho de todas as telas. É o maior risco de regressão hoje:
mudar um modal mexe no mesmo arquivo que trata save e warp.

Recortes, cada um sem mudar comportamento e com o teste host equivalente ao
estado atual:

1. **Modal e posse de input** — extrair o roteamento de qual tela possui o pad
   e pausa o relógio (diálogo, sono, shipping, loja, crafting) para um módulo de
   estado de modal.
2. **Desenho por tela** — `render/hud_draw.nim`, `render/dialogue_draw.nim`,
   `render/menu_draw.nim`, `render/machine_draw.nim`; o host passa a só emitir.
3. **Navegação de mundo** — localização atual, warp, spawn, rebind sazonal e
   retorno da FarmHouse para um módulo de fluxo de localização.
4. **Bootstrap** — carga de save, mapas, conteúdo, texturas e reconstrução do
   mundo em um módulo de boot.
5. **Host fino** — `ps3_main.nim` fica com os globals mínimos e os exports
   `sdv_init/tick/frame/shutdown`.

Regra que continua valendo depois da refatoração: `sim/` nunca importa UI,
render ou plataforma; módulos de aplicação podem importar sim e render.

## Backlog conhecido, sem compromisso

- inventories e menus completos;
- animais, máquinas, baús, furniture interativa;
- pesca, minas e combate;
- festivais ativos, cutscenes e eventos;
- mais locais, interiores e rotas de NPC entre mapas;
- validação em hardware PS3 real;
- otimização de memória, slots de textura e orçamento de comandos.
