# Pedido de orçamento indicativo · Instalações da moradia T2 em Pataias

Bom dia,

Estamos a estudar uma moradia térrea para arrendamento de longa duração na zona de Pataias, concelho de Alcobaça. Tem 84,82 m² úteis, dois quartos, uma casa de banho e lavandaria. A estrutura é em aço leve e ainda não escolhemos o terreno.

Podem orçamentar um ou mais dos seis lotes abaixo? Pedimos fornecimento, instalação e ensaios discriminados. Digam que cálculos ou projetos faltam.

Anexamos a planta A101, as folhas M101, M102, E101, E102 e E103, os mapas `services.csv`, `electrical.csv`, `board.csv`, `cables.csv` e `rainwater.csv` e as zonas reservadas `housing-m3-zones.csv`. Os comprimentos vêm do modelo e não incluem desperdício nem ligações.

## Lote A · Eletricidade e telecomunicações

| Elemento no estudo | Quantidade |
|---|---:|
| Quadro de entrada, de encastrar, com 36 módulos | 1 |
| Grupos de circuitos | 15 |
| Pontos de luz, dois no exterior | 10 |
| Interruptores | 7 |
| Tomadas, uma no armário de telecomunicações | 15 |
| Ligações de equipamentos | 13 |
| Tubagem elétrica, 20, 25 e 32 mm | 186,8 + 61,0 + 11,8 m |
| Cabo elétrico ao longo dos percursos, sem folga | 402 m |
| Rodapé técnico oco de 20 × 80 mm, com separador | 54,2 m |
| Armário de telecomunicações | 1 |
| Pontos de dados e TV, com cabo sem uniões, três deles juntos na sala | 7 |
| Tubagem de telecomunicações, 20, 25 e 40 mm | 40,9 + 43,3 + 8,3 m |

As 13 ligações são para placa, forno, exaustor, frigorífico, máquina de lavar loiça, máquina de lavar roupa, aquecedor de água, dois ventiladores, ar condicionado na sala e nos dois quartos e aquecimento na casa de banho.

**É uma proposta, sem cálculo elétrico.** A folha E103 indica disjuntores, secções e módulos de partida. Confirmem ou corrijam e cotem à parte:

1. Terra, proteções, potência a contratar, projeto se necessário, ensaios e certificação.
2. Alimentação das três unidades de ar condicionado. Está prevista na unidade interior. Digam se o modelo a exige na exterior.
3. Comando das duas luzes exteriores e classe de proteção dos pontos no exterior e na casa de banho.
4. Regras ITED aplicáveis, entradas da rua e da cobertura e modelo do armário. Reservámos 450 × 600 × 130 mm, com tomada. O interior deve ter 100 mm livres.
5. Campainha, detetores de fumo e outros pontos que considerem necessários.

Os dois ventiladores têm circuito próprio, para continuarem ligados quando o inquilino desliga outros circuitos.

Os cabos correm acima do teto, descem entre os montantes e ligam as tomadas pelo rodapé técnico. As uniões ficam nas caixas dos próprios aparelhos, sem caixas escondidas. Indiquem a proteção dos cabos, a separação entre energia e dados e a ocupação dos tubos partilhados.

## Lote B · Água e esgotos

| Rede | Comprimento |
|---|---:|
| Água fria, 16, 20 e 25 mm | 2,0 + 13,4 + 0,6 m |
| Água quente, 16 e 20 mm | 0,6 + 13,2 m |
| Esgoto, 40, 50 e 110 mm | 0,6 + 10,2 + 1,9 m |

1. Isolamento da água quente e fria, fixações, válvulas de corte por zona e ensaio de pressão.
2. Travessias da laje, pendentes, ventilação e acessos de limpeza dos esgotos. As mangas têm de estar colocadas antes da betonagem.
3. A ligação ao ramal público fica por definir até haver terreno.

## Lote C · Águas pluviais enterradas

