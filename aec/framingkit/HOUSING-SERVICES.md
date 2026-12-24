# Casa Pátio · Services and rental operating costs

[Compare offers and running costs](examples/housing-services-study.html) · [Measured quantities by circuit and system](examples/housing-services-study.csv) · [Portuguese enquiry draft](PATAIAS-SERVICOS.md)

**Quote M1 first and ask for M2 as an option.** The electrical layout accounts for €456 of the €556.91 estimated M2 saving. The remaining €100.91 depends on accepting revised water and extract routes. Keep K2 as the budget reference until contractors confirm the scope. All three use the [modular kitchen and wet core](HOUSING-KITCHEN.md). No separate credits for colours, boards or excavation are included.

| Editable model | Containment | Water supply | Extract | Services | Finished house | Saving vs K2 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [K2](examples/housing-t2-k2.hxon) | 137.32 m | 30.36 m | 5.74 m | €18,588.52 | €125,179.95 | — |
| [M1](examples/housing-t2-m1.hxon) | 114.52 m | 30.36 m | 5.74 m | €18,132.52 | €124,723.95 | €456.00 |
| [M2](examples/housing-t2-m2.hxon) | 114.52 m | 28.90 m | 4.74 m | €18,031.61 | €124,623.04 | €556.91 |

## What changes in the model

M1 shares routes above the entrance, kitchen, hall and laundry. All 34 device locations and 10 circuit assignments are unchanged. The bedroom light branches at the kitchen junction where the first draft had two crossing routes. The longest board-to-device path stays at 18.68 m.

PT53 prices containment once per physical segment. The separate circuit report traces each terminal to the board, counting a shared segment once per distinct downstream circuit. This sum falls from 217.58 to 207.62 m. Groups 04, 05 and 06 get longer while 01 and 02 get shorter. Shared containment increases from 19.87 to 25.23 m. The peak remains 10 groups on the common path. These figures describe connectivity only. No conductor count, cable purchase length or circuit capacity is inferred. Have the electrical designer check segregation, route capacity, protection, access, bends, added junction costs and equipment feeds. The €456 margin disappears if extra costs exceed it.

M2 also connects the two overhead supply runs directly between basin and kitchen risers. The hot path from the heater to the sink shortens from 13.35 to 12.62 m. The basin and shower paths stay at 4.655 and 3.50 m. The provisional water credit is €50.91. Confirm the direct spans, support and insulation. Waste remains at 12.73 m.

The bathroom and laundry pickup points move 500 mm north each, toward the existing terminals. The three extract outlets stay independent and the cooker route stays fixed. The €50 credit covers reduced duct length only. Confirm pickup positions, supply air, transfer paths, airflow, noise, cleaning access, weather protection and any interaction with the water heater. Keep the M1 locations if these checks favour them.

## Heating, cooling and hot water

PT30 carries €3,800 for a heating and cooling package. PT27 and PT28 carry €1,314 for hot water equipment and €950 for installation. PT29 carries €2,006.50 for fans, inlets and terminals, with duct length priced separately. These are allowances. There is no selected heat pump, room load calculation, HVAC distribution model or validated installation location. Obtain matched offers with room coverage, controls, plant access, outdoor equipment, condensate, electrical feeds, noise and maintenance itemised. Confirm fit against the provisional 560 × 700 mm laundry heater footprint and actual access requirements.

The calculator takes useful annual heat, cooling and hot-water demand, divides each by a seasonal performance factor and adds average fan power over 8,760 hours. It separates electricity and owner upkeep. Use the same comfort and ventilation requirements for both offers. It gives no automatic energy credit for shorter routes.

For an arithmetic example at €0.22/kWh, the default A and B inputs produce 2,187.8 and 1,675.2 kWh/year. B costs €1,100 more to install and €30 more per year to maintain. Electricity falls by €112.77 per year, leaving B €272.28 higher over ten years at constant prices. The values illustrate sensitivity only. They are unrelated to a measured Pataias load or tariff. The comparison excludes replacements, financing, appliances, lighting and fixed utility charges. Export a separate rate file for each offer. The TSV applies the installed rates only.

## M2 penetration review

[Open the marked plans](examples/housing-review.html) · [Review register](examples/housing-review.csv) · [Quantity allowances](examples/housing-allowances.csv)

