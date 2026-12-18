> **Histórico / obsoleto.** Este documento é o bootstrap original do port
> (renderer `ps3_rsx2d`, MVP limitado a Farm + FarmHouse) e é mantido apenas
> como registro do processo. O estado atual está em `README.md` (escopo) e
> `AGENTS.md` (regras, arquitetura e comandos); a definição de pronto está em
> `docs/ACCEPTANCE.md` e a auditoria de lacunas em
> `.opencode/plan/GAP_ANALYSIS.md`. O texto abaixo não foi reescrito.

## Trilha 0 — Extração de especificação a partir da decompilação

*Objetivo: transformar o código C# em documentos de spec que você possa consultar sem abrir o ILSpy.*

## Escopo atual (MVP)

Decisões fechadas para a primeira versão jogável:

| Decisão | Valor |
|---|---|
| Alvo de execução | RPCS3 primeiro |
| Versão de referência | Stardew Valley 1.6.15.24356 |
| Escopo do MVP | Farm + FarmHouse/cama + shipping bin |
| Fora do MVP | Town, Pierre, NPCs, minas, pesca, festivais, multiplayer, Steam |
| FPS | 60 como meta; 30 como fallback |
| Simulação | passo fixo em 60 Hz, independente do FPS de render |
| Save | round-trip com o PC desde o início |
| Renderer | `ps3_rsx2d`, expandido junto com o port |
| Idioma | inglês apenas |
| Mods | nenhum no MVP |
| Distribuição | sem assets originais; usuário fornece a instalação |

### Contrato de fidelidade

“Mais próximo possível” significa, em ordem de prioridade:

1. **Dados iguais** — IDs, preços, receitas, fases de crop, regras de máquina, schedules, eventos e mapas.
2. **Simulação igual** — ordem de update, timers, colisão, RNG e progressão.
3. **Save compatível** — o PC abre o save do port e o port abre o save do PC.
4. **Apresentação equivalente** — ordem de camadas, animações, música, SFX e composição visual.
5. **Adaptações inevitáveis** — gamepad, resolução/TV, streaming de assets, áudio convertido e ausência de multiplayer.

O port não precisa reproduzir a implementação interna do C#; precisa reproduzir o comportamento observável.

### Estratégia de save round-trip

O save do MVP não deve tentar entender todos os sistemas de uma vez. A abordagem é:

1. Parsear o XML completo.
2. Preservar nós e atributos desconhecidos.
3. Expor visões tipadas apenas para os dados que o MVP controla: Farm, FarmHouse, inventário, dinheiro, crops, objetos e shipping bin.
4. Escrever o XML de volta sem descartar o que ainda não foi implementado.
5. Validar com saves reais 1.6.15: PC → port → PC.

Isso permite compatibilidade desde cedo, mesmo antes de Town, NPCs, minas ou eventos existirem.

### Critérios de aceitação do MVP

- O mesmo cenário em 30 e 60 FPS termina com o mesmo horário, crops, inventário, dinheiro e estado de máquinas.
- Save do PC abre no port; save do port abre no PC.
- A Farm renderiza com a ordem visual essencial do original.
- Loop completo: acordar → andar → usar ferramenta → plantar → regar → dormir → colher → vender.
- Sem crash e sem stutter grave no RPCS3.

---

- [ ] **0.1** Catalogar todas as classes de `StardewValley/` por “peso de port”: o que é lógica pura (fácil), o que depende de MonoGame (médio), o que depende de XACT/Skia/Steam (difícil ou descartável).
- [ ] **0.2** Extrair a árvore de `NetFields` de `Farmer`, `GameLocation`, `NetWorldState` e `FarmerTeam` apenas como **inventário de estado**, não como protocolo de rede. Isso vira a lista de campos que o save XML e o runtime do port precisam carregar.
- [ ] **0.3** Documentar a sequência exata de `Game1._update` e `Game1.DrawWorld` (README §4.6/§4.7) como uma lista ordenada de passes. O port precisa reproduzir a **ordem**, não a implementação.
- [ ] **0.4** Extrair a tabela de `isCollidingPosition` (README §5.6) em pseudocódigo com todas as branches: mapa, NPCs, animais, projéteis, construções, furniture, terrain features, água. Essa é a função que mais vai consumir tempo de reimplementação.
- [ ] **0.5** Documentar o ciclo de vida de `GameLocation` (`resetForPlayerEntry`, `resetSharedState`, `resetLocalState`, `UpdateWhenCurrentLocation`, `DayUpdate`) como uma máquina de estados de localização.
- [ ] **0.6** Extrair a especificação de `Crop`/`HoeDirt` (fases, regrowth, fertilizante, paddy) e de `Object`/machine (`minutesElapsed`, `DayUpdate`, `heldObject`) em tabelas de dados.
- [ ] **0.7** Documentar o formato de save XML a partir do `SaveGame.getSaveEnumerator`/`getLoadEnumerator` e do repositório `stardewsavestructures` (que tem árvores de saves 1.5.6 e 1.6.8). O port precisa saber ler o save original.
- [ ] **0.8** Documentar o formato XNB a partir do código do MonoGame (`Texture2DReader`, `SoundEffectReader`) e das ferramentas existentes (`xnbcli`, `StardewXnbHack`). O port vai escrever um parser próprio; a spec é o código do MonoGame.

