# Pedido de orçamento indicativo · Estrutura de moradia T2 em Pataias

Bom dia,

Estamos a estudar uma moradia térrea para arrendamento em Pataias, concelho de Alcobaça. Queremos comparar perfis soltos com painéis de parede feitos em oficina, e duas soluções de cobertura. Conseguem orçamentar os lotes abaixo, mesmo que apenas alguns?

A planta mede 10,80 × 8,40 m entre eixos, com cobertura de duas águas com 20% de inclinação, seis portas e seis janelas. O terraço e o futuro estacionamento coberto ficam excluídos. A arquitetura e a estrutura estão em estudo, por isso este pedido serve apenas para estimar custos. Agradecemos que recalculem as quantidades no vosso sistema e indiquem as alterações necessárias.

## Lote 1 · Paredes

| Opção | Entrega | Quantidade do estudo |
| --- | --- | --- |
| **1A · Perfis soltos** | Perfis C e U cortados, furados e marcados | 217 peças · 548 m · 1 529 kg |
| **1B · Painéis abertos** | Estrutura montada em oficina, com placa exterior de 12 mm | 23 painéis |
| **1C · Painéis com exterior acabado** | Como 1B, com EPS de 80 mm, rede, acabamento exterior, porta de entrada e seis janelas | 23 painéis · 4 610 kg, dos quais 1 622 kg de aço |
| **1D · Painéis com interior parcial** | Como 1C, com lã mineral e gesso cartonado nas zonas sem fixações | 23 painéis · 5 390 kg |

Os perfis de estudo são C90/U93 nas paredes interiores e C150/U153 nas exteriores, com 1,5 mm. Em todas as opções de painel, os nove painéis interiores levam apenas aço. O maior painel mede 6,08 × 3,00 m e o mais pesado tem cerca de 670 kg em 1C e 800 kg em 1D, com porta e janela. A porta de correr do jardim é montada em obra. Estes pesos usam 40 kg/m² para portas e janelas. A lista `wall-panels.csv` indica dimensões, peso, centro de gravidade e posição de transporte de cada painel. Podem propor outra divisão.

Em 1D ficam por fechar, para acesso às fixações, os 600 mm inferiores, 300 mm junto a cada união e a zona acima do teto. Os tubos elétricos e as caixas são montados nos painéis em 1B, 1C e 1D, conforme `cables.csv`. Indiquem este trabalho numa linha própria.

## Lote 2 · Estrutura da cobertura

| Opção | Solução | Quantidade do estudo |
| --- | --- | --- |
| **2A · Treliças leves** | Perfis C90S41 de 1,5 mm, 604 peças | 1 147 kg |
| **2B · Madres Z** | Madres Z150 × 2,0 mm galvanizadas (69,1 m · 336 kg), vigas e pilaretes IPE 160 (182 kg) e perfis C90 × 0,84 mm para o teto (49,0 m · 61 kg) | 579 kg |

O painel de cobertura fica fora deste lote. As ligações da opção 2B ainda não estão definidas e devem ser incluídas na vossa proposta.

## Opcionais, com preço separado

- **O1 · Painel de ensaio.** Um painel exterior de 3,68 × 3,00 m com janela, conforme 1C, e uma amostra de 600 mm do painel seguinte para testar a junta.
- **O2 · Quadros técnicos.** Dois quadros com tubagem de água e esgoto e suportes de louças, montados e ensaiados à pressão em oficina. Ficam à frente da parede exterior, com 1,88 m na casa de banho e 1,38 m na lavandaria, 1,45 m de altura e 150 mm de profundidade. O estudo usa perfis C90 × 1,5 mm, com 23 + 17 kg de aço. Ver a folha M103 e o mapa `service-frames.csv`.
- **O3 · Casa de banho modular.** Módulo com cerca de 2,1 × 2,7 m em planta, a colocar com grua antes da cobertura. Pedimos apenas um valor indicativo e as condições de pavimento e ligações.

## Como apresentar o preço

Para cada opção, indiquem dois valores.

- **Fornecimento**, com entrega em Pataias.
- **Fornecimento e montagem**, incluindo elevação e escoramento provisório.

Se o preço das paredes e da cobertura baixar quando contratadas em conjunto, indiquem também esse valor.

Agradecemos linhas separadas para:

1. **Projeto de estabilidade e pormenorização**, com o nome do responsável e o que fica excluído.
2. **Fabrico**, com classe de aço, proteção anticorrosiva, peso líquido e faturado e desperdício.
3. **Fixações, ancoragens e nivelamento** sobre a laje, com a folga e a tolerância que exigem.
4. **Transporte, descarga e grua**, com o veículo previsto e as condições de acesso à obra.
5. **Fecho das juntas** entre painéis em 1B, 1C e 1D, indicando quem o faz.
6. **Preço sem IVA e taxa aplicada.** A casa destina-se exclusivamente a arrendamento habitacional, com renda até 2 300 € por mês. Indiquem se aplicam a taxa de 6% da verba 2.42.1 da lista I do Código do IVA, também à parte feita em oficina, e que documentos necessitam.

## Perguntas

1. Que comprimento, altura e peso máximos conseguem fabricar, transportar e elevar?
2. Montam as janelas em oficina? Quem garante a estanquidade depois do transporte?
3. Se fornecerem perfis soltos, trabalham a partir de bobina ou de barra? Barras de 12 010 mm permitem cortar quatro montantes de 2 997 mm e, na nossa simulação da casa com cobertura 2A, reduzem o aço comprado em cerca de 195 kg.
4. Que formatos aceitam? Podem enviar um exemplo de desenho, etiqueta e lista de peças?
5. Qual é o prazo de entrega, a validade do preço e o prazo de substituição de peças?

Obrigado.
