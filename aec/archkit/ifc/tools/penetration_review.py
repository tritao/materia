"""Drawing and review register for the conservative service screen. Units are mm."""
import csv
from collections import Counter, defaultdict
from html import escape
from pathlib import Path

import numpy as np

from service_geometry import hits, separation


def csv_out(path, fields, rows):
    with path.open("w", newline="", encoding="utf-8") as file:
        writer = csv.DictWriter(file, fields, lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)


def category(tag, original, kind):
    if kind == "IfcMember":
        return "steel"
    if kind != "IfcBuildingElementPart":
        return "obstruction"
    if "/sheathing/" in original:
        return "wall"
    suffix = tag.split(":derived:")[-1]
    return suffix if suffix in ("raft", "finish", "ceiling") else "other"


def detour(index, runs, boxes, low, high, allowed):
    """Try a rectangular jog. Preserve both endpoints and screen all three legs."""
    row, a, b, radius = runs[index]
    axes = np.flatnonzero(b-a)
    if len(axes) != 1 or row["system"] == "waste":
        return ""
    for distance in (100, 200, 300):
        for axis in range(3):
            if axis == axes[0]:
                continue
            for sign in (-1, 1):
                delta = np.eye(3)[axis]*distance*sign
                points = [a, a+delta, b+delta, b]
                for j, (u, v) in enumerate(zip(points, points[1:])):
                    if any(not boxes[i][1] or boxes[i][0] not in allowed
                           for i, _, _ in hits(u,v,radius,low,high)):
                        break
                    node = row["start"] if j == 0 else row["end"] if j == 2 else None
                    for k, (other, c, d, r) in enumerate(runs):
                        if k == index:
                            continue
                        if node in (other["start"], other["end"]):
                            leg = v-u if j == 0 else u-v
                            branch = d-c if node == other["start"] else c-d
                            if leg @ branch <= 0 or np.linalg.norm(np.cross(leg,branch)) > 1e-8:
                                continue
                        if separation(u,v,c,d) <= radius+r:
                            break
                    else:
                        continue
                    break
                else:
                    return " via ".join(" ".join(f"{n:g}" for n in p) for p in points[1:3])
    return ""