**Critério de saída:** você consegue abrir uma função do port e responder “onde está a spec disso?” sem abrir o C#.

---

## Trilha 1 — Toolchain e ambiente de build

*Objetivo: compilar e rodar “hello triangle” em Nim no RPCS3 antes de qualquer código de jogo.*

- [ ] **1.1** Montar ambiente Linux nativo ou WSL2 Ubuntu 22.04/24.04 para o cross-build.
- [ ] **1.2** Verificar a instalação existente do **PS3DK** em `/opt/ps3dev` (e o `env.sh` do `ps3_rsx2d`). O PS3DK já traz cross-compiler PPU, newlib e PSL1GHT; não reinstalar por cima de uma instalação funcional.
- [x] **1.3** Validar o toolchain com um sample C nativo: compilar, gerar `.self`, rodar no RPCS3. Sem isso, nada abaixo é confiável. Validado com `rsx2d_sample.fake.self`.
- [ ] **1.4** Configurar o Nim para usar o cross-compiler do PS3. O Nim compila para C; você precisa definir um `--cc` que aponte para `powerpc64-ps3-elf-gcc` e um `--os` customizado (provavelmente `--os:standalone` com um `system/` próprio, ou um OS target novo).
- [ ] **1.5** Escrever um `config.nims` ou `nim.cfg` de cross-compilação que:
  - injete `-mcpu=cell` (ou equivalente para o PPE),
  - linke contra `libsysbase`/`libgloss` do newlib do PS3,
  - produza um ELF que o `make_fself` do PSL1GHT converta em `.self`.
- [ ] **1.6** Portar/adaptar o mínimo do `system/` do Nim para o PS3: `alloc`, `dealloc`, `memcpy`/`memset`, `write` para debug (via `sysUtil` ou `printf` do newlib). O newlib do PS3 já fornece `_sbrk_r`, `_write_r`, `_read_r`, então o Nim pode usar o alocador do newlib em vez de implementar um.
- [ ] **1.7** Decidir o modelo de memória **agora**:
  - `--mm:arc` para lógica de jogo (determinístico, sem pausas de GC, mas vaza ciclos).
  - `--mm:none` para sistemas de tempo real estrito (render, áudio), com pools manuais.
  - **Nunca `refc`/`orc`** em um jogo de 256 MB com frame budget.
- [x] **1.8** Fazer um “hello world” em Nim que escreva numa tela de debug ou no stdout do RPCS3. O frame-builder Nim escreve `Nim ILP32` na tela do sample.
- [x] **1.9** Validar o **`ps3_rsx2d`** no RPCS3: compilar o sample C existente, gerar `.self` e confirmar sprite/quad/textura antes de criar o shell Nim do jogo. Confirmado por captura de pixels em 60 e 30 FPS.
- [ ] **1.10** Validar input de gamepad (botões e analógicos) via PSL1GHT.
- [ ] **1.11** Configurar um pipeline de build reproduzível (script + Makefile/Nimble task) que gere `.self` e faça deploy no RPCS3.

**Critério de saída:** um `.self` em Nim que abre no RPCS3, desenha um sprite via `ps3_rsx2d` e lê o controle.

---

## Trilha 2 — Runtime de jogo em Nim (camada de plataforma)

*Objetivo: ter as abstrações de plataforma que o jogo vai usar, sem depender de C#/MonoGame.*

