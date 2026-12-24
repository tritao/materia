# Casa Pátio T2 · M2 manufacturing review

[Audit and trial results](examples/housing-manufacturing.md) · [Member register](examples/housing-part-register.csv) · [Standardisation comparisons](examples/housing-standardisation.csv) · [Editable house](examples/housing-t2-m2.hxon)

## Decisions for the first supplier enquiry

**Keep the M2 cuts as drawn. Ask the supplier to review one common eave seat.** The current order contains 817 pieces in 53 blank sizes and 113 machining families. Of these, 760 pieces have at least one match. Keep the 57 singletons individually marked. Members with matching schedules still need location labels and confirmation of grade, coating, orientation and installation requirements.

| Question | Finding | Action |
|---|---|---|
| Can the roof use a single eave seat? | 36 seats have a centred foot hole. Four have it 10 mm off centre. The trial shifts those four seats 7 mm along cassette X and resolves their mating holes again. | Review the changed connections on cassette 1 at wall b1, bays 4, 9, 15 and 16. Keep the current drawings until the entire revision is checked. |
| Should the two close stud lengths be combined? | The b2 stud and b3 window jamb differ by 12.9 mm. A shorter cut removes about 40 g and moves a dimple. | Keep their separate lengths. The wall head and opening geometry control the fit. |
| Can the longest parts be supplied and delivered? | 24 C90S41 tracks, two ridge channels and two ridge plates are 11,549 mm long. Two FERMAC-LSF03 tracks are 10,953 mm long. | Ask for forming, loading and delivery limits before considering any splice or change to the frame. |
| Where is the biggest repeated run? | 240 C90S41 posts use the same 297 mm cut and machining pattern. Another 12 posts have the same blank with different orientation. | Batch by family and retain the original installation marks. |
| What tooling needs confirmation? | The schedule includes 5.1 and 12 mm connection holes, dimples, swages, chamfers, web and lip notches, strip cuts, folds and bevels. | Ask which operations the line supports and which need secondary processing. Request a sample of each process before ordering. |

The seat trial reduces the full-house count from 113 to 112 families. Steel mass and operation counts stay the same. The possible benefit is one fewer setup and one fewer seat type to sort on site. Labour and setup costs remain unpriced. The connection audit checks matching geometry and connectivity. A focused solid test checks the four trial seats and their pins against the south wall track and nearby studs. Neither test establishes structural capacity or production approval.

## How to read the files

- The audit covers steel the shop cuts and machines. M2 has no other steel members. A [Z purlin roof](HOUSING-M3-Z-ROOF.md#where-the-steel-is-counted) is bought in, so the report labels its scope and reconciles both parts. `--steel` prints that reconciliation as CSV.
- A blank groups the same stock section, gauge, developed width and cut length. Width and mass use nominal stock geometry before bend deductions, waste and offcuts.
- A family also matches the role, orientation, sloped cuts, strip or fold geometry and the complete set of local operations. The tool comparison preserves multiplicity, direction, dimensions, bore axes, seat geometry and stations. Placement, fastener IDs, mate names and operation list order do not affect the match. Numeric keys use six decimal places to remove arithmetic noise.
- The earlier cost study counts 115 patterns using its original estimate key. The 113 families here use different grouping rules. Compare the trial with the 113-family baseline. Only one family is eliminated in the trial.
- Family IDs are report-local. Join the register to the machining schedule by storey, host (the machining CSV calls this wall) and member. The family with more copies is preferred, with shorter cuts winning ties.
- The optional 15 mm search window is a design study assumption. Both cut length difference and maximum corresponding tool station shift must fit the window. It grants no manufacturing tolerance. Each proposal points to a retained family to avoid chains. The impact column covers that group alone and excludes changes to mating parts.
- The seat trial has a separate geometric search. It prefers a centred foot where the solver can retain an uplift tie and otherwise keeps the original fallback. The generated machining schedule, house model and budget remain unchanged.

## Regenerate from Materia

Run the following commands at the repository root with the workspace Haxeon SDK. Substitute another framed HXON to review a different design. The report and register read the same resolved wall, floor and roof schedules as the machining export.

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m2.hxon"
out=aec/framingkit/build/housing/manufacturing
mkdir -p "$out"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --manufacturing "$house" 15 > "$out/review.md"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --part-register "$house" > "$out/register.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --standardisation "$house" 15 > "$out/options.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --machining "$house" > "$out/machining.csv"
```
