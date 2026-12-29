# Portuguese rules

This package compares an ArchKit house with Portuguese building rules and writes the working folder of a permit application. ArchKit does not depend on it, so another country can have a package of its own.

**It helps the people who sign. It does not replace them.** It covers part of each law, for a new single-family house up to T6. The least areas for a home are left out for a building with industrial, office or public rooms and no bedroom, living room or kitchen.

## Checks

`RuleResult.all(plan)` returns one row per comparison: what the model has, what the rule asks, and the law and article. Each row says `CUMPRE`, `NÃO CUMPRE` or `A VERIFICAR`, when the model cannot settle it.

| Source | What is compared |
| --- | --- |
| RTIEBT, Portaria 949-A/2006 | Voltage drop, points on a circuit, current in each cable |
| ITED manual, 4th edition | Outlets, main outlet group, cabinet, street and roof conduits |
| RGEU | Room areas, heights, shape and window area |
| DL 163/2006, as changed by DL 10/2024 | Door and corridor widths, turning space |
| Decreto Regulamentar 23/95 | Rainfall for region A, used by the gutter check |

The RGEU limits come from a secondary source. Compare them with the official text before relying on them.

`OesteClimate` is not a rule. It holds the design weather for the room heating and cooling loads.

Structure, energy, acoustics and fire safety are not checked. Their engineers do that work.

## Permit folder

Run from the Materia root. It needs `uv` for the draft `.docx` files (`materia.drawing.SheetPdf` writes the PDF/A-2b drawings directly in pure Haxe with no external runtime dependencies), and the target folder must not exist yet.

```sh
haxeon/scripts/haxeon run --project aec/framing/examples -- --submission-pt "$PWD/house.hxon" "$PWD/pedido" details.txt
```

Each project gets a folder with its PDF/A drawings, a draft report and a draft responsibility statement, in Portuguese. `indice.docx` lists the documents. `verificacao-interna` is for the team only: it holds the full checklist by Portaria 320/2026/1 and the results of the checks.

Everything is a draft. The authors complete the blanks, export the written pieces to PDF/A and sign them digitally. The location plan, survey, site plan, structural project and the other engineers' work are listed as missing.

The optional details file fills the title blocks and statements. Keep it out of the repository, because it holds personal details. Anything left out stays blank.

```text
requerente = Name of the applicant
morada = Address of the applicant
local = Address of the plot
data = 01/02/2027
coordenador = Name of the coordinator
autor.architecture = Name of the architect
autor.electrical = Name of the electrical designer
```

`obra`, `pedido` and `titulo` change the description of the work, the kind of application and the title on the drawings. The other authors are `structure`, `water`, `rainwater`, `landscape`, `telecom`, `thermal`, `fire`, `acoustic` and `hvac`.

## Changing a rule

Limits sit beside the check that uses them, with the law's title and edition in `Rule.hx`. The checklist is in `data/pieces.tsv` and the drawing vocabulary in `data/words.tsv`. A sheet belongs to a project through its `discipline`. Sheets with `"workshop"` stay out of the permit folder.