- [ ] **2.1** Usar e expandir o **`ps3_rsx2d`** como renderer 2D por sprite batching.
  - O RSX tem um caminho 2D separado do 3D, e alternar entre eles é caro. Mantenha o jogo inteiro no modo 2D.
  - Batch por textura (atlas) para minimizar state changes.
  - Ordenação de draw calls por camada (background, objects, characters, front, always-front).
  - As lacunas atuais do `ps3_rsx2d` estão na Trilha 2R; estabilize-as antes de integrar o jogo.
- [ ] **2.2** Implementar **carregamento de textura**: parser de PNG (libpng já está nos portlibs do PS3DK) → upload para VRAM via RSX. Ou usar um formato de textura comprimido próprio para reduzir I/O.
- [ ] **2.3** Implementar **áudio** com `cellAudio`:
  - O caminho canônico é `cellAudioCreateNotifyEventQueue` + `cellAudioSetNotifyEventQueue` + `cellAudioAddData`.
  - Mixer próprio (PPU): resample para 48 kHz float32 estéreo, mixagem de N canais.
  - Decodificador de áudio: WAV primeiro, depois Vorbis/MP3 se necessário (`minimp3` é mencionado como viável no PS3).
- [ ] **2.4** Implementar **input** abstraído: gamepad (PS3) mapeado para as ações do jogo (ferramenta, inventário, menu, movimento). O jogo original assume teclado/mouse; você vai precisar de um esquema de controle equivalente.
- [ ] **2.5** Implementar a camada de **vídeo, flip e timing de frame**.
  - **2.5.1 `videoConfigure`**: encapsular `videoGetState`, `videoGetResolution` e `videoConfigure` (`PS3DK/sdk/include/sysutil/video.h`). A configuração cobre resolução, formato de buffer, aspecto e pitch.
  - **2.5.2 Flip**: encapsular `cellGcmSetFlipMode` (`PS3DK/sdk/include/rsx/gcm_sys.h`) com `GCM_FLIP_VSYNC` como modo estável padrão. `GCM_FLIP_HSYNC` deve ser tratado como modo de sincronização alternativo, **não** como sinônimo de 30 Hz.
  - **2.5.3 Modos 60/30**: 60 FPS = apresentar a cada vblank com VSYNC; 30 FPS = apresentar a cada segundo vblank (frame gate), mantendo VSYNC. Só tentar um modo de saída real de 30 Hz se `displayMode.refreshRates` anunciar `CELL_VIDEO_OUT_REFRESH_RATE_30HZ` e o teste em RPCS3/hardware confirmar.
  - **2.5.4 Medição de tempo**: usar `clock_gettime(CLOCK_MONOTONIC)` (resolução de microssegundos no PS3DK) para o delta real do loop. Usar `cellGcmGetLastFlipTime`/`gcmGetVBlankCount` apenas para diagnóstico e pacing de apresentação.
  - **2.5.5 Troca em runtime**: alternar 60 ↔ 30 em um limite seguro de frame, sem recriar o contexto gráfico; resetar estado de flip/buffers quando necessário.
  - **2.5.6 Diagnóstico**: exibir frame time, tempo de simulação, FPS de render e contagem de passos fixos; permitir overlay de debug sem alterar a lógica.
- [ ] **2.6** Implementar **VFS** (virtual file system): ler do diretório de instalação do homebrew (onde o usuário vai colocar o `Content/` extraído) e do diretório de saves.
- [ ] **2.7** Implementar **logging de debug** via `sysUtil` ou saída serial, porque não há console.

**Critério de saída:** um mini-demo em Nim que carrega um atlas de sprites, toca um WAV, lê o controle, alterna 60 ↔ 30 FPS em runtime e mantém a mesma velocidade de simulação nos dois modos.

---

## Trilha 2R — Expansão do `ps3_rsx2d`

*Objetivo: transformar o renderer atual em uma base confiável para o Stardew, sem reescrever o port em cima de uma API incompleta.*

Estado atual em `../ps3libs/ps3_rsx2d`:

- inicializa RSX, `videoConfigure` e `GCM_FLIP_VSYNC`;
- framebuffers, flip e command list;
- quatro passes fixos (`FILL_RECT`, `BLEND_RECT`, `TEXTURED_QUAD`, `TEXTURED_QUAD_UI`);
- duas texturas independentes (cena e UI);
- limite de 8192 comandos/quads por frame;
- bindings Nim.