class Review:
    def __init__(self, runs, boxes, parts, revision, rules=None):
        self.runs, self.boxes, self.parts = runs, boxes, parts
        self.revision = revision
        self.low, self.high = (np.array([box[i] for box in boxes]) for i in (2,3))
        self.steel = np.array([i for i, p in enumerate(parts) if p[0] == "IfcMember"], dtype=int)
        self.rows, self.rules = [], {}
        ids = [(r["run"],r["segment"]) for r, *_ in runs]
        if len(set(ids)) != len(ids):
            raise ValueError("Duplicate run/segment")
        if rules:
            with Path(rules).open(newline="", encoding="utf-8") as stream:
                for rule in csv.DictReader(stream):
                    key = (rule["run"], rule["segment"], rule["member_guid"])
                    if rule["revision"] != revision or key in self.rules or not rule["reference"].strip():
                        raise ValueError("Stale, duplicate or unreferenced supplier rule")
                    self.rules[key] = rule

    def record(self, n, contacts):
        row, a, b, radius = self.runs[n]
        groups = defaultdict(list)
        for (tag, review), items in contacts.items():
            for i, first, last in items:
                kind, guid, original = self.parts[i]
                cat = category(tag, original, kind)
                groups[cat, tag, "" if review else guid].append((i,first,last))
        alternative = None
        for (cat, tag, guid), items in sorted(groups.items()):
            indices, first, last = zip(*items)
            mid = a+(b-a)*((min(first)+max(last))/2)
            lo = self.low[list(indices)].min(axis=0)
            hi = self.high[list(indices)].max(axis=0)
            axis = 2 if cat in ("ceiling","raft","finish") else int(np.argmin(hi-lo))
            through = min(a[axis],b[axis]) <= lo[axis]+1e-6 and max(a[axis],b[axis]) >= hi[axis]-1e-6
            if cat == "raft" and a[2] != b[2]:
                t = (hi[2]-a[2])/(b[2]-a[2])
                if 0 <= t <= 1:
                    mid = a+(b-a)*t
            action = {"raft":"Coordinate cast-in sleeve", "finish":"Coordinate finish seal",
                      "ceiling":"Check board and seal", "wall":"Check linings and seals",
                      "other":"Identify host", "steel":"Hold for supplier or reroute",
                      "obstruction":"Resolve obstruction"}[cat]
            nearest, hole, reference = "", "", ""
            if len(self.steel):
                gap = np.maximum(0, np.maximum(self.low[self.steel]-mid, mid-self.high[self.steel]))
                nearest = self.parts[self.steel[np.linalg.norm(gap,axis=1).argmin()]][2]
            if cat == "steel":
                rule = self.rules.pop((row["run"],row["segment"],guid), None)
                if rule:
                    station = [float(rule[k+"_mm"]) for k in "xyz"]
                    if not np.allclose(station, mid, rtol=0, atol=0.051):
                        raise ValueError("Supplier location differs from member contact")
                    size = float(rule["hole_mm"])
                    if not np.isfinite(size) or size < radius*2:
                        raise ValueError("Invalid supplier hole diameter")
                    hole, reference = size, rule["reference"]
                    action = "Factory hole candidate; verify web and station"
            if guid and not hole and alternative is None:
                alternative = detour(n,self.runs,self.boxes,self.low,self.high,
                                     {host for host, review in contacts if review})
            self.rows.append(dict(run=row["run"], segment=row["segment"], name=row["name"],
                system=row["system"], host=tag, category=cat, envelope_mm=radius*2,
                x_mm=round(float(mid[0]),1), y_mm=round(float(mid[1]),1), z_mm=round(float(mid[2]),1),
                extent="through" if through else "partial", nearest_member=nearest,
                member_guid=guid if cat == "steel" else "", hole_mm=hole, reference=reference,
                action=action, via_xyz_mm=(alternative or "") if guid and not hole else "",
                status="HOLD" if guid else "REVIEW", reviewer="", decision="", revision=self.revision))

    def write(self, folder, clashes):
        if self.rules:
            raise ValueError("No matching member contact for supplier rule")
        # A vertical waste drop through the finish and raft shares one sleeve location.
        drops = {(r["run"],r["segment"],r["x_mm"],r["y_mm"]) for r in self.rows if r["category"]=="raft"}
        marks, quantities = {}, Counter()
        for row in self.rows:
            cat = row["category"]
            key = row["run"],row["segment"],row["x_mm"],row["y_mm"]
            if cat not in ("finish","raft") or key not in drops:
                key += (row["host"],row["member_guid"])
            row["mark"] = marks.setdefault(key, f"P{len(marks)+1:02}")
            for item in {"raft":["Sleeve allowance"], "finish":["Floor seal location"],
                         "ceiling":["Ceiling seal location"], "wall":["Lining protection","Wall seal location"],
                         "steel":["Edge protection review"]}.get(cat,[]):
                quantities[item,row["system"],row["envelope_mm"]] += 1
        fields = ("mark run segment name system host category envelope_mm x_mm y_mm z_mm extent "
                  "nearest_member member_guid hole_mm reference action via_xyz_mm status reviewer decision revision")
        csv_out(folder/"housing-review.csv", fields.split(), self.rows)
        csv_out(folder/"housing-allowances.csv", ["item","system","envelope_mm","locations"],
                [dict(item=item,system=system,envelope_mm=d,locations=q)
                 for (item,system,d),q in sorted(quantities.items())])
        draw(folder/"housing-review.html", self.rows, self.boxes, self.parts, self.revision, clashes)


