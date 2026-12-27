# Costing, VAT strategy & Portuguese RFQ specification

[Pilot overview](casa-patio-overview.md) · [LGS structure](lgs-structure.md) · [Envelope & MEP](envelope-and-mep.md) · [Fabrication & assembly](fabrication-and-assembly.md)

Part 1 covers Materia's Pataias cost-comparison workflow, the `PT04` stock-loss rule, `supplykit` purchasing reports, and the M3 savings / 6% VAT analysis. Part 2 consolidates the five active Portuguese trade enquiry drafts (replacing the separate `PATAIAS-*.md` files) for indicative quoting.

---

## Part 1 · Costing & procurement workflow

The [Portugal rate catalogue](../../buildingkit/catalogs/pataias-pt.tsv) holds 77 gross cost lines (EUR, incl. VAT) plus three assumptions (reserve %, unpaid crew hours, hourly time value). Around **82% of the budget consists of provisional allowances** rather than sourced supplier quotes.

### Compare designs in Materia or CLI

- **In Materia:** Open a copy of the house → **Quantities → Compare costs · Pataias** (`Load baseline`, `Replace baseline`, `Save rate template`, `Load rates`, `Export costs`). Both sides of a single export share the loaded rate catalogue.
- **Keep TSV schema intact:** UTF-8, tab-delimited, decimal points, keep header and first 5 columns, preserve every ID once. Put supplier/date/inclusions in `basis`.

```sh
house=aec/framingkit/examples/housing-t2.hxon
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --costs \
  --prices aec/buildingkit/catalogs/pataias-pt.tsv "$house" aec/framingkit/examples/housing-t2-z-roof.hxon
```

Scope boundaries: Finished house = packages 01 + (02 or 03) + 04–08. Funding = finished house + terrace + packages 09–10, then reserve once. Land, financing, carport, and abnormal site works remain excluded.

### Net vs ordered steel (`PT04` rule)

**Count stock loss exactly once — price net steel with `PT04`, or loss-inclusive steel without it.**

| Lines | Mass priced | Stock loss |
| --- | --- | --- |
| `PT02`, `PT03` | Net wall and cassette roof steel | `PT04` adds 5% |
| `PT75`, `PT76` | Net Z purlins, beams, and posts (fitted rate) | None added (`PT04` excludes this steel) |

When entering a quote that already includes stock loss (whole bars):
1. Divide total quoted steel cost for `PT02`/`PT03` by **net kg** and enter as the unit rate.
2. Set `PT04` factor to `0` (or `0.05 × net_kg_without_loss / steel_kg` for partial coverage).
3. Record this in `basis` and recompute if the model geometry changes.

`HousingStockLossTests` guards against accidentally double-counting loss when kg-priced lines are added or changed.

Other line-group notes: `PT17` (80 mm EPS), `PT31` (wool fill), `PT64`/`PT65` (140 mm EPS / 80 mm fill for W3), `PT66–68` (buried rainwater), `PT69` (raft edge), `PT70` (roof rim), `PT71` (electrical terminals), `PT72–74` (telecom), `PT75–77` (Z purlin roof). `PT33` still carries the 160 mm ceiling wool price — request the credit for 45 mm wool.

### SupplyKit purchasing reports

Apply a [supply catalogue](../../../core/supplykit/README.md) (e.g. [supplies.hxon](../../../core/supplykit/examples/supplies.hxon)) to generate shopping lists, compare against cost lines, and evaluate shared shipments for 1, 2, 5, and 10 houses:

```sh
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --shopping "$PWD/core/supplykit/examples/supplies.hxon" "$PWD/aec/framingkit/examples/housing-t2.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --offers "$PWD/core/supplykit/examples/supplies.hxon" "$PWD/aec/framingkit/examples/housing-t2.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --shipments "$PWD/core/supplykit/examples/supplies.hxon" "$PWD/aec/framingkit/examples/housing-t2.hxon"
```

Supported `per` measures include any cost-catalogue measure plus: `window_*` / `door_*` / `internal_door_*`, `fixture_*`, `device_*`, `light_inside` / `light_outside`, `wall_boxes`, `breaker_*` / `rcbo_*`, `residual_switches`, `cable_*_m`, `run_water_*_m` / `run_waste_*_m` / `run_electrical_*_m`, `water_outlets`, `water_tees`, `extract_runs`, `room_*`, `wall_base_m`, `wall_height_mm`. Set `contract = false` on items ineligible for 6% VAT.

