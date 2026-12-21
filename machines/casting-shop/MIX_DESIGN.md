# Casting compound mix design

Engineering mix design, aggregate grading targets, mixing and batch plan, post-cure cycle, and
coupon qualification protocol for the epoxy-granite mill and hobber castings. The 5 mm aggregate
top size and the 5× wall / 3× passage design gates are declared in `CastingShopRecipe`. Compound
strength, modulus and maximum section/lift limits remain unqualified; supplier technical sheets
and the coupon tests below are still required. Regional purchasing options, retail pricing, and
supplier contacts are tracked separately in `materia-internal/procurement/casting-shop-sourcing.md`.

## Design target

- **Maximum aggregate size 5 mm** (graded 0–5 mm; decision 2026-10-28). This is the mix-design
  target; the wall and passage gates must confirm it against every casting before production.
  It replaces the earlier 8 mm target: the 2026-10-26 aggregate review found the hobber plinth's
  25 mm outer walls, and most other failures, sized for a 5 mm grain. Rampf's 140/5 grade has
  equal or better stiffness and strength than its 140/8B grade, at about 1 point more resin and a
  little more expansion (19.5 against 17 ppm/K). Going finer than 5 mm costs more resin, shrinkage,
  exotherm and expansion for no section we need.
- **Minimum wall or rib** 5 × 5 = 25 mm. **Minimum flow passage** 3 × 5 = 15 mm
  (`minimumPassageAggregateRatio` = 3). Rampf's datasheet for its own mineral casting grades gives
  the same pairing: 5 mm maximum particle with a 25 mm minimum castable wall (EPUMENT 140/5),
  8 mm with 40 mm, and 3 mm with 15 mm.
- **Steel cover:** at least dg + 5 = **10 mm** to mold, EPS or free faces. A steel face is
  either flush with a finished face (exposed, sealed to the mold) or behind full cover, never
  behind a thinner skin. **Separate insert assemblies:** clear spacing at least
  max(dg + 5, 4/3 dg) = **10 mm**. These adopt the aggregate terms from EN 1992-1-1 8.2 and
  ACI 318; they do not claim full reinforced-concrete code qualification.
- **Within one insert assembly:** its own anchors, flanges and threads are not
  15 mm flow passages. Open gaps fill with matrix fines. Recesses must open to
  bulk resin; narrow enclosed/dead-end pockets remain defects.
- **Resin** 9–12 % by mass, low viscosity, slow hardener. Packing decides most of the result:
  less resin beats a better rock.
- **Quartz aggregate first**, because it is widely available washed, dried and graded in
  bags. Commercial mineral casting expands at about 17–20 ppm/K (Rampf: 19.5 for the 5 mm grade
  we follow, 17 for 8 mm, 20 for 3 mm), well above steel's 11–12. The mismatch with the steel inserts
  falls with lower resin content and lower-expansion rock. Crushed basalt is the later bulk
  alternative for the coarse fractions (see below).
- **Design modulus 25 GPa until coupons are measured.** Structural and stiffness checks on the
  mill and hobber use this conservative DIY value, not a professional datasheet value.

## Expected performance against professional castings

The DIY column is an estimate from forum builds and typical behaviour, not a measurement.

| | Schneeberger (standard grades) | Rampf EPUSELF 140/8B (DIY kit) | Our mix (expected) |
| --- | --- | --- | --- |
| Modulus | 30–45 GPa, typically 40–45 | > 35 GPa | 25–35 GPa with good packing and vibration; under 20 GPa with poor packing |
| Density | 2.2–2.45 | ~2.3 | 2.1–2.3 |
| Resin content | very low, optimised many-fraction gradings | fixed by the kit | 10–12 % realistic, 9 % after tuning |
| Expansion | 11.5–14 ppm/K | ~17 ppm/K | probably 17–22 ppm/K |
| Damping (log. decrement) | 0.03–0.10 | 0.03 | similar or higher (more resin adds damping) |
| Compressive strength | 130–140 MPa | > 130 MPa | ~70–130 MPa |
| Consistency | certified per grade | factory-weighed | batch to batch unless weighing and drying are disciplined |