def draw(path, rows, boxes, parts, revision, clashes):
    """Printable plan keys with a dimension register. Keep SVG labels in paper space."""
    styles = """
    body{font:14px system-ui;color:#172f39;margin:auto;max-width:1120px;padding:24px}
    h1{font-size:28px;letter-spacing:-.7px;margin:6px 0}
    header{border-top:5px solid #163b46;padding-top:12px;color:#206c69;font-weight:700}
    small{color:#506672}p{line-height:1.55}svg{width:100%;background:#fafbf9}
    table{width:100%;border-collapse:collapse;font-size:12px}
    td,th{padding:6px;text-align:left;border-bottom:1px solid #d5dfe0}
    th{background:#163b46;color:white}tr:nth-child(even){background:#f0f5f4}
    td:first-child{font-weight:bold}tr:target{background:#ffe5ac}a{color:inherit}
    @page{size:A3 landscape;margin:12mm}
    @media print{body{padding:0;max-width:none}section{break-before:page}
    svg{height:225mm}tr{break-inside:avoid}thead{display:table-header-group}}
    """
    palette = dict(electrical="#6442a0",cold="#246dab",hot="#bd4327",waste="#8b5a2b",extract="#00776d",telecom="#8a6400",rain="#3b6f8f",refrigerant="#b0489a",condensate="#2f8fa8")
    walls = [(low, high) for (_,_,low,high), (_,_,original) in zip(boxes,parts) if "/sheathing/" in original]
    title = f"Service penetrations · {revision[:12]}"
    out = [f'<!doctype html><meta charset="utf-8"><title>{title}</title><style>{styles}</style>']
    legend = " &nbsp; ".join(f'<b style="color:{color}">● {key}</b>' for key,color in palette.items())
    points = [p[:2] for pair in walls for p in pair]+[[r["x_mm"],r["y_mm"]] for r in rows]
    if points:
        xmin,ymin = np.min(points,axis=0)
        xmax,ymax = np.max(points,axis=0)
        scale = min(960/max(1,xmax-xmin),610/max(1,ymax-ymin))
        def xy(x,y):
            return 540+(x-(xmin+xmax)/2)*scale, 360-(y-(ymin+ymax)/2)*scale
    for page, (label, kinds) in enumerate([("Floor and wall interfaces",{"raft","finish","wall","other"}),
                                             ("Ceiling interfaces",{"ceiling"}),
                                             ("Steel and obstructions",{"steel","obstruction"})],1):
        chosen = {r["mark"]:r for r in rows if r["category"] in kinds}
        if not chosen:
            continue
        out.append(f'<section><header>P10{page} &nbsp; / &nbsp; {title} · REVIEW ONLY</header>'
                   f'<h1>{label} · {len(chosen)} locations</h1>{legend}'
                   '<p>Plan, +Y up · Coordinates in mm from IFC origin · Click a mark for details. '
                   'Symbols enlarged. Do not scale or drill from this sheet.</p>'
                   '<svg viewBox="0 0 1080 720" xmlns="http://www.w3.org/2000/svg">')
        for low, high in walls:
            x,y = xy(low[0],high[1])
            w,h = (np.array(high[:2])-low[:2])*scale
            out.append(f'<rect x="{x:.2f}" y="{y:.2f}" width="{w:.2f}" height="{h:.2f}" fill="#b9c9cd"/>')
        occupied = []
        dots = {mark:xy(r["x_mm"],r["y_mm"]) for mark,r in chosen.items()}
        for mark, (x,y) in dots.items():
            color = palette.get(chosen[mark]["system"],"#333")
            options = ((x+dx*step,y+dy*step) for step in range(1,len(dots)+3)
                       for dx,dy in [(26,-18),(26,18),(-26,-18),(-26,18),(0,26),(0,-26),(36,0),(-36,0)])
            u,v = next(((u,v) for u,v in options if 20<u<1060 and 12<v<708
                        and all(abs(u-s)>41 or abs(v-t)>23 for s,t in occupied)
                        and all(abs(u-s)>21 or abs(v-t)>14 for s,t in dots.values())),(x,y))
            occupied.append((u,v))
            out.append(f'<a href="#{mark}"><path d="M{x} {y}L{u} {v}" stroke="{color}"/>'
                       f'<circle cx="{x}" cy="{y}" r="4" fill="{color}"/>'
                       f'<rect x="{u-18}" y="{v-10}" width="36" height="20" rx="4" fill="{color}"/>'
                       f'<text x="{u}" y="{v+4}" text-anchor="middle" fill="white" font-size="12">{mark}</text></a>')
        out.append('</svg></section>')
    out.append(f'<section><header>P104 &nbsp; / &nbsp; {title} · REVIEW ONLY</header>'
               f'<h1>{len(rows)} contacts · {len(clashes)} potential clashes</h1>'
               '<p>One mark may cross several layers. Ø is the route envelope. Nearest steel is for orientation only. '
               'Check the review CSV for member contacts, proposals and sign-off fields.</p>'
               '<table><thead><tr><th>Mark<th>Service<th>Host<th>Ø<th>X / Y / Z (mm)<th>Extent<th>Review</thead><tbody>')
    seen = set()
    for r in sorted(rows,key=lambda r:r["mark"]):
        mark = r["mark"]
        out.append('<tr>' if mark in seen else f'<tr id="{mark}">')
        seen.add(mark)
        for value in (mark,r["name"]+"/"+r["segment"],r["host"],r["envelope_mm"],
                      " / ".join(str(r[k+"_mm"]) for k in "xyz"),r["extent"],r["action"]):
            out.append(f'<td>{escape(str(value))}</td>')
        out.append('</tr>')
    out.append('</tbody></table></section>')
    path.write_text("\n".join(out),encoding="utf-8")
