"""Reconcile Casa Pátio schedules and flag coordination questions, without granting release."""
import argparse
import csv
from collections import Counter, defaultdict
from itertools import combinations
from pathlib import Path

import ifcopenshell as ifc
import numpy as np

from coordinate_services import bounds, read_runs, screen
from service_geometry import hits, separation


def read(path):
    with path.open(newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def reconcile(kits, batches, cuts, joints):
    def key(r):
        return r["storey"], r.get("host", r.get("wall")), r["member"]

    parts = {key(r): r for r in kits}
    if not parts or len(parts) != len(kits) or len({r["tag"] for r in kits}) != len(kits):
        raise ValueError("Missing or duplicate member identity")
    if len(batches) != len(parts) or {key(b) for b in batches} != set(parts):
        raise ValueError("Batch and kit membership differ")
    for b in batches:
        if any(parts[key(b)][k] != b[k] for k in ("family", "profile", "length_mm", "dispatch")):
            raise ValueError("Batch mismatch " + b["member"])
    expected = defaultdict(set)
    for cut in cuts:
        tag = parts[key(cut)]["tag"]
        if cut["fastener"]:
            expected[cut["fastener"]].add(tag)
    actual = {j["fastener"]: set(j["kit_tags"].split()) for j in joints}
    if len(actual) != len(joints) or actual != expected:
        raise ValueError("Joint and machining records disagree")
    if len({r["revision"] for r in kits + joints}) != 1:
        raise ValueError("Mixed kit and joint revisions")


def bar_loss(batches):
    bars = defaultdict(list)
    for b in batches:
        if b["route"] == "BAR":
            bars[b["bar"]].append(b)
        elif b["route"] != "SHEET_REVIEW":
            raise ValueError("Resolve stock holds before comparing costs")
    loss = 0
    for bar, pieces in bars.items():
        stock = float(pieces[0]["stock_mm"])
        if not bar or len({(p["profile"], p["stock_mm"]) for p in pieces}) != 1:
            raise ValueError("Invalid stock identity")
        length = sum(float(p["length_mm"]) for p in pieces)
        if length > stock:
            raise ValueError("Bar overfilled " + bar)
        loss += (stock - length) * sum(float(p["kg"]) for p in pieces) / length
    return loss


def gaps(runs):
    # The normal IFC screen handles shared nodes including doubling back.
    for (r, a, b, radius), (s, c, d, other) in combinations(runs, 2):
        if {r["start"], r["end"]} & {s["start"], s["end"]}:
            continue
        yield separation(a, b, c, d) - radius - other, r, s


def nearby(runs, boxes, extra):
    # Screen sensitivity to an extra envelope, not a prescribed clearance.
    fixed = [box for box in boxes if not box[1]]
    low, high = map(np.array, list(zip(*fixed))[2:])
    for row, a, b, radius in runs:
        actual = {fixed[i][0] for i, _, _ in hits(a, b, radius, low, high)}
        expanded = {fixed[i][0] for i, _, _ in hits(a, b, radius+extra, low, high)}
        for tag in sorted(expanded - actual):
            yield row, tag


def footprint_inset(point, fixture):
    x, y, width, depth = (float(fixture[k + "_mm"]) for k in ("x", "y", "width", "depth"))
    u, v = point[0]-x, point[1]-y
    return min(u, v, width-u, depth-v)


def audit(folder):
    def rows(name):
        return read(folder / (name + ".csv"))

    kits, batches, joints = rows("kit-list"), rows("batch-plan"), rows("house-fixings")
    reconcile(kits, batches, rows("machining"), joints)
    model = ifc.open(str(folder / "frame.ifc"))
    if model.schema != "IFC4" or ifc.util.unit.calculate_unit_scale(model) != 1:
        raise ValueError("Expected IFC4 in metres")
    for kind, expected in (
        ("IfcMember", Counter(r["host"]+"/"+r["member"] for r in kits)),
        ("IfcMechanicalFastener", Counter(j["fastener"] for j in joints)),
    ):
        if Counter(item.Tag for item in model.by_type(kind)) != expected:
            raise ValueError(f"{kind} tags and schedule disagree")
    boxes = bounds(model)
    runs = list(read_runs(folder / "services.csv"))
    reviews, clashes = screen(runs, boxes)
    loss = bar_loss(batches)
    allowance, = [r for r in rows("costs") if r["id"] == "PT04"]
    delta = loss - float(allowance["current_qty"])
    base = [r for r in joints if len(r["kit_tags"].split()) == 1 and "anchor" in r["hardware"].lower()]
    undersides = {}
    for tag, _, low, _ in boxes:
        if ":derived:ceiling" in tag:
            undersides[tag] = min(undersides.get(tag, float("inf")), round(low[2], 3))
    levels = set(undersides.values())
    if len(levels) != 1:
        raise ValueError("Expected one M2 ceiling underside")
    ceiling, = levels
    findings = []

    def add(check, subject, value, unit, action):
        findings.append([check, subject, round(float(value), 3), unit, action])

    def label(r):
        return f"{r['run']}/{r['segment']} {r['name']}"

    add("Stock", "Pooled bar loss above PT04", delta, "kg", "Confirm charged stock and reusable tails")
    add("Stock", "PT04 rate sensitivity", delta * float(allowance["gross_unit_eur"]), "EUR",
        "Fixed bars only, sheet nesting excluded")
    for r in kits:
        if r["handling"] != "GROUP" or r["stock_hold"] == "true" or r["dispatch"].startswith("HOLD"):
            add("Handling", r["tag"]+" "+r["host"]+"/"+r["member"], r["span_mm"], "mm",
                r["handling"]+" / "+r["dispatch"]+" / stock hold "+r["stock_hold"])
    for a, b in clashes:
        add("Clash", a+" / "+b, 1, "candidate", "Inspect before coordination issue")
    for gap, r, s in sorted(gaps(runs), key=lambda x: x[0]):
        if gap <= 25:
            add("Route gap", label(r)+" / "+label(s), gap, "mm", "Check fittings, supports and installation access")
    for r, tag in nearby(runs, boxes, 10):
        add("Expanded box", label(r)+" / "+tag, 10, "mm added", "Check real section and installed envelope")
    fixtures = rows("fitout")
    for r, a, b, radius in runs:
        horizontal = np.linalg.norm((b-a)[:2])
        if r["system"] in ("cold", "hot") and not horizontal:
            for fixture in fixtures:
                if fixture["role"] == "worktop":
                    continue
                inset = footprint_inset(a, fixture)
                if inset > 0:
                    add("Supply in footprint", label(r)+" / "+fixture["id"]+" "+fixture["role"],
                        inset, "mm inside nearest edge", "Confirm actual connection point and service space")
        if r["system"] == "extract" and a[2] == b[2] and a[2]+radius < ceiling:
            add("Below ceiling", label(r), ceiling-a[2]+radius, "mm to underside",
                "Resolve visible duct, enclosure or revised routing")
        if r["system"] == "waste" and horizontal:
            add("Waste fall", label(r), 100*(a[2]-b[2])/horizontal, "%", "Check actual inverts and fitting allowances")
        if r["system"] == "waste" and a[2] >= 0 > b[2] and base:
            p = a+(b-a)*a[2]/(a[2]-b[2])
            dist, ref = min((np.linalg.norm(p[:2]-[float(j["world_"+c+"_mm"]) for c in "xy"]), j["ref"])
                            for j in base)
            add("Raft drop", label(r)+" / "+ref, dist, "mm centre distance",
                "Confirm sleeve, reinforcement and anchor layout")
    with (folder / "buildability.csv").open("w", newline="", encoding="utf-8") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(["check", "subject", "value", "unit", "review"])
        writer.writerows(findings)
    print(len(kits), "members,", len(joints), "joints,", len(runs), "segments,",
          len(reviews), "contacts,", len(clashes), "potential clashes")
    print(Counter(r[0] for r in findings))
    if clashes:
        raise SystemExit("Resolve potential clashes")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    audit(parser.parse_args().folder)
