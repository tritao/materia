# Casa Pátio T2 · first housing iteration

[LGS roadmap](ROADMAP.md) · [Editable house](examples/housing-t2.hxon) · [Eight review sheets](examples/housing-t2.pdf) · [Framing workflows](README.md)

## Agreed brief

A new single-storey, two-bedroom house in Pataias, Portugal for **long-term rental**. Target approximately 90 m² plus a small terrace. Keep it attractive on a limited budget, durable through tenant changes and simple to manufacture using locally available LGS sections. Defer the carport. Deliver an editable design, quantities, drawings and IFC for review.

## First design for review

The [HXON study](examples/housing-t2.hxon) places two equally sized bedrooms on opposite sides of a bathroom and laundry. All four doors open off a short hall. An open kitchen, dining and living area spans the garden side. A sliding door leads to a separate paved terrace. Assume a flat 20 × 30 m study plot with the living side facing south. This is a planning assumption only. The site, road, soil, utility positions, setbacks, solar access and wind exposure remain unknown.

A101 shows 31 editable plan footprints. The hall stays clear. The west kitchen wraps onto the bedroom partition, with the sink at the window, dishwasher (DW) alongside and a four-seat dining table. The lounge faces the media unit. Bedroom 1 has a 1.6 × 2 m double bed and Bedroom 2 has two 0.9 × 2 m beds and a desk. Both include wardrobes. The bathroom has a shower, WC and basin. The washing machine and storage face the laundry door.

Review the 860 mm gap between twin beds, the 870 mm gap between double bed and wardrobe and the 1.28 m planning distance from the sofa to the south wall. Wall linings, chair pullback, doors, appliances, threshold clearance and accessible routes require separate checks. The room footprints are 2D study objects and do not enter the IFC or the steel takeoff.

| Space | Planning grid, m² | Materia usable, m² |
|---|---:|---:|
| Living, dining and kitchen | 45.36 | 43.246 |
| Bedroom 1 | 15.12 | 13.988 |
| Bedroom 2 | 15.12 | 13.988 |
| Bathroom | 5.67 | 5.058 |
| Laundry and storage | 4.05 | 3.527 |
| Hall | 5.40 | 5.018 |
| **House** | **90.72** | **84.823** |
| Outdoor terrace, separate | 8.64 | — |

The 10.8 × 8.4 m planning rectangle uses 600 mm increments and corresponds to the space boundaries. The room schedule accounts for wall build-ups. Materia rounds each room and the total independently. Confirm the area convention before fixing an outside dimension or quoting a price. The 3.6 × 2.4 m terrace is an at-grade paving proposal with a modeled 40 mm drop. Review the threshold, accessibility, drainage and exposure before detailing.

### Design and maintenance choices

- **Shape.** One rectangle, a simple two-slope roof and aligned window heads. Repeat four 1.2 × 1.2 m windows and one size of internal door. Keep the terrace independent of the main roof. Leave vehicle access and the future carport location for site planning.
- **Appearance.** Try warm off-white walls, a muted graphite roof and a sand-toned terrace. Use one contrasting entry door as the accent. Limit custom flashings, trim profiles and cladding transitions. The sheets show massing and openings. The proposed finish palette remains to be specified.
- **Rental durability.** Price a single replaceable floor tile throughout, with wet-area finishes specified for their use. Compare washable wall finishes, replaceable skirting, standard locksets and cabinet fronts, accessible shutoffs and commonly stocked taps. Record product codes and replacement lead times. Compare installed cost and cost to repair a damaged room between tenancies.
- **Services.** The bathroom and laundry share a wall. Test kitchen connections, hot-water location, extract routes, acoustic separation and maintenance access before locking the plan. Check the kitchen waste route to the wet core and test an alternative kitchen closer to the laundry.
- **Production.** Track distinct profile and gauge combinations, cut lengths, offcut waste, unique panels, opening sizes and manual operations. Compare the long gable spans and continuous wall runs with supplier stock, transport and lifting limits before developing a panel split.

## Portuguese LGS supply check