Antes de usar no jogo:

> **Status:** 2R.1–2R.6 e 2R.8 foram implementados e validados no `ps3_rsx2d`. O renderer preserva a ordem de submissão em runs contíguos compatíveis, oferece 8 atlas e scissor por comandos de estado; permite y-sort, camadas intercaladas e recorte sem abrir mão do batching de comandos adjacentes. O sample Nim validou o scissor no RPCS3 a **59,99 FPS**. O CRT compacto, PS3DK dividido e Nim ELF64+ILP32 continuam validados conforme descrito abaixo.

- [x] **2R.1** Corrigir o ABI do binding Nim. O `ps3_rsx2d_fb` em C tem `width/height/id/ptr/offset`; o `Fb` em Nim agora espelha esses campos, e retornos `int` do C usam `cint` no Nim.
- [x] **2R.2** Adicionar API de apresentação:
  - `ps3_rsx2d_set_presentation_hz(30|60)`;
  - `ps3_rsx2d_set_flip_mode(GCM_FLIP_VSYNC|GCM_FLIP_HSYNC)`;
  - `ps3_rsx2d_present()` com frame gate para 30 FPS (segundo vblank);
  - troca em runtime sem recriar contexto.
- [x] **2R.3** Adicionar ordenação por camada/grupo de desenho. `ps3_rsx2d_draw()` preserva a ordem de submissão em runs contíguos compatíveis, em vez da ordem fixa `fills → blends → sprites → UI`; captura no RPCS3 confirmou o frame Nim/UI em 60,02 FPS.
- [x] **2R.4** Resolver alpha de sprite. `TEXTURED_QUAD_ALPHA` usa o atlas de cena com cutout por shader e alpha constante para fades/sombras — caminho validado no RPCS3 a 60,00 FPS. `TEXTURED_QUAD` legado permanece opaco para compatibilidade; o cutout é de 1 bit, limitação documentada do caminho RSX/RPCS3.
- [x] **2R.5** Suportar múltiplas texturas/atlas. Há 8 slots de atlas; slots 0/1 preservam cena/UI, e 2–7 são carregados por `ps3_rsx2d_set_texture_slot()`. O slot é codificado nos bits altos de `kind`, sem quebrar o ABI do comando; o sample Nim confirmou o slot 2 no RPCS3 a 60,00 FPS.
- [x] **2R.6** Adicionar clipping/scissor para mapas, menus e listas roláveis. `SET_CLIP` e `RESET_CLIP` são comandos de estado na command list; cada run registra seu scissor, portanto o recorte também respeita ordem de camada. O sample Nim recortou o atlas do slot 2 no RPCS3 a 59,99 FPS.
- [x] **2R.7** Validar o limite de 8192 quads. `rsx2d_sample_stress` submete exatamente 8192 sprites texturizados em um único run, cobrindo o command buffer e o maior vertex buffer; o RPCS3 manteve **59,99 FPS** sem falha. A cena Farm real continua como teste de aceitação quando o MVP existir; por ora não é necessário aumentar buffers nem dividir este batch.
- [x] **2R.8** Criar sample Nim com sprite, texto, toggle 30/60 e captura de pixel no RPCS3. O frame-builder Nim desenha um sprite, retângulo e texto; o sample C hospedeiro chama `present()`, SELECT alterna a cadência e as capturas em RPCS3 confirmaram 60,08/29,95 FPS.

**Critério de saída:** sample Nim com sprite e texto, alternando 60 ↔ 30 em runtime, ordem de camadas controlada e frame time consistente no RPCS3.

---

## Trilha 3 — Parsers de formato (XNB, save XML, Data)

*Objetivo: ler os dados originais do jogo (que o usuário já possui) sem redistribuir assets.*

- [ ] **3.1** Escrever um **parser de XNB** em Nim.
  - O XNB é um container com header `XNB`, versão, flags de compressão, e um ou mais readers (`Texture2DReader`, `SoundEffectReader`, `SpriteFontReader`, etc.).
  - O código de referência é o `ContentReader`/`Texture2DReader` do MonoGame (open source).
  - Tratar compressão LZX/LZ4 se o arquivo estiver comprimido (o Stardew usa XNB comprimido; ferramentas como `xnbcli` fazem unpack).