### Reaching €110,000: 6% VAT & value-engineering summary

The baseline catalogue embeds **23% VAT**. Under Portuguese VAT Code **item 2.42.1 (List I)** (in effect since 1 July 2026, per [decree](https://files.diariodarepublica.pt/1s/2026/05/09700/0001400040.pdf) and [Ofício Circulado 25116/2026](https://info.portaldasfinancas.gov.pt/pt/informacao_fiscal/legislacao/instrucoes_administrativas/Documents/Oficio-Circulado-25116-2026.pdf)), construction contracts for residential rentals (≤€2,300/month, permit filed 25 Sep 2025 – 31 Dec 2029, first lease within 24 months, let ≥36 months in first 5 years, registered leases) can qualify for **6% VAT**.

| Scenario (T2 M3) | House | Funding w/ reserve |
| --- | ---: | ---: |
| Baseline, all 23% VAT | €132,858 | €179,965 |
| Self-assemble steel kit (23%), contract rest (6%) | €117,523 | €161,228 |
| Contract everything (6%), incl. steel erection | €117,613 | €161,331 |
| **Contract all (6%) + Z purlin roof + no wardrobes/appliances** | **~€107,640** | — |

Key takeaways (confirm tax qualification in writing with an accountant before signing):
- **At 6% VAT, self-assembly saves only ~€90 cash** (before unpaid hours) because material-only kit purchases stay at 23%. Prefer supply-and-erect contracts unless building for experience.
- **Lowest-harm cuts (at 23% / 6%):** omit fitted wardrobes (€2,200 / €1,896), omit appliances (€3,000, stays 23%), shorten house 600 mm (€2,704 / €2,330), omit 3 shade hoods (€960 / €827), white window frames (€339 / €292).
- **Do NOT cut:** raft edge, roof rim, airtight seals, continuous ventilation, insulation thicknesses, bathroom waterproofing, corrosion protection, gutters/drains, trial panel, engineering, or site supervision.
- **Top quote priorities (budgeted allowances):** Services/HVAC/DHW (€24,216), raft & groundworks (€15,724), steel kit (€15,078), kitchen/bath/wardrobes/appliances (€15,240), façade system (€12,444).

---

## Part 2 · Pedido de orçamento indicativo (PT) · Moradia T2 em Pataias

> Enquadramento comum a todos os lotes: moradia térrea para arrendamento de longa duração em Pataias, concelho de Alcobaça (ainda sem terreno definido). Planta de estudo **10,80 × 8,40 m** entre eixos (84,82 m² úteis), cobertura de duas águas a 20%, estrutura em aço leve. Terraço e estacionamento coberto excluídos. **Todas as medidas são indicativas (mm) e carecem de confirmação em obra antes do fabrico.**
>
> **Condições comuns a solicitar em todas as propostas:** preços unitários e totais **sem IVA**, com taxa de IVA por linha. Para fornecimento com montagem em regime de empreitada (renda ≤ 2 300 €/mês), indicar se se aplica a taxa de **6% (verba 2.42.1 da lista I do CIVA)** e que equipamentos ficam excluídos. Incluir prazo, garantia, peças de substituição, validade, exclusões e eventuais alternativas que reduzam custo sem perda de durabilidade.

### Lote 1–2 · Estrutura

*Anexos:* `cut-list.csv`, `machining.csv`, `kit-list.csv`, `wall-panels.csv`, `house.ifc` (e `roof-steel.csv` para madres Z; `service-frames.csv` e folha M103 para quadros técnicos).

| Lote | Opção | Entrega / âmbito de estudo |
| --- | --- | --- |
| Paredes | **1A** | Perfis soltos C90/U93 (int.) e C150/U153 (ext.) 1,5 mm, cortados/furados/marcados · 217 peças · 548 m · 1 529 kg |
| Paredes | **1B** | 23 painéis abertos de oficina com placa exterior de 12 mm (9 int. só aço) |
| Paredes | **1C** | 23 painéis c/ EPS 80 mm, rede, acabamento ext., porta de entrada e 6 janelas · ~4 610 kg (1 622 kg aço) |
| Paredes | **1D** | Como 1C + lã mineral e gesso cartonado nas zonas fora das faixas de acesso · ~5 390 kg (máx. 6,08 × 3,00 m, ~800 kg) |
| Cobertura | **2A** | Treliças leves C90S41 1,5 mm · 604 peças · 1 147 kg |
| Cobertura | **2B** | Madres Z150 × 2,0 mm galv. (69,1 m · 336 kg) + vigas/pilaretes IPE 160 (182 kg) + C90 × 0,84 mm teto (49,0 m · 61 kg) · 579 kg |
| Opcionais | **O1 / O2 / O3** | O1: painel de ensaio 3,68 × 3,00 m + amostra de junta 600 mm · O2: 2 quadros técnicos água/esgoto (23 + 17 kg) · O3: módulo WC ~2,1 × 2,7 m |

Pedir **fornecimento** e **fornecimento e montagem** em separado (plus desconto conjunto paredes + cobertura), discriminando projeto de estabilidade, fabrico (classe/proteção/peso faturado), ancoragens/nivelamento, transporte/grua e fecho de juntas. Perguntar: limites máx. de fabrico/transporte/grua; janelas montadas em oficina e garantia de estanquidade; bobina vs barra (12 010 mm poupa ~195 kg em 2A); formatos aceites e exemplo de etiqueta/lista; prazos.

### Vãos (caixilharia e portas)

*Anexos:* A101, A201, A501, `openings.csv`, `opening-installation.csv`.

| Ref. | Qtd. | L × A (mm) | Solução base |
| --- | ---: | --- | --- |
| D01 | 1 | 1000 × 2100 | Entrada, painel opaco ocre, passagem útil ≥ 770 mm |
| D02 | 1 | 1800 × 2100 | Correr para terraço, 2 folhas c/ vidro duplo |
| W01, W02, W06 | 3 | 1200 × 1200 | Oscilo-batentes, vidro duplo transparente |
| W03, W05 | 2 | 1200 × 1400 | Oscilo-batentes, quartos |
| W04 | 1 | 600 × 600 | Oscilo-batente, translúcido (WC) |
| D03–D06 | 4 | 900 × 2100 | Portas interiores brancas, 1 folha (lote separado) |

- **Opções de preço (base: aros exteriores grafite):** O1 aros brancos; O2 aros brancos + janelas só de abrir; O3 aros brancos + W02 de correr (2 folhas); O4 série/material mais económico equivalente.
- **Pedir:** composição vidro (reserva 24 mm), Uw, fator solar, ar/água/vento, passagem útil, viabilidade folha oscilo-batente 1 200 mm, compatibilidade W02 c/ torneira.
- **Instalação:** parede 12,5 + 153 + 12 + 80 + 6 mm; folga 10 mm; grampos ≤ 600 mm + fitas int./ext. + bandeja drenagem; peitoris 20 mm (projeção 40 mm); soleiras D01/D02 sem degrau (−6 mm, 2% queda, junta 76 mm à laje ext.); **opcional:** 3 palas fixas (1 000 / 1 200 / 1 800 × 600 mm).

### Envolvente (cobertura, fachada e águas pluviais)

*Anexos:* A201, A401–A403, `roof-panels.csv`, `wall-boards.csv`, `roof-moisture.csv`. Casa exterior: 11 149 × 8 749 mm. Pedir **fornecimento** e **montagem** separados.

- **Lote A · Painel de cobertura (ref. Alaço C5-1000 ou equiv.):** PIR 80 mm grafite, 24 un. × 4 666 mm (111,98 m² enc.; 107,75 m² úteis), cumeeira 11,55 m, remates laterais 18,66 m; último painel cortado a 549 mm. Perguntar: delta 60/100 mm + U; cor clara vs dilatação grafite; vão máx./sucção (apoio nominal 850 mm); **corte da chapa interior sobre a parede**; cumeeira c/ espuma + fecho interior estanque + remate exterior; estanquidade ao ar.
- **Lote B · Fachada ETICS/EPS:** EPS 80 mm (113,61 m²) + acabamento lavável claro (114,64 m²), placa ext. 12 mm + barreira vento/fitas (118,10 m²), **fecho topo parede/cobertura** placa estanque 12 mm + EPS 80 mm (13,07 m², cotar à parte), retornos vãos (27,70 m). Confirmar homologação sobre aço leve, rede reforço impacto, perfil arranque, andaimes.
- **Lote C · Base, beirados e pluviais:** impermeabilização + XPS 60 mm + revestimento bordo laje (39,14 m / 18,90 m²), tábua beirado grafite 20 mm (18,79 m²), forro horizontal 12 mm (8,14 m²), caleira 150 × 100 mm (23,18 m, aba frontal mais baixa), 2 tubos queda Ø80 mm. Confirmar proteção XPS (−150 mm) e revestimentos p/ zona costeira.

### Serviços técnicos

*Anexos:* A101, M101, M102, M104, E101–E103, `services.csv`, `electrical.csv`, `board.csv`, `cables.csv`, `rainwater.csv`, `housing-m3-zones.csv` (+ `service-frames.csv` e M103 para oficina).

- **Lote A · Eletricidade e ITED:** quadro encastrado 36 mód. (15 circuitos), 10 luzes (2 ext.), 7 interruptores, 15 tomadas, 13 ligações equip., tubagem 20/25/32 mm (186,8 + 61,0 + 11,8 m), cabo ~402 m (s/ folga), rodapé técnico 20 × 80 mm c/ separador (54,2 m), armário ITED (450 × 600 × 130 mm, 100 mm livres), 7 tomadas dados/TV, tubagem ITED 20/25/40 mm (40,9 + 43,3 + 8,3 m). Confirmar projeto, terra/proteções, potência, alimentação AC (int. vs ext.), comando luzes ext., ITED, campainha e detetores de fumo.
- **Lote B · Água e esgotos:** fria 16/20/25 mm (2,0 + 13,4 + 0,6 m), quente 16/20 mm (0,6 + 13,2 m), esgoto 40/50/110 mm (0,6 + 10,2 + 1,9 m). Incluir isolamento, válvulas por zona, ensaio pressão, mangas na laje.
- **Lote C · Pluviais enterradas:** 13,9 m Ø110 mm, 2 ralos abertos, 2 caixas visita (+ preço/m adicional).
- **Lote D · AQS e ventilação:** bomba de calor 150 L na lavandaria (560 × 700 mm; + opção simples); 3 condutas independentes p/ exterior (2 × Ø100 + 1 × Ø125, 4,82 m total). **Desvão fechado e aquecido — extração contínua/higroregulada obrigatória.**
- **Lote E · Climatização (2 opções):** (1) AC só sala + elétrico quartos/WC; (2) AC sala + 2 quartos + elétrico WC (folha M104).
- **Lote F · Pré-fabricação (opcional):** 35 pontos elétricos + 7 ITED em painéis, 10 pontos teto, 2 quadros técnicos água ensaiados, alçapão 600 × 600 mm lavandaria, 11 uniões água e 5 esgotos em obra.

### Cozinha, eletrodomésticos e WC

*Anexos:* A101, M101, `services.csv`.

- **Lote A · Cozinha (em L, 2 400 + 2 400 × 600 mm = 2,88 m²):** 4 módulos 600 mm, 1 canto 600 × 600 mm, 1 lava-loiça 600 mm, 2 vãos placa/máquina loiça, 1 despensa 600 × 600 mm, espaço frigorífico 650 × 650 mm. Frentes laváveis, ferragens substituíveis, rodapé amovível, cortes protegidos, acesso a válvulas/sifão (160 × 160 mm).
- **Lote B · Eletrodomésticos (opcional, unitário):** placa elétrica, exaustor (Ø125 ext.), forno (sob placa), frigorífico, máquina loiça e roupa. Indicar dimensões e potências.
- **Lote C · WC e lavandaria:** base duche 1 000 × 900 mm (torneira eixos 150 mm, alt. 1 100 mm), lavatório c/ móvel 600 × 450 mm, espaço sanita 680 × 700 mm (**confirmar resguardo com folga de 31 mm**), espaço máquina roupa 620 × 700 mm.
- **Lote D · Impermeabilização e azulejo:** 20 m² — indicar sistema, cantos, ligação à base/ralo, contorno janela duche, selagem de tubos e garantia.
