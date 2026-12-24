#!/usr/bin/env python3
"""Reconcile the committed Casa Patio registers and try the coverage rule on them.

Reads files with `git show` and writes nothing. Run from any directory of the repository.
  python3 app/plans/assembly-audit/quantities/check_quantities.py [--rev 87cfe9e57]
"""
import argparse
import collections
import copy
import csv
import io
import subprocess

FOLDER = "aec/framingkit/examples/"
FILES = {
    "register": "housing-part-register.csv",
    "bars": "housing-batches.csv",
    "kits": "housing-kit-list.csv",
    "costs": "housing-m3-costs.csv",  # its baseline column is M2
    "later": "housing-m3-h01-costs.csv",
    "fixings": "housing-house-fixings.csv",
    "boards": "housing-envelope-cuts.csv",
    "cabinet": "housing-kitchen-cuts.csv",
}
KERF, TRIM = 3.0, 10.0  # mm, ProductionLimits defaults


def load(rev):
    data = {}
    for name, file in FILES.items():
        text = subprocess.run(["git", "show", f"{rev}:{FOLDER}{file}"], check=True,
                              capture_output=True, text=True).stdout
        data[name] = list(csv.DictReader(io.StringIO(text)))
    return data


def path(row):
    return "/".join((row["storey"], row["host"], row["member"]))


def cover(leaves, claims):
    """Every physical leaf needs one disposition. A claim is (supply line, leaf)."""
    owners = collections.defaultdict(list)
    for line, leaf in claims:
        owners[leaf].append(line)
    errors = [f"unresolved {leaf}" for leaf in leaves if leaf not in owners]
    errors += [f"claimed twice {leaf}" for leaf, lines in owners.items() if len(lines) > 1]
    errors += [f"claim without a part {leaf}" for leaf in owners if leaf not in set(leaves)]
    return errors


def bars_of(rows):
    result = collections.defaultdict(list)
    for row in rows:
        if row["route"] == "BAR":
            result[row["bar"]].append(row)
    return result


def ordered_kg(rows):
    return sum(float(cuts[0]["stock_mm"]) * float(cuts[0]["kg"]) / float(cuts[0]["length_mm"])
               for cuts in bars_of(rows).values())


def check(data, steel_basis="net"):
    errors = []

    def same(label, a, b, tolerance):
        if abs(a - b) > tolerance:
            errors.append(f"{label}: {a:.6f} != {b:.6f}")

    quantity = {row["id"]: float(row["baseline_qty"] or 0) for row in data["costs"]}
    parts = [path(row) for row in data["register"]]
    if len(parts) != len(set(parts)):
        errors.append("duplicate part path")
    errors += cover(parts, [(row["bar"] or row["batch"], path(row)) for row in data["bars"]])
    errors += cover(parts, [(row["kit"], path(row)) for row in data["kits"]])

    net = sum(float(row["stock_kg"]) for row in data["register"])
    rounding = len(parts) * 1e-6
    same("kit mass", sum(float(row["kg"]) for row in data["kits"]), net, rounding)
    same("bar mass", sum(float(row["kg"]) for row in data["bars"]), net, rounding)
    same("PT02 + PT03", quantity["PT02"] + quantity["PT03"], net, rounding)
    same("member count", quantity["members"], len(parts), 0)
    same("PT04 stock loss", quantity["PT04"], 0.05 * quantity["steel_kg"], 1e-5)
    for name, cuts in bars_of(data["bars"]).items():
        at = TRIM
        for cut in cuts:
            same(f"{name} offset", float(cut["start_mm"]), at, 1e-3)
            at += float(cut["length_mm"]) + KERF
        same(f"{name} length", at + float(cuts[-1]["tail_mm"] or 0), float(cuts[0]["stock_mm"]), 1e-3)
    if steel_basis == "ordered" and quantity["PT04"] > 0:
        errors.append("ordered steel already holds stock loss, so PT04 repeats it")

    same("fixings", len({row["fastener"] for row in data["fixings"]}),
         quantity["rivets"] + quantity["anchors"], 0)
    for batch in ("wall", "pooled"):  # alternatives, so each must match alone
        for product, measure in (("lining", "lining_m2"), ("sheathing", "board_m2")):
            area = sum(float(row["net_m2"]) for row in data["boards"]
                       if row["batch"] == batch and row["product"] == product)
            same(f"{batch} {product}", area, quantity[measure], 1e-3)
    same("cabinet blanks", len({row["part"] for row in data["cabinet"]}),
         6 * quantity["storage_bases_600"], 0)
    return errors


def mutations(data):
    def changed(edit):
        copied = copy.deepcopy(data)
        edit(copied)
        return check(copied)

    yield "same member on two bars", changed(lambda d: d["bars"].append(dict(d["bars"][0])))
    yield "member missing from its kit", changed(lambda d: d["kits"].pop())
    yield "one length in metres", changed(
        lambda d: d["bars"][0].update(length_mm=str(float(d["bars"][0]["length_mm"]) / 1000)))
    yield "both board plans ordered", changed(
        lambda d: [row.update(batch="pooled") for row in d["boards"]])
    yield "bar mass priced with PT04", check(data, steel_basis="ordered")


def lugs():
    """The seven active leaves asserted by NestedAssemblyTests.combined."""
    leaves = ["e1/c1", "e1/c2", "e2/c1", "e2/c2", "c1", "f1/1", "f1/3"]
    make = [("Make lug b1", leaf) for leaf in leaves]
    assert len(cover(leaves, [])) == 7, "Today: no supply line, and nothing says so"
    assert cover(leaves, make) == []
    assert cover(leaves, make + [("Make lug b1", "f1/2")]) == ["claim without a part f1/2"]
    assert cover(leaves, make + [("Make pair c1", "e1/c1")]) == ["claimed twice e1/c1"]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--rev", default="87cfe9e57")
    data = load(parser.parse_args().rev)
    errors = check(data)
    for error in errors:
        print("ERROR", error)
    missed = []
    for name, found in mutations(data):
        print(f"{'caught' if found else 'MISSED'}  {name}")
        if not found:
            missed.append(name)
    lugs()

    register, bars = data["register"], data["bars"]
    quantity = {row["id"]: float(row["baseline_qty"] or 0) for row in data["costs"]}
    channel = sum(float(row["kg"]) for row in bars if row["route"] == "BAR")
    above = ordered_kg(bars) - channel
    later = {row["id"]: float(row["current_qty"] or 0) for row in data["later"]}
    print(f"{len(register)} parts, {len({row['mark'] for row in register})} distinct marks")
    print(f"net steel {channel:.2f} kg channel + {quantity['steel_kg'] - channel:.2f} kg sheet")
    print(f"{len(bars_of(bars))} bars, {ordered_kg(bars):.2f} kg ordered, {above:.2f} kg above net")
    print(f"PT04 allows {quantity['PT04']:.2f} kg, bars need {above - quantity['PT04']:.2f} kg more")
    print(f"kit_kg summed by row {sum(float(row['kit_kg']) for row in data['kits']):.2f} kg")
    print(f"M3 steel moved {later['steel_kg'] - quantity['steel_kg']:+.4f} kg since this register")
    raise SystemExit(bool(errors or missed))


if __name__ == "__main__":
    main()