- [x] **3.2** Escrever a base de um **parser de save XML** em Nim. O núcleo host `src/stardew_ps3/save_xml.nim` mantém o DOM completo e devolve bytes idênticos quando não há alteração; já expõe `player` (nome/dinheiro/local), data e uma mutação de dinheiro que preserva estruturalmente nós/atributos desconhecidos. Fixtures reais 1.6.15 ainda precisam ser adicionadas quando o usuário fornecer saves.
  - O save é XML não comprimido (versões antigas podem ter zlib; o README §9.2 documenta o primeiro byte `0x78`).
  - Mapear os nós principais: `player`, `farmhands`, `locations`, `worldState`, `team`, `friendships`, `specialOrders`.
  - O repositório `stardewsavestructures` tem árvores de exemplo para 1.5.6 e 1.6.8; use como fixture de teste.
- [ ] **3.3** Escrever um **parser de Data/\*.json** (ou o formato que o jogo usa pós-1.6; os DTOs estão em `StardewValley.GameData`).
  - O jogo 1.6 usa JSON para `Data/Objects`, `Data/Crops`, `Data/Machines`, etc. Esses são os arquivos que definem o conteúdo.
- [ ] **3.4** Escrever um **conversor offline** (ferramenta host, não no PS3) que:
  - pega os XNB originais do usuário,
  - extrai PNGs e metadados,
  - empacota num formato otimizado para PS3 (atlas + tabela de sprites + áudio em formato raw/ADPCM).
  Isso evita rodar o parser XNB no console (caro em CPU e memória).
- [ ] **3.5** Escrever um **serializador de save** em Nim que produza XML compatível com o jogo original. O objetivo é round-trip: PS3 salva → PC carrega.

**Critério de saída:** você lê um save real do Stardew no PC, extrai o mapa e o inventário, e escreve de volta um save que o jogo original aceita.

---

## Trilha 4 — Núcleo de dados do jogo (modelo de mundo)

*Objetivo: representar o estado do jogo sem gameplay ainda.*

- [ ] **4.1** Definir as structs/objetos de dados em Nim espelhando o **estado persistente** (não os métodos): `Farmer`, `GameLocation`, `Object`, `Crop`, `HoeDirt`, `NPC`, `FarmAnimal`, `Building`, `Furniture`, `TerrainFeature`.
- [ ] **4.2** Implementar o **mapa** como uma grade de tiles + camadas, carregado do formato extraído (não do `.tbin` diretamente no console; converta offline).
  - O `GameLocation` original usa xTile; você não precisa de xTile, precisa de uma grade com propriedades de tile (passable, water, etc.).
- [ ] **4.3** Implementar o **relógio e calendário**: estação, dia, hora (HHMM), clima. O tempo só avança se `shouldTimePass()`; no cliente multiplayer não avança (mas você não vai fazer multiplayer, então ignore isso).
- [ ] **4.4** Implementar o **inventário** (`Inventory`): 12 slots iniciais, 36 máximo, stacking, hotbar.
- [ ] **4.5** Implementar o **ItemRegistry** simplificado: resolução de IDs qualificados `(O)128` → tipo + dados. Você pode carregar `Data/Objects` offline e gerar uma tabela estática.

**Critério de saída:** você carrega um save e imprime no log “Farm, dia 5 de Spring, ano 1, 14:30, 12 objetos no inventário, 3 crops plantados”.

---

## Trilha 5 — Simulação de mundo e colisão

*Objetivo: o mundo “vive” — tempo passa, crops crescem, NPCs se movem, colisão funciona.*

- [ ] **5.1** Implementar `isCollidingPosition` em Nim, branch por branch, seguindo a spec da Trilha 0.4.
  - Comece pelo caso mais simples: player vs. tile impassable.
  - Adicione NPCs, animais, resource clumps, furniture, buildings (portas human/animal), water.
  - O modo `pathfinding: true` suprime side effects; você vai precisar dessa flag.
- [ ] **5.2** Implementar **A\*** para NPCs em grid 4-direções, usando a mesma colisão com `pathfinding: true`.
  - O jogo original usa listas estáticas de open/closed; no PS3, use arrays de tamanho fixo para evitar alocação.
- [ ] **5.3** Implementar o **ciclo de vida de localização**:
  - `resetForPlayerEntry`: aplica overrides de mapa (construções, upgrades de casa, Community Center).
  - `UpdateWhenCurrentLocation`: furniture, doors, debris, projéteis, terrain features.
  - `DayUpdate`: simulação diária (crops crescem, machines processam, animais produzem).