The W1 framing export screened against M2 has **54 host records at 49 locations**. P101 shows five waste drops and six wall crossings. P102 shows 38 ceiling contacts. Select a mark to find the corresponding entry on P104. P03 and similar labels are location marks, separate from sheet numbers. The optional P103 sheet appears only for obstruction or steel contacts.

| Interface | Locations | Review allowance |
| --- | ---: | --- |
| Raft | 5 | Five sleeve positions, four for 50 mm and one for 110 mm waste envelopes |
| Floor finish | 5 | Five floor seals at the same positions as the sleeves |
| Wall | 6 | Six lining protection and seal locations for water or extract |
| Ceiling | 38 | 34 electrical and four water seal locations |

The counts are provisional locations. A seal location may require several components. The route envelope diameter does not size the sleeve or hole. No steel contacts were detected in M2. No machining or rerouting is proposed. The screen uses expanded world-axis bounding boxes, which can include empty space. It does not check unmodelled components, installation tolerances or required clearances.

### Regenerate and review

Use Python 3.11 or later with IfcOpenShell and NumPy. Set `frame` to the unmodified IFC4 framing export in metres for this design. This study reuses the W1 frame. Regenerate the frame whenever the structure changes. Start with a new output directory.

```sh
house=framingkit/examples/housing-t2-m2.hxon
out=framingkit/build/housing/m2-review
mkdir -p "$out"
haxeon/scripts/haxeon run --project framingkit/examples -- --services "$house" > "$out/services.csv"
haxeon/scripts/haxeon run --project framingkit/examples -- --electrical "$house" > "$out/electrical.csv"
python3 archkit/ifc/tools/coordinate_services.py "${frame:?Set frame to the framing IFC}" \
  "$out/services.csv" "$out/coordination" --electrical "$out/electrical.csv"
python3 archkit/ifc/tests/fixtures/verify_housing_services.py \
  "$out/coordination/housing-services.ifc" "$out/services.csv" "$out/electrical.csv"
```

Record the reviewer and decision on each register row. Keep the revision with the returned register. Marks can change with route order. A vertical drop through both the raft and finish gets one mark and two checks. Coordinates are in mm from the IFC origin. The raft uses its top surface. Other marks use the midpoint of the screened interval. Through and partial describe the route span along the estimated host normal. The nearest member is a locator only. A member contact has its own row with the member tag in `host` and an IFC identifier in `member_guid`.

### Blocked routes and supplier input

The tool writes the review files before stopping on clashes. For an obstructed axis-aligned segment, it tests two-bend offsets of 100, 200 and 300 mm in both directions along each perpendicular axis. The first screened option appears as two intermediate XYZ points in `via_xyz_mm`. Elbows, bend radii, access and routing inside the building still need review. Gravity waste and diagonal runs require manual redesign. Update the editable HXON and rerun coordination before accepting a detour.

For a specific member contact, a supplier can return one CSV row per run, segment and member with the following header. Copy the revision, keys and XYZ values from the register. Enter the proposed diameter in mm and a supplier drawing or rule reference. Pass the file with `--supplier-rules path.csv`.

```csv
revision,run,segment,member_guid,x_mm,y_mm,z_mm,hole_mm,reference
```

The revision covers the exact IFC and route CSV bytes. Stale, duplicate, unreferenced and unmatched entries are rejected. A matched proposal stays on HOLD and still blocks IFC export. Verify the actual web, machining station, edge distances, reinforcement and supplier approval separately. The review does not modify steel, produce CNC instructions or release fabrication.

## Verification

The frame and service models are review outputs. The two frame audits match K2 with 817 members and 1,874 matched fasteners. The coordinated IFCs use the W1 frame geometry with each updated service schedule. M1 contains 143 service segments and M2 contains 141. Both screens reported zero potential clashes and 54 host crossings for review. The IFC verifier reconciled terminal positions, circuit assignments, service solids and schedule endpoints. This does not certify performance, sizing, constructability or compliance.

Open M101 and E101 in the drawing sets. Each package includes a containment CSV with segment identifiers, diameter, length, circuit count and circuit IDs. Regenerate from the Materia root.

```sh
house=framingkit/examples/housing-t2-m2.hxon
haxeon/scripts/haxeon run --project framingkit/examples -- --containment "$house" > containment.csv
haxeon/scripts/haxeon run --project framingkit/examples -- --costs framingkit/examples/housing-t2-k2.hxon "$house" > comparison.csv
```
