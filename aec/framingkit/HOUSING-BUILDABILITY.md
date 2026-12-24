# Casa Pátio T2 · M2 buildability review

**Decision — retain M2 for coordination and enquiries. Hold the full steel order, site work and fabrication release.** Start by resolving the wet core and the supplier process. The two decisions affect both the foundation set-out and the kit price.

[Open decision tracker](examples/housing-release-review.csv) · [Editable model](examples/housing-t2-m2.hxon) · [Measured exceptions and checks](examples/housing-buildability.csv) · [Assembly manual](HOUSING-ASSEMBLY.md#regenerate) · [Service study](HOUSING-SERVICES.md)

This review uses the M2 study geometry and M2-A01 kit labels. It covers the scheduled structure, service lines, fit-out footprints and estimate. The study has no selected plot, supplier or approved engineering package. An open item means evidence is still needed. It does not imply a failed regulation or a confirmed physical collision.

## What the fresh M2 export established

- All 817 member tags and 1,874 fastener IDs match the IFC. Machining and kit records agree on the participating tags. The model connection audit reports zero errors and zero review items. This checks identity and geometry within the model.
- The coordinated IFC verifier matched 141 service solids in five systems, 34 electrical device positions and ten circuit groups. The nominal screen returned zero potential clashes and zero steel contacts. Adding 10 mm to the bounding-box screen found no further non-host contacts.
- **54 open host reviews at 49 locations** cover 38 ceiling contacts, six wall crossings and five drops through both floor finish and raft. Use the paired review register in the audit package, revision beginning `7e4e594e2cc5`. The W1-based study has a different revision. Never transfer decisions by mark alone.
- The closest waste drop to an anchor is ae13/1 at 360.7 mm centre-to-centre from J380. The six nonvertical waste segments descend 2.188–3.333% in path order. These figures exclude fitting bodies, sleeve dimensions and real site levels.
- The measured CSV lists 58 review rows. These include sensitivity calculations and dimensional checks. Use the tracker to assign the 17 decisions separately.

## Resolve before freezing the design

1. **Move from fixture symbols to installable plumbing.** The shower footprint f123 spans X 3659–4659 and Y 7411–8311 mm. Cold ae05/1 and hot ae11/1 rise to Z 1250 at X 4230 and Y 7900 and 7960. Their centres are 411 and 351 mm inside the nearest footprint edge. Both are in the shower area at standing height. The drawing supplies no mounting detail there. Select the mixer, wall or column, drain and tray. Redraw branches to the actual connections and repeat the seal and steel checks before setting sleeve positions. Also resolve pipe space behind the washer, basin and sink. A fixture footprint alone cannot establish a solid clash.
2. **Choose the extract route and finish.** The three horizontal ducts run below the 2800 mm ceiling underside. The bathroom and laundry ducts extend 230 mm below it and the kitchen duct 262.5 mm. Decide whether to leave them visible, provide accessible boxing or reroute. Check the cooker hood, cabinet tops, terminal and water heater together. Reprice the selected solution against the €50 M2 extract credit.
3. **Check the electrical bend and junction layout.** The 30 mm segment ed126/1 joins ec194 and ec156. The adjacent 25 mm branches ed128/2 and ed126/2 leave 5 mm between nominal envelopes. The switch branch and ed124/1 leave 7.5 mm. Obtain fitting dimensions, pulling space and junction access from the electrical designer. Test a common junction or longer offset if required. The model measures containment only. The common path serves ten circuit groups.
4. **Agree how steel is sold.** PT04 allows 133.695 kg above net. Pooled 6 and 12 m bars consume 259.860 kg above net for channels alone. The extra 126.165 kg represents **€517.28** at the study rate of €4.10/kg if all tails are charged with no credit. This excludes sheet nesting. Continuous feed assumes 12.69 kg channel loss and has a different commercial basis. Obtain both prices including setup, sheet blanks, scrap ownership, packing and unloading. Do not add the sensitivity to both routes.
5. **Validate the long parts before panelisation.** Two b1 tracks span 10,953 mm. Another 28 roof parts span 11,549 mm. A 12 m study deck allows 451 mm nominal spare length on the longest parts. Verify the actual line, vehicle, bundling, turning access, storage and lifting arrangement. Keep any splice or split subject to design review.

## Decisions and evidence needed

| Before | Owner | Open detail | Evidence to close |
|---|---|---|---|
| Site commitment | Architect and surveyor | The flat 20 × 30 m plot and orientation are placeholders. No surveyed access, utility levels or outfall. | Survey, site feasibility, planning constraints, exposure, ground investigation and connection locations. |
| Foundation set-out | Structural and drainage designers | The 180 mm raft, 300 mm extra edge depth, 108 anchors and five waste drops are provisional. The model ends ae15/2 at Z −665 mm. | Coordinate actual sewer invert, bedding, bends, inspection points, sleeves, reinforcement, anchor edge distances and corrosion isolation on one dimensioned plan. |
| Steel order | Structural engineer | Member connectivity leaves loads, stability, bearing, hold-downs, roof uplift, ridge and temporary works unresolved. | Design calculations and signed connection schedule covering wall, eave, ridge and erection conditions. Reconcile all four tags at each of the 20 seam fixings. |
| Steel order | Supplier | FERMAC wall candidates and C90S41 roof members have no confirmed common tooling. 88 sheet parts require review. | Section drawings, grade, coating, gauge, tolerances, fold deductions, tool samples, approved hardware, rejected-piece policy and marked sample. Include 40 seats, 40 ties, four straps, two channels and two plates. |
| Envelope order | Envelope and roof designers | Roof panel, insulated ceiling, EPS and cavity fill quantities do not establish continuous weather, air, vapour or thermal control. | Sections through raft edge, openings, gable, eaves, penetrations and ridge. Resolve moisture strategy, panel support, closures, fasteners, flashing, gutters and both downpipe discharges. |
| Joinery order | Architect and installer | Six doors and five windows have nominal geometry. D02 has a flush threshold and a separate terrace with 40 mm drop. | Confirm finished levels, drainage, sill pans, reveals, fixings, clear opening, approach and combined leaf sweeps including the hall. W02 is over prep space in M2. Check sash and worktop clearance there. |
| Services order | Services designers | Extract and water routes are diagrammatic. PT30 is a €3,800 allowance. No selected heating or cooling distribution layout. | Equipment schedule, loads, outdoor location, condensate, maintenance zones, hot water access, intake and transfer air, acoustic treatment, electrical protection and tested routes. |
| Room finish order | Fit-out lead | Wet-area waterproofing and tiling carry a fixed 20 m² allowance. The layered floor does not resolve shower falls or floor drain details. | Shower section, membrane upstands, drain interface, isolation valves, accessible traps, appliance replacement route and repairable finish schedule. |
| Construction issue | Project lead | Earlier pilot drawings and pricing variants coexist with M2. Model verification does not cover local approvals or rental handover. | Issue matching plan, sections, fabrication schedules, IFC and register together. Record applicable reviews, inspection results, commissioning, warranties, spare parts and maintenance access. |

## Cost and prototype decision

The [services comparison](HOUSING-SERVICES.md) carries €124,623.04 for the owner-assembled house and €127,734.37 for hired assembly. The €3,111.33 cash difference becomes a €707.17 disadvantage after the study assigns €3,818.50 to 254.57 unpaid hours. The self-assembly funding scenario is €168,682.74. PT50 has zero plot-specific extra works. Treat these as catalogue scenarios until quotes and site scope exist.

Use a supplier-reviewed trial bay before committing to the house. Include a jamb, rail, head, representative short stud and return. Check hole alignment, tool access, labels, squareness and the lining interface against agreed tolerances. Record crew hours, rejected parts and replacements. Test the eave seat, tie and four-layer ridge connection separately. The trial does not qualify the structure or the full-length handling plan.

## Repeat the screen

Run from the Materia root with Python 3.11+, IfcOpenShell, NumPy and the Haxeon launcher. The older 08d700486 checkout needs the upstream LiveModel and SlabSolid null guards from 620a6f553 to compile the IFC exporter with the current SDK. Generate a fresh directory per run. Use the same model and packing inputs throughout.

```sh
set -eu
house="$PWD/aec/framingkit/examples/housing-t2-m2.hxon"
out=$(mktemp -d)
echo "$out"
hx=haxeon/scripts/haxeon
for cmd in services fitout containment electrical costs batch-plan machining openings; do
  "$hx" run --project aec/framingkit/examples -- "--$cmd" "$house" > "$out/$cmd.csv"
done
for cmd in kit-list house-fixings assembly; do
  "$hx" run --project aec/framingkit/examples -- "--$cmd" "$house" revision=M2-A01 > "$out/$cmd.csv"
done
"$hx" run --project aec/archkit/ifc -- "$house" "$out/frame.ifc"
python3 aec/archkit/ifc/tools/housing_buildability.py "$out"
python3 aec/archkit/ifc/tools/coordinate_services.py "$out/frame.ifc" "$out/services.csv" "$out/coordination" --electrical "$out/electrical.csv"
python3 aec/archkit/ifc/tests/fixtures/verify_housing_services.py "$out/coordination/housing-services.ifc" "$out/services.csv" "$out/electrical.csv"
python3 -m unittest discover -s aec/archkit/ifc/tools
```

The CSV is a screen for this single-storey raft model. The script reconciles kit tags against cut operations and stock batches. It checks non-adjoining segment envelopes within 25 mm and repeats the IFC bounding-box screen with 10 mm extra space along each axis. These are sensitivity tests chosen for this review. Neither distance is an acceptance limit. The regular coordination tool handles shared nodes and host reviews. A box can contain empty space. A footprint is two-dimensional. Waste fall assumes flow in path order and measures centre lines. Recheck the written conclusions after any model, pricing or procurement change.