- [ ] **5.4** Implementar **crops** e **HoeDirt**: fases, regrowth, fertilizante, paddy water. A spec está em `Data/Crops` e no código de `Crop.cs`.
- [ ] **5.5** Implementar **objects e machines**: `minutesElapsed`, `DayUpdate`, `heldObject`, regras de output. Comece pelas machines mais simples (fornalha, preserve jar) antes das complexas (cask, crab pot).
- [ ] **5.6** Implementar **NPC schedules**: o NPC tem uma lista de pontos (tempo, localização, tile, direção); o pathfinding leva ele até lá. Comece com um NPC que anda de A para B no mesmo mapa.
- [ ] **5.7** Implementar **animais**: movimento no AnimalHouse, grazing, produção diária.

**Critério de saída:** um NPC anda até a praça, um crop passa de semente a colhível em 4 dias simulados, e o player não atravessa uma cerca.

---

## Trilha 6 — Player e gameplay loop

*Objetivo: o loop mínimo “plantar → regar → dormir → colher → vender”.*

- [x] **6.0** Implementar o **relógio de simulação** antes de qualquer gameplay.
  - Usar `deltaTime` real (segundos, via `clock_gettime(CLOCK_MONOTONIC)`) como entrada do loop, nunca `frameCount` para lógica de jogo.
  - Passo fixo de simulação (`fixedStep = 1/60 s` ou `1/120 s`) com acumulador; renderização pode ocorrer a 30 ou 60 FPS sem alterar a velocidade.
  - Limitar `maxFrameDelta` (por exemplo, 0,25 s) para evitar “espiral da morte” após pausas, breakpoints ou stalls.
  - Pausas, menus, eventos e fades devem congelar o acumulador corretamente.
  - Relógio do jogo, crops, máquinas, stamina, movimento, animações, clima e timers usam tempo simulado, não frames.
  - Teste de aceitação: rodar o mesmo cenário em 30 e 60 FPS e obter o mesmo horário, crescimento, posição, dinheiro e estado de máquinas após N segundos simulados. O núcleo host já testa 10 s a 30/60 Hz com os mesmos 600 ticks; os testes de cenário serão adicionados com a simulação Farm.
- [ ] **6.1** Implementar **movimento do Farmer**: input → velocidade → colisão → posição. Animações de walk/idle.
- [ ] **6.2** Implementar **uso de ferramentas**: enxada (cria HoeDirt), regador (water), machado (derruba tree), picareta (quebra rock), foice (corta grass).
  - O fluxo original é `Tool.use` → `GameLocation` action → `Object`/`TerrainFeature` reaction → drops/XP.
- [ ] **6.3** Implementar **plantar e colher**: segurar semente → usar na HoeDirt → criar Crop; colher → item no inventário → XP de Farming.
- [ ] **6.4** Implementar **dormir e novo dia**: deitar na cama → fade → `DayUpdate` global → save → fade de volta. O `NewDaySynchronizer` do original é para multiplayer; você só precisa da sequência linear.
- [ ] **6.5** Implementar **shipping bin**: colocar itens → no próximo dia, vender → dinheiro no team.
- [ ] **6.6** Implementar **menu de inventário** navegável por gamepad: grid de slots, seleção, uso, descarte.
- [ ] **6.7** Implementar **HUD mínimo**: toolbar (12 slots), relógio/data/dinheiro, barra de stamina/health.

**Critério de saída:** você joga um dia inteiro: acorda, planta 3 sementes, rega, anda até a cama, dorme, vê o dinheiro do shipping bin no dia seguinte. Repetir o mesmo cenário em 30 e 60 FPS deve produzir o mesmo estado simulado e a mesma duração de dia.

---

## Trilha 7 — Conteúdo e integração

*Objetivo: o jogo fica “com cara de Stardew”, não um protótipo._