Where professionals are ahead:
- **Material:** optimised packing, aggregates dried and heated, metered mixing, vibration tables and
  controlled cure.
- **Precision:** rigid steel molds and insert fixtures, and mounting faces ground or replicated to
  micrometres.
- **Assurance:** datasheets and test certificates.

How we close most of the gap:
- **Geometry.** Thick, solid sections: 25 mm minimum walls, filled hobber bands, a solid hobber column.
  30 % less modulus is roughly 30 % less structural stiffness, which added section can win back.
- **Replication.** Inserts only need to land within about ±0.2–0.5 mm; the seat allowance and a
  replication compound copy a precision master.
- **Damping** is no worse.

What remains worse:
- **Thermal drift and insert stress.** At about 20 ppm/K against steel's 12, a 1 °C change over a
  600 mm rail span gives roughly 5 µm of differential strain. Keep the shop temperature steady, keep
  resin low, and later use basalt coarse aggregate. Insert anchor and ligament checks use the
  measured expansion.
- **Variability.** Weigh by mass, dry everything, mix to a fixed recipe, and cast a witness coupon
  with every pour.

Sources: [Schneeberger](https://www.schneeberger.com/en/products/mineral-casting/),
[techcon data](https://www.schneeberger.com/fileadmin/documents/downloadcenter/01_product_catalogues_company_brochures/05_Mineral_casting/2023_Flyer_techcon_A4_en.pdf),
[technical brief](https://www.schneeberger.com/fileadmin/documents/White_Paper_and_Technical_Briefs/Technical_brief_Mineral_Casting_Eliminating_Vibration_EN.pdf),
[eb-system data](https://www.eb-system.com/en/schneeberger-mineral-casting/technical-data/),
[brochure](https://promshop.info/cataloguespdf/docmineralcastingen.pdf), and the EPUSELF brochure
below.

## Packing

The aggregate forms a skeleton of touching grains, and the resin fills the gaps. Every gap is resin:
soft, high-expansion and shrinking. Grains of one size leave about 40 % empty space. Each smaller
fraction that fits the remaining gaps lowers it, down to 15–20 % for a well-graded blend.
Professionals blend many closely spaced fractions to a size curve (Fuller, Andreasen or
Funk–Dinger) and measure every blend.

Empty space after vibration, against the resin needed just to fill it (quartz 2.65 g/cm³, resin
1.1 g/cm³):

| Empty space | Resin by mass | Typical of |
| --- | --- | --- |
| 25 % | ~12 % | a simple 3–4 fraction mix |
| 20 % | ~9.5 % | a well-tuned 5–6 fraction mix (our target) |
| 15 % | ~7 % | professional gradings |

The resin also needs a thin film on each grain and a little extra to flow.

Optimising the blend needs only a bucket and scales:
1. Make 2–3 kg dry blends of the graded silica fractions plus filler, starting from the split below.
   Fill a container of known volume, vibrate, top up, level and weigh.
2. Empty space = 1 − bulk density / 2.65. Shift shares between fractions and repeat, keeping the
   blend with the least empty space. Typically that means slightly more fines than the Fuller curve
   (an exponent of about 0.35–0.45 instead of 0.5).
3. Only then add resin, and find the lowest content that still flows and compacts under vibration.

## Mix and quantities

Starting split of the aggregate by mass, from a Fuller curve (exponent 0.5) up to 5 mm. Tune it
with the packing and coupon tests.

| Fraction | Share of aggregate |
| --- | --- |
| 3–5 mm | 23 % |
| 2–3 mm | 14 % |
| 1–2 mm | 18 % |
| 0.3–0.6 mm | 15 % |
| 0–1 mm (fine) | 16 % |
| Filler below 0.1 mm | 14 % |

Quantities per casting, at 12 % resin (about 1 point more than an 8 mm grading), mix density 2,400 kg/m³ and 10 % for waste and leftovers:

| Casting | Wet mix | Aggregate incl. filler | Epoxy |
| --- | --- | --- | --- |
| Mill base | 165 kg (69 L) | ~160 kg | ~22 kg |
| Mill column | 100 kg (42 L) | ~97 kg | ~13 kg |
| Hobber plinth | 1,173 kg (489 L) | ~1,135 kg | ~155 kg |
| Hobber column | 70 kg (29 L) | ~68 kg | ~9 kg |
| **Total** | ~1.51 t | **~1,460 kg** | **~199 kg** |

Wet-mix masses are the four verified kits after the 5 mm thin-spot fixes (43b01a3d4, 2026-10-28).
Filled lightening spans and wider support lands added about 157 kg to the plinth. The hobber plinth
is a single pour of about 1.2 t, so the batch schedule (mixer capacity and working time) is a real
planning input.

## Aggregate and filler requirements

- **Primary aggregate (quartz/silica):** washed, oven-dried (< 0.1 % moisture), graded fractions
  covering 0–1 mm, 0.3–0.6 mm, 1–2 mm, 2–3 mm, and 3–5 mm. The 4–8 mm grade is no longer used
  because the design top size is 5 mm.
- **Later coarse alternative (crushed basalt):** stiffer and denser than quartz, with lower thermal
  expansion (~5–8 ppm/K vs. ~11–12 ppm/K for quartz), bringing the casting's expansion closer to
  the steel inserts. Must be washed and dried to under 0.1 % moisture. Switch only after a coupon
  comparison against the all-quartz mix.
- **Avoid:**
  - **Granite** unless the quarry supplies fresh, fine-grained, low-mica stone (mica creates weak
    planes; weathered feldspar absorbs moisture).
  - **Construction or river sand** (uncontrolled grading, clay/silt, arrives damp).
  - **Sea sand** (salt and shell fragments).
- **Filler (< 0.1 mm, ~145 kg total):** calcium carbonate passing 63 µm is the baseline filler,
  with an optional 2–4 % fine (~5 µm) carbonate addition tested for packing (too fine to be the
  whole filler share because its surface area dominates resin demand). Silica flour is slightly
  stiffer but is respirable crystalline silica; use it only with a P3 respirator and wet cleanup.
  The fines in the 0–1 mm sand may reduce the filler share needed; coupon tests decide.

## Epoxy binder requirements and reference systems

Choose the binder for viscosity and working time. Unfilled epoxies all have a modulus of about
2.5–3.5 GPa, so the resin's own stiffness barely changes the casting. Low viscosity allows less
resin, which is what sets stiffness, expansion and stability. Working time decides whether the
hobber plinth can be poured continuously.

Requirements:
- mixed viscosity under about 1,000 mPa·s, ideally 200–600;
- pot life of at least 45–60 minutes at shop temperature, with a slow hardener for the plinth;
- Tg or HDT of at least about 50–60 °C after post-cure;
- low cure shrinkage, solvent-free, and a datasheet that permits fillers.

Reference systems evaluated from manufacturer datasheets:

1. **Sicomin SR 8100 EVO** with SD 8822 (slow) or SD 8824 (intermediate)
   ([datasheet V0.9, 2025-09-15](https://sicomin.com/datasheets/sr8100evo_sd882x.pdf),
   [product](https://sicomin.com/en/epoxy-products/epoxy/infusion-rtm/sr-8100/)).

   | | SD 8822 (slow) | SD 8824 (intermediate) |
   | --- | --- | --- |
   | Mix ratio by weight | 100:31 | 100:22 |
   | Mixed viscosity at 20 °C / 30 °C | 340 / 150 mPa·s | 210 / 115 mPa·s |
   | Gel time, 1 mm film, 20 °C / 30 °C | 20 h 20 / 11 h 30 | 9 h 10 / 4 h 30 |
   | Tg2 | 97 °C | 88 °C |
   | Cast resin tensile modulus (24 h 40 °C / 8 h 80 °C post-cure) | 3.6 / 3.2 GPa | 3.3 / 3.0 GPa |
   | Cast resin flexural strength | 112–120 MPa | 109–112 MPa |
   | Compressive yield | 100–107 MPa | 90–100 MPa |

   - SD 8822 suits the 1.2 t hobber plinth (very low viscosity, long working time, slow heat
     release); SD 8824 suits the smaller castings for earlier demoulding. Bulk gel time of a filled
     mass is shorter than the film figure, but still hours.
   - Slow, high-Tg systems need post-curing (room-temperature cure, then 40–80 °C, e.g. 4 h steps
     at 40, 60 and 80 °C; at least 24 h at 40 °C as a practical minimum). Contains no CMR or SVHC
     substances.
2. **Resoltech 1050** ([catalogue excerpt](https://pdf.nauticexpo.com/pdf/resoltech/resoltech-1050/26759-92324.html),
   [datasheet excerpt](https://pdf.directindustry.es/pdf/resoltech/resoltech-1050/55297-425647.html)):
   - All six hardeners mix at 100:35 by weight and can be blended. Gel times per 70 mL at 23 °C:
     1059S 10 min, 1058S 26 min, 1056S 58 min, 1055S 2 h 38 min, 1054S 5 h, 1053S 14 h. Blending
     1056S with 1055S gives about 60–90 minutes for the plinth.
   - Mixed viscosity 205 mPa·s with 1053S; Tg up to 55–78 °C depending on hardener.
3. **Sikafloor‑161** ([datasheet](https://prt.sika.com/dam/dms/pt01/m/sikafloor_-161.pdf)):
   - 100 % solids, low viscosity quartz-mortar binder, 79:21 by weight, 300–400 rpm mixing. Dry
     heat resistance +80 °C for up to 7 days, +100 °C for 12 h.
   - Pot life ~50 min at 10 °C, 25 min at 20 °C, 15 min at 30 °C: viable for the smaller castings
     with 30 kg batches on a cool day, but too fast for the 1.2 t hobber plinth (exotherm risk).
4. **Other industrial candidates pending full datasheets:** Harzspezialisten 3550 / SKresin 3530,
   Breddermann E45GB, Aditya Birla CeTePox AM XP 340 and AM 3641. Avoid uncharacterised art/table
   deep-pour resins (no creep/modulus/Tg data) and high-viscosity flooring resins (> 10 Pa·s).

## Ready-made reference products and interface compounds

### Pre-metered mineral casting benchmarks

- **Rampf EPUSELF:** pre-metered containers (25–30 kg) of graded minerals, resin and hardener,
  mixed in the supplied bucket with a slow stirrer. Sold in three EPUMENT grades
  ([brochure](https://www.rampf-group.com/fileadmin/Downloads/RMA/Epuself-RAMPF-EN.pdf),
  [product page](https://rampf-group.com/en/products-solutions/details/epuself-1408)):

  | Grade | Max particle | Min wall | Modulus | Compressive | Flexural | Expansion | Damping (log. decrement) |
  | --- | --- | --- | --- | --- | --- | --- | --- |
  | 140/8B | 8 mm | 40 mm | > 35 GPa | > 130 MPa | > 30 MPa | ~17 ppm/K | 0.03 |
  | 140/5 | 5 mm | 25 mm | 35–40 GPa | 140–160 MPa | 35–45 MPa | ~19.5 ppm/K | 0.035 |
  | 130/3 | 3 mm | 15 mm | > 25 GPa | > 130 MPa | > 35 MPa | ~20 ppm/K | 0.038 |

  Density is about 2.3 for all three. The 140/5 grade matches our design target exactly and serves
  as the datasheet-backed benchmark for the coupon tests.
- **Rampf EPUMENT:** industrial benchmark (density 2.3–2.4, modulus 30–45 GPa;
  [brochure](https://freeman-japan.co.jp/wp-content/uploads/2021/09/Mineral-casting-EPUMENT-EN.pdf)).

### Interface and grouting compounds (not casting binders)

These are applied after cure for precision interfaces, joints and bushes:

- **Sikadur‑42:** three-part epoxy grout for machine base plates (base–column joint grout gap and
  under feet, not for castings;
  [datasheet](https://sgp.sika.com/content/dam/dms/sg01/6/sikadur-42-mp-normal.pdf)).
- **Diamant DWH 310 FL (#0795):** steel-filled replication epoxy (12–14 Pa·s mixed, 87:13 by
  weight, 50 min pot life, 18 h demould at 20 °C, shrinkage < 0.1 %, 165 MPa compressive, 8.7 GPa
  modulus, −20 to +80 °C; surfaces require roughening to Rt ~0.5 mm;
  [datasheet](https://diamant-polymer.de/en/wp-content/uploads/sites/2/DIAMANT_TD_DWH-310-FL_0795_EN_V1-1.pdf)).
- **Diamant EP-Flow:** self-levelling support grout (57 MPa compressive, 8.5 GPa modulus, 9:1 by
  mass, 60 min pot life, layers up to 100 mm; candidate beside Sikadur‑42).
- **Moglice / slideway replication compounds:** candidate for rail-seat replication alongside
  DWH 310 FL (see `machinekit/RAIL_MOUNTING.md`).

## Mixing and pouring

### Mixers

Use forced action. A drum concrete mixer tumbles the mix instead of shearing it, so a sticky,
low-slump resin mortar balls up and its fines stay unwetted.

| Use | Equipment | Batch |
| --- | --- | --- |
| Coupons, mill base, mill column, hobber column | Mixing drill of at least 1,400 W with a low gear (about 300–500 rpm) and a 140–160 mm double-spiral paddle, in a 60–90 L mortar tub | ~25–30 kg |
| Hobber plinth | Forced-action horizontal trough or pan mixer, about 80–120 L, filled to about half for resin mortar (shaft speed ~30–60 rpm, sealed shaft ends, bottom gate or tilting discharge) | ~60–80 kg |
| Plinth fallback | Two drill mixers in parallel, crew of three | 2 × 30 kg |

Any mixer used with epoxy:
- dedicated to resin;
- release agent on the trough before the first use;
- loaded to about half capacity with stiff mixes;
- never left with resin gelling inside. Clean it straight after the last batch: run a load of dry
  sand through to scour it, then wipe with acetone.

### Batches

- **Working time.** Each batch is mixed, placed and vibrated within about half the resin's pot life.
- **No cold joints.** Each layer is covered by the next batch before it gels. Every casting is one
  continuous pour.
- **Rate.** With batches weighed in advance, one drill mixer does a 30 kg batch about every
  7 minutes (about 250 kg/h); a pan or trough mixer about 500 kg/h. Mixing takes 3–4 minutes at low
  speed, scraping the tub.
- **Order.** Resin with hardener first, then filler and fine sand into a paste, then the coarse
  fractions.

| Casting | Wet mix | Drill mixer, ~30 kg | Trough or pan mixer, ~80 kg | Pour time |
| --- | --- | --- | --- | --- |
| Mill base | 165 kg | 6 × ~28 kg | — | ~45 min |
| Mill column | 100 kg | 4 × ~25 kg | — | ~30 min |
| Hobber column | 70 kg | 3 × ~23 kg | — | ~20 min |
| Hobber plinth | 1,173 kg | 40 × ~29 kg | 15 × ~78 kg | 2.5–3 h with a trough mixer or two drills; ~4.5–5 h with one drill |

The masses exclude waste. Prepare one extra batch's worth of dry kits per casting, and fill the
coupon moulds from the last batch. On the plinth, each 30 kg batch adds a layer about 18 mm deep,
so the surface stays wet; the crew is two mixing and one placing and vibrating.

### Preparation and equipment

- **Aggregate kits:** dry-blend each batch's aggregate into its own labelled bucket the day before,
  from dried material, and keep them sealed, warm and dry.
- **Resin and hardener:** weighed per batch into separate cups, never premixed.
- **Scales:** a platform scale (about 150 kg, ±50–100 g) for aggregate, and a bench scale (about
  5 kg, ±1 g) for resin, hardener and silane.
- **Compaction:** clamp-on external form vibrators (typical 3,000 rpm) for the molds, and a small
  vibrating table for coupons.
- **Shop:** a steady 18–25 °C during the pour and cure; thermometer and timer.
- **Log:** batch number, time, temperature and coupon number.
- **Protection:** nitrile gloves, goggles, and a P3 mask when handling filler.

These are the batch-schedule inputs the kits list as Pending: usable mixer capacity, mixing and
transfer time, and working time. They enter the shop recipe once the mixer and resin are chosen.

## Improving performance

Roughly in order of payoff:
1. **Packing** (see Packing). The biggest lever.
2. **Vibration.** Form vibrators or a table, pouring in layers. An unvibrated mix keeps air and
   needs more resin to flow.
3. **Bone-dry aggregate.** Under 0.1 % moisture; water ruins the bond. Aggregate at about 25–30 °C
   also lowers resin viscosity and improves wetting, but shortens the pot life.
4. **Silane coupling agent.** About 0.5–1 % of the resin weight, of an epoxy- or amino-functional
   silane (GPTMS or APTES). It bonds the resin chemically to the quartz and noticeably raises
   strength and moisture resistance. Professional systems use it.
5. **Mixing method.** Paste first, then coarse fractions; forced action, not a drum.
6. **Controlled cure, then post-cure.** Cure at a steady 20–25 °C, then post-cure as the resin's
   datasheet says (for example a few hours at 40–60 °C in an insulated tent). Post-curing raises
   heat resistance and reduces long-term creep.
7. **Basalt for the coarse fractions** later: stiffer rock, closer to steel's expansion.
8. **A witness coupon from every batch**, so a weak batch shows up.

Items 1–4 together can probably move the mix from about 25 GPa to over 30 GPa, into EPUSELF
territory.

## Post-cure

### Cycle

1. Cure in the mold at a steady 20–25 °C until the casting has gelled and can be demoulded.
   SR 8100 EVO with SD 8822 is slow, so expect days for the plinth.
2. Demould, then post-cure the casting on its own. Sicomin allows the cycle to continue after
   demoulding, which keeps the EPS, glues and release coatings out of the heat. Stand the casting
   level on its planned foot positions, because warm resin is softer and a badly supported casting
   can creep into a twist.
3. Ramp at about 5 °C per hour to 40 °C and hold for at least 24 h. Optional further steps follow
   the resin datasheet: for SR 8100 EVO, 4 h each at 40, 60 and 80 °C. The 80 °C step needs a PIR or
   rock-wool enclosure; the XPS box below stays at or below 60 °C.
4. Cool at about 5 °C per hour inside the closed box, back to near room temperature, before any
   precision work.
5. Log time and temperature on the casting surface and on a witness coupon cured beside it. The log
   goes in the pour's shop record.

### Enclosure

A knock-down box of 40 mm XPS boards on a frame of 70 mm galvanised drywall steel profiles (steel
profiles are unaffected by heat, unlike PVC pipe which softens above 50–60 °C). A rigid insulated
box holds 40 °C on 400–600 W, against 2–3 kW for a single-layer fabric tent.

- **Inside size:** 1.8 m long × 1.2 m wide × 1.25 m high. Standard 1,250 × 600 × 40 mm boards fit
  almost without cutting. The hobber plinth (~0.93 × 0.8 × 0.8 m on its supports) fits with ~0.7 m
  left at one end for the heater; the mill castings and coupons fit easily.
- **Boards:** each long wall is three boards standing vertically, each end wall two; the roof and
  floor are three each, laid across the 1.2 m width with ~5 cm trimmed (16 boards, ~11.8 m²).
- **Frame (70 mm galvanised steel profiles):**
  - base and top: a rectangle of U-track each (four 3 m lengths cut into 1.8 + 1.2 m);
  - uprights: ten C-studs 1.25 m long, at the corners and every 0.6 m (from five 3 m studs);
  - roof: two 1.2 m cross-members (from one additional stud).
- **Assembly:** screw profiles together with self-drilling screws; fix boards outside the frame
  with 55 mm screws and large washers; seal every joint with 120 °C-rated aluminium tape.
- **Door:** one end wall's two boards held by tape only as a removable panel.
- **Floor:** cut holes in the floor boards so the casting's supports stand on the concrete, not on
  the foam.
- **Holes:** small cut-outs for the heater lead and probe leads.

Polystyrene limits: XPS is rated to about 75 °C continuous, so the box stays at or below 60 °C.
Keep the heater at least 30 cm from every board, with a rock wool or cement board shield between
it and the nearest wall. Do not blow heater air onto the walls.

Heat check: 11.8 m² of 40 mm XPS (λ 0.035) loses about 260 W at a 25 °C difference. With joints and
the floor, holding 40 °C takes about 400–600 W. Warming 1 t of casting by 25 °C takes about 6 kWh
(~8–12 h with a 1–2 kW heater at the gentle ramp); a 24 h hold uses about 15–20 kWh.

### Heating and control

- **Heater:** 2,000 W oil-filled radiator with **mechanical rotary controls** (must resume heating
  when an external thermostat restores power; electronic standby models cannot be used), a lower
  power step (800–1,200 W to leave margin on a 10 A thermostat relay), its internal thermostat set
  to maximum, and tip-over/overheat cut-outs.
- **Primary controller:** 10 A on/off temperature controller with NTC probe taped to the casting
  surface (not in the air stream) and remote alarm/logging capability for unattended 24 h holds.
- **Independent high-limit cut-out:** a second independent 10 A thermostat wired upstream of the
  primary controller, set to 60–65 °C with its probe in the box air near the top, so a stuck relay
  cannot overheat the casting.
- **Logger:** independent temperature logger or thermocouples on the casting and a witness coupon.
- **Circulation fan:** small low-mounted fan to keep top-to-bottom air within a few degrees (check
  ambient temperature rating before any 60 °C step).
- **Safety:** RCD-protected socket, any extension reel fully unwound, smoke detector beside the
  box, nothing flammable against the heater, and no gas or paraffin heaters (combustion moisture,
  carbon monoxide and open flame near solvent fumes).

## Checks on arrival and coupon tests

Check each aggregate grade on arrival:
1. **Moisture.** Weigh about 500 g, dry it at about 105 °C for an hour, reweigh. The loss must be
   under 0.1 %; otherwise dry the whole batch before use.
2. **Cleanliness.** Shake some in a jar of water. A muddy cloud means clay or dust, which weakens
   the bond.
3. **Grading.** Sieve against the stated band (0.1, 0.3, 0.6, 1, 2, 3, 5 mm), and measure the share
   below 0.1 mm in the 0–1 mm sand.

The moisture check matters most for agricultural lime / calcium carbonate filler, which is often
not dried.

Coupon tests compare:
- **aggregate:** all quartz against quartz sand with basalt coarse, each with and without a 2–4 %
  5 µm carbonate addition;
- **binder:** Sicomin SR 8100 EVO (SD 8822 and SD 8824), Resoltech 1050 (1056S/1055S),
  Harzspezialisten 3550 and Sikafloor‑161 on the same aggregate blend, with and without GPTMS/APTES
  silane;
- **reference:** Rampf EPUSELF 140/5 (or 140/8B), cast alongside if available.

For each mix, measure:
- dry packed density of the blend, tuning the split toward maximum packing;
- the lowest resin content that still flows under vibration;
- the exotherm of a block about 150 mm thick;
- density (target 2.2–2.4) and voids on cut coupons;
- stiffness, and thermal expansion on a bar;
- heat resistance after post-cure.

These results replace the unresolved compound inputs in `CastingShopRecipe`: maximum aggregate size,
mix fractions, density, and the section-thickness and lift limits.