Tubo de 110 mm com 13,9 m, dois ralos abertos no pé dos tubos de queda e duas caixas de visita. A folha M102 mostra o percurso. A descarga final depende do terreno. Indiquem preço por metro para eventual prolongamento.

## Lote D · Água quente e ventilação

1. **Água quente.** O estudo considera uma bomba de calor de 150 litros na lavandaria, num espaço de 560 × 700 mm. Confirmem capacidade para três a quatro pessoas, ruído, caudal de ar, condensados e acesso para substituição. Cotem uma alternativa mais simples.
2. **Extração.** Prevemos condutas independentes de 100 mm na casa de banho e na lavandaria e de 125 mm no exaustor, com 4,82 m no total. As três descarregam no exterior.
3. **O desvão é fechado e aquecido.** Nenhum equipamento pode descarregar ou captar ar nele. A extração protege a cobertura contra condensação, por isso pedimos funcionamento contínuo ou controlado por humidade, difícil de desligar pelo inquilino.
4. Indiquem caudais, entradas de ar nos quartos e sala, passagem de ar pelas portas, potência média, ruído e limpeza.

## Lote E · Climatização, com duas soluções

| Solução | Descrição |
|---|---|
| 1 · Simples | Uma unidade de ar condicionado na sala e aquecimento elétrico fixo nos quartos e casa de banho |
| 2 · Completa | Unidades de ar condicionado na sala e nos dois quartos, com aquecimento elétrico na casa de banho |

Para comparar, usem 10,3 °C como temperatura média do mês mais frio, paredes com 80 mm de EPS e lã mineral no interior, painel de cobertura de 80 mm e vidro duplo. Indiquem as cargas por divisão, potência, consumo anual estimado, ruído, condensados, posição das unidades exteriores e manutenção anual. A folha M104 mostra a solução 2, com cada unidade exterior encostada à parede da respetiva unidade interior e o tubo de condensados até ao chão. Na solução 1, os mesmos pontos dos quartos servem o aquecimento elétrico.

## Lote F · Instalações preparadas em oficina, como alternativa

As paredes podem chegar em painéis, com tubos, caixas e cabos já montados. Queremos comparar este método com a instalação corrente em obra. Anexamos `cables.csv`, `wall-panels.csv`, `service-frames.csv` e as folhas E101 e M103 desta versão.

| Elemento | Quantidade |
|---|---:|
| Pontos elétricos nos painéis | 35 |
| Pontos de telecomunicações nos painéis | 7 |
| Luzes e ventiladores suspensos do teto | 10 |
| Quadros técnicos de água, na casa de banho e na lavandaria | 2 |
| Alçapão no teto da lavandaria, de 600 × 600 mm | 1 |
| Uniões de água em obra | 11 |
| Ligações de esgoto aos tubos deixados na laje | 5 |

1. Cotem caixas, tubos e guias montados em oficina, com o quadro e o armário já ligados e ensaiados no painel da entrada.
2. Os cabos passam em obra, antes de fechar o teto e o rodapé. Indiquem se algum circuito ganha em usar fichas de instalação, com preço à parte.
3. Cotem os dois quadros técnicos já ensaiados à pressão. Todas as uniões devem ficar visíveis ou acessíveis, sem uniões dentro de paredes fechadas.
4. Indiquem a tolerância dos esgotos na laje e o acoplamento que permite corrigir pequenos desvios.
5. Indiquem quem ensaia em oficina, quem volta a ensaiar em obra e quem certifica a instalação completa.

## Em todas as propostas

Agradecemos preços sem IVA, com a taxa de IVA indicada em cada linha. A casa destina-se exclusivamente a arrendamento habitacional, com renda até 2 300 € por mês. Para fornecimento com instalação em regime de empreitada, indiquem se aplicam a taxa de 6% da verba 2.42.1 da lista I do Código do IVA.

Indiquem prazo, garantia, assistência local, peças de substituição, validade e exclusões. Os furos nos perfis de aço são feitos em fábrica. Digam o mais cedo possível se precisam de mudar percursos ou diâmetros.

Obrigado.