Use one complete supplier system for the first procurement comparison. [FERMAC’s catalog, page 3](https://fermac.pt/download/Catalogo.pdf#page=3) gives a concrete Portuguese reference. Its [product page](https://fermac.pt/produtos.html) lists 3, 6 and 12 m reference lengths and custom cuts. These products are a candidate for pricing. Supplier selection remains open.

| Role | Portuguese catalog candidate | Current HXON study |
|---|---|---|
| Interior | LSF02 C90 and LSF01 U93 | FERMAC-LSF02 / FERMAC-LSF01, 93 mm core |
| Exterior | LSF04 C150 and LSF03 U153 | FERMAC-LSF04 / FERMAC-LSF03, 153 mm core |
| Roof | Confirm the producer’s truss system and joints | C90S41 Warren lattice cassettes |

The four wall profiles use 1.5 mm steel with 43 mm flanges and 15 mm lips on the C sections. The [catalog](../steelkit/src/ChannelCatalog.hx) retains the previous profiles separately. The modeled U sections have exactly the nominal internal dimension of their mating C webs. Materia models flush rivets with no gap spacer at these joints. Check real bends, tolerances, material, coating, tools and fixings with the fabricator. The 400 mm exterior and 600 mm interior spacing and the original roof system are test settings. The layout and connectivity checks do not determine steel gauge or spans.

## Editable wall study

Open the [assembly editor](README.md#layered-steel-walls) or change layer `#cb3` on exterior assembly `#c2` in the HXON. The working example uses 80 mm EPS for comparison. No plot or supplier is selected. Material colours and densities are illustrative. No vapour control layer has been selected. Verify moisture, fire, acoustic and thermal performance, fixings, compatible render and sheathing, wet-area linings and junctions before specifying products.

| Assembly | Layers from the core outward | Finished width |
|---|---|---:|
| Exterior #c2 | 153 mm core with 140 mm mineral wool. Inside 12.5 mm gypsum. Outside 12 mm board, 80 mm EPS and 6 mm render allowance. Opening returns 12 mm. | 263.5 mm |
| Partition #c1 | 93 mm core with 80 mm mineral wool. Each side and door returns use 12.5 mm gypsum. | 118 mm |

Changing only the continuous insulation produced the following net model quantities. Roof framing follows the exterior envelope. Each case kept 84.823 m² usable inside the house, 1,027 members and 2,286 matched fasteners, with zero connectivity errors or review items.

| Wall EPS | Wall width | Wall EPS area | Wall EPS volume | Each ridge channel | Total steel |
|---|---:|---:|---:|---:|---:|
| 60 mm | 243.5 mm | 112.33 m² | 6.74 m³ | 11.509 m | 3,322.6 kg |
| **80 mm** | **263.5 mm** | **112.87 m²** | **9.03 m³** | **11.549 m** | **3,330.0 kg** |
| 100 mm | 283.5 mm | 113.42 m² | 11.34 m³ | 11.589 m | 3,334.1 kg |

For the 80 mm case the net wall takeoff also gives 117.56 m² exterior board, 111.98 m² render, 224.39 m² gypsum, 93.15 m² of 140 mm mineral wool and 48.05 m² of 80 mm mineral wool. These quantities exclude waste and purchasing allowances. Regenerate the takeoff and audit for each change using the commands below.

## Ground floor and wall base

Use the top of the concrete raft as the zero datum. The 180 mm mat has a 200 mm projection from the planning footprint and a 600 mm wide perimeter thickening extending another 300 mm down. These are editable level parameters. The 98.56 m² mat and its edge contain 24.509 m³ of gross concrete before drilling. The edge is included once. The steel bottom tracks bear on the raft and 108 anchors connect to it. The finishes stop at the room faces.

All six rooms use `floorFinish = "aa1"`. Change the individual courses in the assembly. From the raft upwards the working allowances are as follows.

| Layer | Thickness | Net area | Net volume |
|---|---:|---:|---:|
| Damp proof membrane #aa2 | 1 mm | 84.823 m² | 0.085 m³ |
| Floor insulation #aa3 | 80 mm | 84.823 m² | 6.786 m³ |
| Screed #aa4 | 55 mm | 84.823 m² | 4.665 m³ |
| Tile adhesive #aa5 | 4 mm | 84.823 m² | 0.339 m³ |
| Sand porcelain #aa6 | 10 mm | 84.823 m² | 0.848 m³ |

The finished floor is at +150 mm. Door thresholds follow this level, the terrace sits 40 mm lower and the ceiling underside is 2,650 mm above the finished floor. The ceiling insulation ends at +2,973 mm, leaving 27 mm to the 3,000 mm wall head. Coordinate services before adding floor or ceiling depth. Window sills are authored relative to the raft. Recheck them when changing the floor thickness. The current window and door heads align at +2,250 mm. Allow 69.4 m of 80 mm high porcelain skirting from assembly `#aa7`. Keep terrace paving separate.

The floor build-up above the raft generates sill channels and short studs below the door openings. Compared with the previous floor at datum, the model adds 10 steel members, 32 rivets and 31.2 kg of steel including the revised sill allowances. Review these thresholds with the door supplier, including the sliding track, waterproofing and level access. Room quantities exclude threshold infill, cuts, laps, upstands and waste.

The [wall base section](examples/housing-base.svg) cuts through a generated anchor on wall `b1`. The membrane is a nominal room layer. Continuity under tracks, a capillary break, edge insulation, wet-room tanking and penetrations remain unresolved. Ground conditions, drainage, sub-base, reinforcement, anchor design and actual material grades need site and engineering input. The quantities are for comparison only.

## Doors and windows

[Quotation schedule](examples/housing-openings.csv) · [Portuguese enquiry draft](PATAIAS-VAOS.md) · [A501 and plans](examples/housing-t2.pdf)

Five shared types cover eleven openings. D01 is the entry, D02 a two-panel slider to the terrace, and D03–D06 use the same internal leaf. W01–W03 and W05 share a 1,200 mm square tilt-and-turn type. W04 uses a 600 mm square privacy unit. Window area is 6.12 m². Exterior door area is 5.67 m². These are nominal opening areas. Confirm actual glass, order sizes and unobstructed passage with the supplier.

The window frames are 80 mm deep. The slider allows 120 mm and the other doors 90 mm. The glazed panels use one 24 mm solid to reserve space for a double-glazed unit. No glass build-up, thermal rating or safety specification is implied. Check the kitchen sash against the tap, bedroom furniture and door swings before ordering.

D01, D02 and W01 have provisional 600 mm hoods on the assumed south wall. The simple rectangular profiles reserve 2.34 m² in plan. Check actual orientation, solar exposure, loading, drainage and attachments after site selection. The roof overhang remains separate.

The five sill boards project 40 mm and extend 20 mm below the window base. The two exterior thresholds are flush with the finished floor, with 16 mm pockets. The steel sill and return lining now sit below these cuts. The membrane, jamb seals, head flashings, end dams, drips, drainage and fastenings are coordination requests in the enquiry. They are outside the modeled solids. Obtain a reviewed supplier section and test a representative installation before production.

## Roof and ceilings

Compare the [three roof alternatives](HOUSING-ROOFS.md) against the original gable below.

The gable roof `#f9` has a 20% pitch, 200 mm overhang and 300 mm Warren cassettes at 600 mm centres. The eave seats and uplift ties connect the cassettes to the bearing walls. The model allows 25 mm for bearing clearance. At the ridge, a short end bay put a return rivet through a diagonal. The resolver now shares that space across the last two bays when the end post is too close to the ridge channel end.

- Change `ventGap` (40 mm) and `cassetteCover` (assembly `#da1`) independently of the steel depth. Layers `#da2` through `#da4` represent 18 mm decking, 1 mm underlay and 1 mm metal covering. Each covers 107.754 m². A401 sums the three courses for material ordering. Use a single course for roof area.
- All six spaces share ceiling assembly `#da5` at 2,650 mm. Allow 84.823 m² each of 13 mm gypsum and 160 mm mineral wool (13.572 m³ of insulation).
- Allow 17.944 m² of 20 mm fascia and 8.135 m² of 12 mm soffit. Each eave has a 140 × 90 mm gutter with an automatic 80 mm downpipe. A401 gives developed surfaces for drainage materials. Measure runs separately for quotes.

These are study dimensions. The gap reserves space for airflow. Inlet and outlet details, weather protection, deck supports and fixings, ceiling suspension, insulation and membrane continuity at wall heads, flashing, drainage capacity and discharge locations still need design and site review.

## Wet core and services study

Compare the [shared wet-core option](HOUSING-WET-CORE.md) with the original layout below.

M101 shows the [21 runs](examples/housing-services.csv) as two plan overlays.
The laundry cupboard beside the washer reserves space for domestic hot water
(DHW). A bathroom and laundry branch crosses partition b19. The longer kitchen
feeds rise above the ceiling at +3,160 mm and drop into the kitchen cabinets.
Review access, pipe insulation, protection at the eaves and support locations
before accepting this route. The heater footprint is provisional.

| System | Centreline | Coordination diameters |
| --- | ---: | --- |
| Cold | 23.76 m | 16, 20, 25 mm |
| Hot | 21.96 m | 16, 20 mm |
| Waste | 10.62 m | 40, 50, 110 mm |
| Extract | 5.87 m | 100, 125 mm |

The kitchen drains west and the bathroom and laundry drain north in plan.
The two outlets and cold inlet stop just outside the house until the plot and
utility levels are known. Allow three separate extract terminals. Confirm
equipment, supply air, drainage falls, venting, cleanouts, fixture connections,
acoustics and maintenance clearances with the services designer. Quantities
exclude fittings, valves, insulation, allowances for waste and external networks.

The coordination IFC adds 45 pipe and four duct segments. The [crossing register](examples/housing-penetrations.csv)
lists 20 wet-core crossings and 34 electrical ceiling crossings. Five waste drops each cross a floor finish
and the raft. Four water risers cross ceilings. Six routes cross wall layers
at b3, b7, b8 and b19. Raft coordinates refer to the top face. Other coordinates approximate the crossing centre.
Check each sleeve, sealing detail and structural clearance before cutting.

The check expands each steel, fastener, door, window and roof solid's world
bounding box by the route radius. It also checks distances between independent
segments. Connected bends and tees can meet. Wall layers and floor courses
are grouped by host and segment. No conflicts were flagged in this revision.
The check excludes installation tolerances, furniture, equipment bodies,
reinforcement, unmodeled services and fitting geometry. The original steel
issue stays separate. No holes or sleeves are cut by this workflow.

## Electrical coordination

E101 locates the distribution board near the entrance. The [device schedule](examples/housing-electrical.csv)
identifies 12 socket locations, eight light points, seven switch positions,
six appliance connections and the board. Each numeric suffix denotes a
provisional group. For example, P04 marks a bedroom socket. Use the point ID
and coordinates for individual devices. Heights use the raft datum. The
finished floor is 150 mm above it.

| Group | Proposed use |
| --- | --- |
| 01 | Living, dining, kitchen and hall lights and controls |
| 02 | Bedrooms, bathroom and laundry lights and controls |
| 03 | Living and dining sockets |
| 04 | Bedroom sockets |
| 05 | Kitchen counter sockets |
| 06 | Fridge and cooker hood |
| 07 | Dishwasher |
| 08 | Hob |
| 09 | Washing machine |
| 10 | Domestic hot water |

The [combined schedule](examples/housing-services.csv) includes 92 electrical
segments. The shared routes run at +3,030 mm with drops on the room side of
the walls. They use 56.97 m of 20 mm, 66.12 m of 25 mm and 14.23 m of 40 mm
coordination envelopes. Count each segment once for 137.32 m of centreline.
Actual cable lengths depend on the wiring design. The 34 ceiling locations
include light terminations. No new steel penetrations were requested.

The IFC uses markers for devices and groups them by circuit. The clash screen
covers the route envelopes. Boxes, actual equipment sizes, furniture clearance,
accessible service chases, cable bends and installation space still need review.
Confirm incoming supply and metering, switching connections, fan feeds, outdoor
points, appliance loads, wet areas, circuit protection, earthing, cable sizing
and local compliance with the electrical designer before pricing installation.

## Build and budget for Pataias

See [native cost comparisons](HOUSING-COSTS.md) for the Materia workflow, editable rates and a worked design variant.

Our team will assemble the steel frame. Assume a fabricator delivers loose parts cut, punched, formed and marked by assembly and part ID. Confirm which operations remain on site. Keep factory panel assembly and equipment purchases outside this trial. The roof and wall systems need structural review before any release to production.

Use the [editable budget](examples/housing-budget.html) and [Portuguese enquiry draft](PATAIAS-RFQ.md). The [cost line snapshot](examples/housing-costs.csv) records the opening assumptions. Obtain paired prices for the same design and delivery conditions, first for the machined kit, then with installation. Record cash paid and unpaid crew time separately. Compare the complete frame costs including equipment, lifting, temporary works, supervision and rework. Track the weather-tight shell and finished rental separately. Keep the terrace visible and exclude land, financing and the future carport.

### First estimate · 23 December 2026

Both versions assume we coordinate the trades. The only change is who assembles
the steel. Figures include gross allowances, with no reduced VAT assumption.
The HTML links each priced benchmark to its source. Other rates are provisional.

| Cumulative scope | Our assembly | Hired frame crew |
| --- | ---: | ---: |
| Delivered kit | €17,907 | €17,907 |
| Assembled frame | €21,737 | €26,157 |
| Weather-tight shell | €70,410 | €74,830 |
| Finished house | €129,370 | €133,790 |
| With terrace, professional costs and site allowances | €151,428 | €155,848 |
| Funding including 15% reserve | **€174,142** | **€179,225** |

The €4,420 cash difference before reserve buys about 295 hours at €15/hour.
At 320 unpaid person-hours our time is worth €4,800, making the hired option
€380 cheaper on that basis before reserve. For a €17,907 delivered kit, an
all-inclusive installed offer below €21,737 beats our modeled cash cost.
Including unpaid time moves that threshold to €26,537. Replace both prices
together in the calculator and check the scope of lifting and temporary works.

The self-assembly funding target moves to about €157k or €200k if all cash
prices move by −10% or +15%. This is a sensitivity test. Off-site networks,
retaining walls, difficult ground, land, financing, a separate main contractor,
loose furniture and the carport remain outside it. Check the soil, service
distances and planning conditions before relying on a plot budget.

The immediate quote priorities are matched kit and installed prices, ground
works with reinforcement, and the complete roof and facade. Keep the 80 mm EPS
assembly and three shades consistent when comparing prices. Confirm tax by
contract. The official standard rate is linked in the calculator.

Run `python3 framingkit/tests/fixtures/verify_housing_budget.py` from the
repository root to check the calculator and snapshot in Chrome or Chromium.

Two commercial comparisons help check scale. Neither goes into the budget as a quote.

- [IMPERA LSF](https://www.imperalsf.com/blog/estrutura-lsf-fornecimento-sem-montagem-comparar) gives roughly €170/m² for steel plus assembly labour. Applying that to the 90.72 m² planning grid gives about €15,400. Confirm measured area, VAT, transport, unloading and lifting. Use only to compare an installed offer.
- [Casas em LSF](https://www.casasemlsf.pt/servicos/construcao-casas-lsf/) lists €95,000–€140,000 for an 80–100 m² turnkey T2. Its table excludes land and utility connections. Verify tax, foundations, design, licensing and finishes. This listing already includes framing. It cannot establish the savings from our assembly work.

### Model quantities for initial enquiries

| Current section | Pieces | Net metres | Model kg | Pieces over 6 m |
|---|---:|---:|---:|---:|
| FERMAC-LSF01 | 26 | 50.844 | 107.2 | 0 |
| FERMAC-LSF02 | 56 | 147.332 | 357.4 | 0 |
| FERMAC-LSF03 | 32 | 94.867 | 267.0 | 2 |
| FERMAC-LSF04 | 137 | 347.825 | 1,089.4 | 0 |
| C90S41 roof | 688 | 654.216 | 1,448.2 | 32 |
| Formed and strip parts | 88 | — | 60.8 | 4 |
| **Total** | **1,027** | **1,295.083 channels only** | **3,330.0** | **38** |

The earlier FreeCAD wall presets gave 2,631 kg for the full frame. The revised estimate increases by about 699 kg, mostly from the change in exterior gauge from 0.8382 to 1.5 mm. These are nominal stock calculations before waste and bend deductions. Ask for wall and roof pricing separately.

Use unrounded model values for totals. The 88 specials comprise 40 eave seats, 40 uplift ties, two ridge channels, two ridge plates and four straps. Strip blanks need both dimensions. The longest piece is 11.549 m. Check vehicle access, unloading and storage before selecting continuous lengths. Ask for the supplier's own mass, yield and stock allowances. The current hardware schedule has 2,178 rivets across five specifications and 108 anchors. Ask whether the supplier can simplify fasteners and spacers and quote any redesign. Machining rows count operations, not hardware.

### Before freezing the design

1. Obtain a plot outline with north, road access, privacy, slope, utility connection points and site exposure. Keep orientation provisional.
2. Confirm the fabricator's supported sections, machine operations and data format. Match one sample part from the model through the supplier drawing, label and packing list. Regenerate quantities after adapting the catalog.
3. After engineering review, trial a representative panel with a window before ordering the house. Log person-hours, missing operations, fit, tools, damaged parts and replacement time. Price the roof separately. A wall trial cannot predict roof assembly time.

## First checks completed

The study has six spaces, six doors, five windows, a terrace, modeled framing and an insulated floor above a raft. A101 contains the furnished plan and area schedule, A201 has four elevations, A301 has two sections, A401 shows the roof and ceiling study, A402 covers floor finishes and the raft, and A501 schedules the openings with two shade sections. M101 pairs water supply with waste and extract plans. E101 shows device locations and overhead electrical routes. The connection audit reported 1,027 members and 2,286 matched fasteners with zero errors and zero review items. In a copy, moving the living window from 4,200 to 4,500 mm kept the totals unchanged. Only wall `b1` changed its set of member IDs.

The 80 mm study passed the modeled joint interference checks. All 1,027 members have a connection path to the raft reference. The review ZIP contains the house IFC, 52 framing sheets and six CSV schedules. Its cut list, machining, material takeoff and connection audit matched the stand-alone outputs byte for byte. The IfcOpenShell verifier passed schema validation and matched all 1,027 members against the schedules, including checks on fasteners, covering quantities, drilled raft volume and the room finish solids. The opening check matched all eleven hosted units against the quotation CSV, including frame and panel dimensions, shade hoods, sill boards and flush thresholds. IFC filling solids include the accessories. The IfcOpeningElement reference retains the nominal opening size. Use the cut base in the CSV for the bottom of the wall cut. A separate placement check confirmed the heights of 35 floor courses, 41 skirting pieces and 14 ceiling courses. Room finishes use the existing IfcSlab parent with individual IfcBuildingElementPart children. Use the part role to identify the finish type. These checks cover model consistency. Structural design, supplier approval, cost comparison and site review remain open. Keep this package for review only.

To regenerate the sheets and audit from the Materia repository root, use a temporary output directory.

```sh
out=$(mktemp -d)
house=framingkit/examples/housing-t2.hxon
haxeon/scripts/haxeon run --project framingkit/examples -- "$house" > "$out/cut.csv"
haxeon/scripts/haxeon run --project framingkit/examples -- --base-detail b1 "$house" > "$out/base.svg"
haxeon/scripts/haxeon run --project framingkit/examples -- --openings "$house" > "$out/openings.csv"
haxeon/scripts/haxeon run --project framingkit/examples -- --takeoff "$house" > "$out/takeoff.csv"
haxeon/scripts/haxeon run --project framingkit/examples -- --machining "$house" > "$out/machining.csv"
haxeon/scripts/haxeon run --project archkit/examples -- "$house" "$out/t2.pdf"
haxeon/scripts/haxeon run --project archkit/ifc -- --audit "$house" "$out/t2.csv"
haxeon/scripts/haxeon run --project archkit/ifc -- --fabrication "$house" "$out/review.zip"
haxeon/scripts/haxeon run --project framingkit/examples -- --services "$house" > "$out/services.csv"
haxeon/scripts/haxeon run --project framingkit/examples -- --electrical "$house" > "$out/devices.csv"
# Use a Python environment with IfcOpenShell and NumPy installed.
unzip -p "$out/review.zip" building.ifc > "$out/building.ifc"
python3 archkit/ifc/tools/coordinate_services.py "$out/building.ifc" "$out/services.csv" "$out/coordination" --electrical "$out/devices.csv"
python3 archkit/ifc/tests/fixtures/verify_housing_services.py "$out/coordination/housing-services.ifc" "$out/services.csv" "$out/devices.csv"
python3 archkit/ifc/tests/fixtures/verify_fabrication_issue.py "$out/review.zip"
python3 archkit/ifc/tests/fixtures/verify_housing_openings.py "$out/review.zip" "$out/openings.csv"
```

## First implementation sequence

1. **Approve a plan.** Review the first layout and complete a door and window schedule. Dimension the exterior and clear room sizes. Show furniture, entrance, wet core and proposed service routes. Check room areas and circulation with the team before detailing.
2. **Resolve the shell.** Verify the trial wall assemblies and identify intended bearing lines, partitions, gable ends and openings. Show the foundation reference, wall heads, roof geometry, finished levels and ceiling strategy in section. Record assumptions and unsupported conditions.
3. **Generate and inspect steel.** Run Auto frame, inspect its proposed changes, then check corners, tees, lintels, jambs, bearings, bracing, seats, ties and anchors. Preserve decisions that had to be made manually. Document any local corrections and their reasons.
4. **Issue revision A.** Save and reopen the model. Generate coordinated plans, elevations, sections, framing layouts, quantities and IFC. Collect exclusions and unresolved findings in one review log.
5. **Exercise a change.** Move one window, change one partition and update one opening width as separate edits. Verify undo, redo, save and reopen. Produce revision B and explain the changes to members, hardware, materials and drawings.
6. **Decide the next investment.** Demonstrate both revisions to a second reviewer. Rank actual blockers ahead of optional roof families. A failed test should leave a reproducible example with expected and observed behavior.

## Review package and acceptance tests

| Deliverable | Acceptance test |
|---|---|
| Editable HXON, revisions A and B | The project reopens without missing dependencies. Room, wall and opening edits survive history and regeneration. |
| Architectural PDF | Dimensioned floor plan, four elevations, two sections, room areas and door/window schedule agree with the model. |
| Framing drawings | Identify wall panels and members, opening reinforcement, roof rows, bearings, anchors and key junctions. Match marks to schedules. Include the ceiling or explicitly record its exclusion. |
| Quantities and machining | Reconcile counts, profile lengths and mass, fasteners, anchors, sheathing and insulation by host and unit. Distinguish installed material, purchased stock and excluded items. Explain any quantity delta. |
| Connection audit | Account for every intended support. Trace roof and wall members to the foundation. Resolve errors and list any remaining review items with an owner. Check that removing an expected fixing produces a finding. |
| IFC | Open in an independent viewer. Check location, dimensions, openings, member identities and quantities against the same revision. Run the fabrication verifier and record exceptions. |
| Review log | Record model revision, tool version, assumptions, unsupported details, owner and disposition. Document manual steps so a second person can repeat the workflow. |

Full service design, final structural sizing, regulatory approval, thermal and fire certification, procurement pricing and controller-ready machine files are outside this first review. Keep an explicit list of what requires engineering or supplier input before a build trial.

## Earlier shell baseline

The [housing shell](examples/housing-shell.hxon) uses the existing C150/U153 exterior assembly, C90 interior divider, Warren roof cassettes and a raft. The dimensions and profiles are illustrative. No site or design loads have been established.

From the Materia repository root, run the connection audit on the original shell and on a temporary edit.

```sh
out=$(mktemp -d)
source_file=framingkit/examples/housing-shell.hxon
sed 's/along = 5200mm width = 1800mm/along = 5500mm width = 1800mm/' "$source_file" > "$out/moved.hxon"
haxeon/scripts/haxeon run --project archkit/ifc -- --audit "$source_file" "$out/base.csv"
haxeon/scripts/haxeon run --project archkit/ifc -- --audit "$out/moved.hxon" "$out/moved.csv"
```

| Shell check | Members | Matched fasteners | Errors | Review items |
|---|---:|---:|---:|---:|
| Original | 823 | 1,719 | 0 | 0 |
| Living window moved 300 mm | 824 | 1,721 | 0 | 0 |

Only the entry wall, `b1`, changed its set of member IDs. The audit checks modeled connectivity. These results cover the simplified shell only. Run the full review package again after resolving the actual house.

For reference, [Riverside](../archkit/examples/house.hxon) demonstrates rooms and architectural sheets. [Auto frame](examples/automatic-roof.hxon) demonstrates generating a connected roof, walls and floors. [Roof light](examples/roof-light.hxon) demonstrates a framed skylight.
