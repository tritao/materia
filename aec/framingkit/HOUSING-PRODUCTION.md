# M2 · Steel purchasing and delivery

[House model](examples/housing-t2-m2.hxon) · [Member register](examples/housing-part-register.csv) · [Manufacturing audit](HOUSING-MANUFACTURING.md)

**Ask for a continuous-feed quote and a fixed-bar alternative that yields four 2,997 mm studs per bar.** All scenarios use the same 817 finished members and the same machining schedule. The [standard report](examples/housing-production.md) and [extended-stock report](examples/housing-production-12010.md) cover five channel batches and five sheet batches.

## Choose a purchasing route

| Channel supply scenario | Bars | Input kg | Above net kg | Member allocation |
|---|---:|---:|---:|---|
| 6 m and 12 m bars, separate runs by machining family |  | 3,745.86 | 1,132.74 | Comparison baseline |
| 6 m and 12 m bars, pooled by stock | 96 | 2,872.98 | 259.86 | [Standard cut schedule](examples/housing-batches.csv) |
| Also allow 12,010 mm bars | 90 | 2,658.95 | 45.83 | [Extended cut schedule](examples/housing-batches-12010.csv) |
| Continuous feed, 1 m startup per channel batch |  | 2,625.82 | 12.69 | Use the member register by family |

Net channel mass is 2,613.12 kg. Add 60.78 kg of sheet items before sheet nesting losses. All figures use nominal stock geometry. The continuous-feed scenario assumes no per-cut loss and no coil-end loss beyond the stated startup allowance. A supplier may charge a minimum coil quantity or extra setups. The cost model retains its original 5% allowance pending supplier prices.

### Why 10 mm matters

With a 3 mm cut allowance per finished piece and 10 mm total trim per bar, four studs require 4 × (2,997 + 3) + 10 = **12,010 mm**. The alternative uses twelve extended FERMAC-LSF02 bars and ten extended FERMAC-LSF04 bars for 88 studs. The remaining two 2,997 mm studs share other bars. Compared with the pooled 6 m and 12 m plan, this removes 214.03 kg of channel input, about 7.45%. It leaves 38.37 kg of offcuts plus 7.46 kg of cut and trim loss.

This is an exact fit with no additional margin. Ask the supplier to confirm the minimum usable stock length, saw or shear losses, end allowances and tolerances. Request the premium for extended stock and the credit for reusable offcuts. The 12,010 mm bars would be cut at the factory. The house design and longest delivered piece stay unchanged.

## Check delivery before ordering

The 12 m usable deck and 3,000 kg net steel allowance are planning inputs. All pieces pass those two checks in one group at 2,673.90 kg. Confirm packed dimensions, packaging weight, support and restraint, axle loads, access and unloading with a carrier before booking.

- A 6 m or 9 m limit excludes 30 pieces. Two FERMAC-LSF03 tracks measure 10,953 mm.
- An 11 m limit still excludes 28 pieces. The 24 C90S41 tracks, two ridge channels and two ridge plates measure 11,549 mm.
- For formed sheet items the screen uses the greater of cut length and developed width as a conservative span. Four transverse straps are 30 mm wide and about 4,322 mm long.

## Read the schedules

The batch identifies compatible stock. Each family retains its machining pattern and each piece retains its storey, host, member and mark. Join to the [member register](examples/housing-part-register.csv) using storey, host and member. Batch and family numbers are local to the study.

For each BAR row, start_mm is the offset from the stock origin after initial trim and prior cuts. Only the last row of each bar carries tail_mm. SHEET_REVIEW reserves a separate sheet process. HOLD_STOCK flags a channel that cannot fit a bar including allowances. The dispatch column independently identifies a load group or a length, mass or combined hold. A stock hold can still have a delivery group because transport is assessed on the finished design. Resolve both checks before ordering.

The planner compares separate family runs with best-fit decreasing cuts pooled by stock. It tries each preferred starting size and reduces filled bars to the shortest offered fit. It selects the least purchased length, breaking ties by bar count. This is a heuristic. It assumes compatible grade and coating within each stock batch and does not model sequencing restrictions, tooling reach or residual inventory. Dispatch groups use longest first, placing each piece in the first group with sufficient remaining mass allowance. No structural splices are introduced.

## Attachments for the steel request

The [Portuguese request](PATAIAS-RFQ.md) uses the current M3 totals. Generate matching attachments from the Materia root on the day you send it.

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
out=$(mktemp -d)
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --part-register "$house" > "$out/part-register.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --machining "$house" > "$out/machining.csv"
```

## Try a supplier offer

Run from the Materia root. Dimensions are millimetres. Payload is the available allowance for steel in kg. Use the same options for the report and its schedule.

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m2.hxon"
out=aec/framingkit/build/housing/production
mkdir -p "$out"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --production "$house" > "$out/standard.md"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --batch-plan "$house" > "$out/standard.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --production "$house" extra=12010 > "$out/extended.md"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --batch-plan "$house" extra=12010 > "$out/extended.csv"
```

Defaults are `short=6000 long=12000 extra=0 kerf=3 trim=10 startup=1000 deck=12000 payload=3000`. Set short and long equal for a single stock size. An optional extra size must exceed long. A value of zero disables the extra size. For an example with holds, run both commands with `deck=6000 payload=1500 long=6000`.