- [ ] **7.1** Integrar o conversor offline (Trilha 3.4) no pipeline: o usuário aponta para a instalação do Stardew no PC, o conversor gera um pacote de conteúdo para PS3.
- [ ] **7.2** Carregar **sprites de personagens** (farmer, NPCs) e **tilesets** a partir do pacote convertido.
- [ ] **7.3** Implementar **eventos/cutscenes** no subset necessário: o VM de eventos tem dezenas de comandos; implemente só os que os eventos vanilla usam (movement, dialogue, fade, warp, give item). Considere traduzir eventos para um formato mais simples offline.
- [ ] **7.4** Implementar **diálogo e menus de loja**: caixas de texto, retratos, opções. O `ShopMenu` é data-driven; carregue `Data/Shops` offline.
- [ ] **7.5** Implementar **quests e special orders** no nível mínimo: o jogador aceita, completa, recebe recompensa. Não é necessário o sistema inteiro de objectives.
- [ ] **7.6** Implementar **áudio do jogo**: música por contexto (farm, town, mine), SFX (tool use, footsteps, menu). O original usa XACT; você vai usar seus próprios banks convertidos.
- [ ] **7.7** Implementar **save/load round-trip** de verdade: salvar no PS3, copiar o XML para o PC, abrir no Stardew original. Corrigir discrepâncias.

**Critério de saída:** um save do PS3 abre no PC e vice-versa; a farm tem os mesmos crops, o inventário está igual, o dinheiro está igual.

---

## Trilha 8 — Conteúdo avançado (opcional / pós-MVP)

*Objetivo: expandir cobertura de sistemas sem comprometer o núcleo.*

- [ ] **8.1** Minas e combate: geração de andares, monstros, armas, `damageMonster`, drops, XP de combat.
- [ ] **8.2** Pesca: `FishingRod` state machine, minigame da barra, seleção de peixe por localização/estação/clima.
- [ ] **8.3** Construções: carpintaria, placement, interiors instanciados.
- [ ] **8.4** Amizade, presentes, casamento (subset).
- [ ] **8.5** Festivais: mapas temporários, shops, eventos.
- [ ] **8.6** Skills, professions, mastery.

---

## Trilha 9 — Otimização e robustez

*Objetivo: rodar estável em 256 MB sem stutter.*

- [ ] **9.1** Instrumentar alocação: contar allocs por frame, por sistema. ARC é determinístico mas não gratuito.
- [ ] **9.2** Medir orçamento de memória por sistema (mapa, sprites, áudio, save). O PS3 tem 256 MB XDR + 256 MB GDDR3, mas o homebrew não tem acesso total a tudo.
- [ ] **9.3** Otimizar colisão e pathfinding: `doesTileHaveProperty` no original é caro; cache propriedades de tile numa struct compacta.
- [ ] **9.4** Otimizar render: reduzir draw calls, usar atlas maiores, evitar troca de textura por sprite.
- [ ] **9.5** Tratar **big-endian**: o PPE é big-endian. Qualquer dado binário lido de XNB/save que seja little-endian precisa de swap. O Nim tem `std/endians`; use consistentemente.
- [ ] **9.6** Tratar **alinhamento de DMA/SPU** se for usar SPU para algo (mixagem, decodificação). DMA fora de alinhamento “morre sem mensagem” no PS3.
- [ ] **9.7** Testar em RPCS3 e, se possível, em hardware real com CFW. O comportamento de timing e memória pode diferir.

---

## Trilha 10 — Empacotamento e distribuição

*Objetivo: o usuário consegue instalar e rodar sem ser você.*

- [ ] **10.1** Definir o layout de instalação: `.self` + pasta `Content/` convertida + pasta de saves.
- [ ] **10.2** Escrever um instalador/README que explique: “você precisa de uma instalação legítima do Stardew no PC; rode o conversor; copie o resultado para o PS3”.
- [ ] **10.3** Gerar `.pkg` (opcional) ou distribuir como homebrew pasta.
- [ ] **10.4** Definir o que **não** é distribuído: nenhum asset original, nenhuma DLL do jogo.

---

## Ordem recomendada de ataque (sem datas)

1. **T1.1–T1.3** (toolchain + sample C + `.self` no RPCS3).
2. **T2R** (estabilizar `ps3_rsx2d`: ABI Nim, 30/60, camadas, alpha, sample).
3. **T3.1–T3.4 + T4** em paralelo (conversor offline, save XML, modelo de dados headless).
4. **T1.4–T1.11** em paralelo com T3/T4 (Nim cross-compile, hello triangle, input).
5. **T5/T6** no PC headless (colisão, tempo, crops, machines, player loop mínimo).
6. **T2** completo no PS3 (render, áudio, input, VFS, apresentação).
7. **T7** (conteúdo e save round-trip) — o gate de “isso é Stardew?”.
8. **T8+** expansão.

---

## Riscos que podem inviabilizar partes do plano (e o que fazer)

- **XNB no console é caro.** Converta offline (T3.4); não tente parsear XNB no PPE em runtime.
- **ARC vaza ciclos.** Se você criar ciclos de referência (pai ↔ filho em árvores de cena), ou usa `--mm:orc` (pausas imprevisíveis) ou quebra os ciclos manualmente com `weak` pointers ou pools. A escolha precisa ser feita na T1.7 e mantida.
- **SPU não é “CPU extra” gratuita.** Usar SPU para lógica de jogo é sofrimento (256 KB de local store, DMA manual, sem acesso direto à RAM). Deixe SPU para mixagem/decodificação, se for usar.
- **Big-endian é uma fonte silenciosa de bugs.** Qualquer leitura de binário little-endian (XNB, possivelmente save comprimido) precisa de swap explícito. Teste com fixtures conhecidas.
- **Memória é o teto real, não CPU.** O RSX é capaz de 2D; o PPE é razoável; os 256 MB é que vão te forçar a streaming e a cortar conteúdo. Meça desde a T4.
- **`videoConfigure` não escolhe refresh rate.** No PS3DK consultado, ele cobre resolução/formato/aspecto/pitch; o refresh é uma capacidade do display (`refreshRates`). O modo 30 FPS deve ser implementado como política de apresentação, não como um campo mágico de configuração.
- **`GCM_FLIP_HSYNC` não significa 30 Hz.** HSYNC e VSYNC são modos de sincronização de flip. Para 30 FPS, apresente a cada segundo vblank (ou valide um modo de saída real de 30 Hz); não troque para HSYNC esperando metade da taxa.
- **Tempo por frame sem passo fixo acumula erro.** Use `deltaTime` + acumulador com `fixedStep`; não multiplique timers antigos por `dt` de forma indiscriminada nem mantenha lógica em `frameCount`. Limite o delta após pausas para não simular minutos de uma vez.

---

## Referências locais do PS3DK

- `../sources/PS3DK/sdk/include/sysutil/video.h` — `videoGetState`, `videoGetResolution`, `videoConfigure`; `videoConfiguration` contém resolução, formato, aspecto e pitch.
- `../sources/PS3DK/sdk/include/cell/cell_video_out.h` — `CellVideoOutDisplayMode.refreshRates` e `CELL_VIDEO_OUT_REFRESH_RATE_30HZ`.
- `../sources/PS3DK/sdk/include/cell/gcm/gcm_enum.h` — `CELL_GCM_DISPLAY_HSYNC` / `CELL_GCM_DISPLAY_VSYNC`; `CELL_GCM_DISPLAY_FREQUENCY_*`.
- `../sources/PS3DK/sdk/include/rsx/gcm_sys.h` — `gcmSetFlipMode`, `gcmSetPrepareFlip`, `gcmSetWaitFlip`, `gcmSetVBlankFrequency`, `gcmGetVBlankCount`, `gcmGetLastFlipTime`.
- `../sources/PS3DK/samples/gcm/hello-ppu-cellgcm-clear/source/main.c` — VSYNC + double buffering.
- `../sources/PS3DK/samples/gcm/hello-ppu-cellgcm-flip/source/main.c` — flip handlers, 4-buffer flip, back-pressure.
- `../sources/PS3DK/docs/posix-time.md` — `clock_gettime(CLOCK_MONOTONIC)` com granularidade de microssegundos e `nanosleep`.
- `../ps3libs/ps3_rsx2d/README.md` e `AGENTS.md` — arquitetura do renderer, passes, texturas, limitações do RPCS3.
- `../ps3libs/ps3_rsx2d/lib/include/ps3_rsx2d.h` — API C do renderer.
- `../ps3libs/ps3_rsx2d/nim/ps3_rsx2d.nim` — bindings Nim a serem corrigidos/expandidos.
- `../ps3libs/ps3_rsx2d/sample/main.c` — harness atual de 60 FPS no RPCS3.

Se você seguir até a Trilha 7 com o save round-trip funcionando, você já tem um “port” real: o jogo do usuário roda no PS3, com os dados dele, e ele pode voltar para o PC sem perder progresso. O resto é cobertura de sistemas.
