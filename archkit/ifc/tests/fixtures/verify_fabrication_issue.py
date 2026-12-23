"""Compare the member identities, marks and lengths packaged in one fabrication issue."""
import argparse
import csv
import io
import math
from zipfile import ZipFile

import ifcopenshell
import ifcopenshell.validate
from ifcopenshell.util.element import get_psets


# Independent FreeCAD dimensions in mm (web, flange, lip, gauge).
CHANNELS = {
    "C90S41": (90, 41, 8, 1.5),
    "C90S41-0.838": (90, 41, 8, 0.8382),
    "C150S41": (150, 41, 8, 0.8382),
    "C200S70-2.0": (200, 70, 20, 2),
    "C250S75-2.5": (250, 75, 20, 2.5),
    "C250S75-3.0": (250, 75, 20, 3),
    "U153S41": (153, 41, 0, 0.8382),
    # FERMAC Light Steel Framing, catalog page 3.
    "FERMAC-LSF01": (93, 43, 0, 1.5),
    "FERMAC-LSF02": (90, 43, 15, 1.5),
    "FERMAC-LSF03": (153, 43, 0, 1.5),
    "FERMAC-LSF04": (150, 43, 15, 1.5),
}


def verify_finishes(model, takeoff):
    """Measure installed panels from their IFC geometry, including raking cuts."""
    import ifcopenshell.geom as geom
    from ifcopenshell.util.element import get_material
    from ifcopenshell.util.shape import get_volume

    totals = {}
    seen = set()
    settings = geom.settings()
    room_roles = ("floor-finish", "skirting", "room-ceiling")
    room_tags = {r["wall"] for r in takeoff if any(marker in r["wall"] for marker in
                 (":derived:finish-", ":derived:skirting-", ":derived:ceiling-")) and "/" in r["wall"]}
    for part in model.by_type("IfcBuildingElementPart"):
        if part.ObjectType in room_roles:
            host = part.Tag
            room_tags.remove(host)
            parent = part.Decomposes[0].RelatingObject
            assert parent.is_a("IfcSlab") and parent.Representation is None
            source = get_psets(parent)["CadKitProperties"]["ifc.ArchKit.Source"]
            assert host.startswith(source + "/")
        elif "/sheathing/" in (part.Tag or ""):
            host = part.Tag.split("/sheathing/")[0]
        elif part.Decomposes and part.Decomposes[0].RelatingObject.is_a("IfcCovering"):
            ceiling = part.Decomposes[0].RelatingObject
            assert ceiling.PredefinedType == "CEILING"
            assert ceiling.ContainedInStructure[0].RelatingStructure.is_a("IfcBuildingStorey")
            assert part.ObjectType in ("lining", "insulation")
            assert part.Tag.startswith(ceiling.Tag + "/" + part.ObjectType + "/")
            host = ceiling.Tag
        else:
            continue
        assert part.Tag not in seen, part.Tag
        seen.add(part.Tag)
        material = get_material(part).Name
        props = get_psets(part)
        thickness = props["Pset_MateriaPart"]["Thickness"]
        quantities = props["Qto_MateriaPart"]
        if material in ("EPS", "Rock wool") and part.ObjectType not in room_roles:
            assert part.PredefinedType == "INSULATION"
        solid = geom.create_shape(settings, part)
        volume = get_volume(solid.geometry)
        assert volume > 0
        assert math.isclose(volume, quantities["NetVolume"], abs_tol=1e-9), part.Tag
        assert math.isclose(volume / thickness, quantities["NetArea"], abs_tol=1e-7), part.Tag
        key = (host, material, f"{thickness * 1000:g} mm")
        totals.setdefault(key, []).append(volume)
    assert not room_tags, room_tags
    for (wall, material, spec), volumes in totals.items():
        row, = [r for r in takeoff if r["wall"] == wall and r["material"] == material and r["specification"] == spec]
        assert int(row["pieces"]) == len(volumes)
        assert math.isclose(float(row["volume_m3"]), sum(volumes), abs_tol=1e-8)
        assert math.isclose(float(row["area_m2"]), sum(volumes)*1000/float(spec.split()[0]), abs_tol=1e-7)


def verify_stock(cuts, takeoff):
    if not takeoff or "stock_kg" not in takeoff[0]:
        return
    lengths = {}
    for cut in cuts:
        if cut["profile"] in CHANNELS:
            lengths.setdefault((cut["wall"], cut["profile"]), []).append(float(cut["length_mm"]))
    for (host, profile), pieces in lengths.items():
        web, flange, lip, gauge = CHANNELS[profile]
        item, = [r for r in takeoff if r["wall"] == host and r["specification"] == profile]
        assert int(item["pieces"]) == len(pieces)
        assert item["sku"] == "lsf_profile_" + profile.lower()
        kg = sum(pieces) * (web + 2*(flange + lip)) * gauge * 7850 / 1e9
        assert math.isclose(float(item["stock_kg"]), kg, abs_tol=1e-6)


def verify_floors(members, machining, takeoff):
    """Compare panel-local IFC mesh bounds, opposing dimple centres and steel totals."""
    import numpy as np
    from ifcopenshell.util.placement import get_local_placement

    contacts = {"joist": set(), "rim-track": set()}
    totals = {}
    seen = set()
    for row in machining:
        role = row["role"]
        if role not in contacts:
            continue
        host = row["wall"]
        tag = host + "/" + row["member"]
        x, y = float(row["along_mm"]), float(row["elevation_mm"])
        length = float(row["length_mm"])
        station = float(row["station_mm"])
        assert 0 <= station <= length
        joist = role == "joist"
        if row["operation"] == "FLANGE_DIMPLE":
            px, py = (x + 20.5, y + station) if joist else (x + station, y + 20.5)
            contacts[role].add((host, round(px, 5), round(py, 5)))
        if tag in seen:
            continue
        seen.add(tag)
        member = members[tag]
        assert member.ObjectType == role
        assert member.PredefinedType == ("USERDEFINED" if joist else "MEMBER")
        parent = member.Decomposes[0].RelatingObject
        assert parent.is_a("IfcSlab") or (parent.is_a("IfcCovering") and parent.PredefinedType == "CEILING")
        assert parent.Representation is None
        transform = np.linalg.inv(get_local_placement(parent.ObjectPlacement)) @ get_local_placement(member.ObjectPlacement)
        mesh = member.Representation.Representations[0].Items[0]
        points = np.asarray(mesh.Coordinates.CoordList)
        local = 1000 * (points @ transform[:3, :3].T + transform[:3, 3])
        if row.get("joist_axis") == "x":
            across = max(float(r["along_mm"]) + 41 for r in machining
                         if r["wall"] == host and r["role"] == "joist")
            local = np.column_stack((across - local[:, 1], local[:, 0], local[:, 2]))
        web = CHANNELS[row["profile"]][0]
        width, depth = (41, length) if joist else (length, 41)
        np.testing.assert_allclose(local.min(axis=0), [x, y, 0], atol=0.001)
        np.testing.assert_allclose(local.max(axis=0), [x + width, y + depth, web], atol=0.001)
        totals.setdefault((host, row["profile"]), []).append(length)
    assert contacts["joist"] == contacts["rim-track"]
    for (host, profile), lengths in totals.items():
        total, = [r for r in takeoff if r["wall"] == host and r["specification"] == profile]
        assert int(total["pieces"]) == len(lengths)
        assert math.isclose(float(total["length_m"]) * 1000, sum(lengths), abs_tol=0.001)


def verify_cassettes(model, panels, takeoff):
    """Express steel and EPS in the same measured face coordinates as the schedules."""
    import numpy as np
    from ifcopenshell.util.placement import get_local_placement

    insulation = {m.Tag: m for m in model.by_type("IfcBuildingElementPart") if m.ObjectType == "top-insulation"}
    assert len(insulation) == sum(bool(p["panel"]) for p in panels)
    covered = {}
    frames, ridges, totals = {}, {}, {}
    for p in panels:
        def vector(prefix):
            return np.array([float(p[prefix + "_" + a]) for a in "xyz"])

        host = p["cassette"]
        x, y, n, origin = (vector(key) for key in ("x", "y", "n", "origin"))
        np.testing.assert_allclose(np.cross(x, y), n, atol=1e-8)
        assert n[2] > 0 and y[2] > 0
        assert p["edges"] == ("RAKE/RAKE/EAVE/RIDGE" if p["neighbor"] else "RAKE/RAKE/EAVE/HIGH")
        frame = np.eye(4)
        frame[:3, :3] = np.column_stack([x, y, n])
        frame[:3, 3] = origin / 1000
        start = origin + y * float(p["width_mm"])
        ridges[host] = (start, start + x * float(p["length_mm"]), p["neighbor"])
        if not p["panel"]:
            # An independently modeled covering replaces the tapered EPS stock.
            assert host not in frames and float(p["eps_trim_mm"]) == 0
            area = float(p["length_mm"]) * float(p["width_mm"]) / 1e6
            rows = [r for r in takeoff if r["wall"] == host and float(r["area_m2"]) > 0]
            assert rows and all(math.isclose(float(r["area_m2"]), area, abs_tol=1e-8) for r in rows)
            for row in rows:
                t = float(row["specification"].split()[0])
                assert math.isclose(float(row["volume_m3"]), area * t / 1000, abs_tol=1e-8)
            covered[host] = [(r["material"], float(r["volume_m3"])) for r in rows]
            frame[:3, 3] -= n * float(p["depth_mm"]) / 1000
            frames[host] = frame
            continue
        assert host not in covered
        part = insulation[host + "/eps/" + p["panel"]]
        assert part.Decomposes[0].RelatingObject.is_a("IfcRoof")
        transform = np.linalg.inv(frame) @ get_local_placement(part.ObjectPlacement)
        points = np.asarray(part.Representation.Representations[0].Items[0].Coordinates.CoordList)
        local = 1000 * (points @ transform[:3, :3].T + transform[:3, 3])
        u, v, length, width, lo, hi = (float(p[k]) for k in (
            "x_mm", "y_mm", "panel_length_mm", "panel_width_mm", "low_mm", "high_mm"))
        for station, height in ((v, lo), (v + width, hi)):
            edge = local[np.isclose(local[:, 1], station, atol=0.001)]
            np.testing.assert_allclose(edge.min(axis=0), [u, station, 0], atol=0.001)
            np.testing.assert_allclose(edge.max(axis=0), [u + length, station, height], atol=0.001)
        volume = length * width * (lo + hi) / 2e9
        assert math.isclose(get_psets(part)["Qto_MateriaPart"]["NetVolume"], volume, abs_tol=1e-8)
        totals.setdefault(host, []).append(volume)
        frame[:3, 3] -= n * float(p["depth_mm"]) / 1000
        frames[host] = frame
    for host, (start, end, neighbor) in ridges.items():
        if neighbor:
            other_start, other_end, back = ridges[neighbor]
            assert back == host
            np.testing.assert_allclose([start, end], [other_end, other_start], atol=0.001)
        else:
            assert sum(k.rsplit("/", 1)[0] == host.rsplit("/", 1)[0] for k in ridges) == 1
        if host in covered:
            continue
        row, = [r for r in takeoff if r["wall"] == host and r["material"] == "EPS"]
        assert int(row["pieces"]) == len(totals[host])
        assert math.isclose(float(row["volume_m3"]), sum(totals[host]), abs_tol=1e-8)
    if covered:
        import ifcopenshell.geom as geom
        from ifcopenshell.util.shape import get_volume
        expected, measured = {}, {}
        for host, rows in covered.items():
            roof = host.split("/cassette/")[0]
            for name, volume in rows:
                key = (roof, name)
                expected[key] = expected.get(key, 0) + volume
        settings = geom.settings()
        roofs = {get_psets(item).get("CadKitProperties", {}).get("ifc.ArchKit.Source", ""): item
                 for item in model.by_type("IfcRoof")}
        for source, item in roofs.items():
            if ":derived:cover-" in source:
                host = source.split(":derived:cover-")[0]
                prefix = roofs[host].Name + " / "
                assert item.Name.startswith(prefix)
                key = (host, item.Name[len(prefix):])
                solid = geom.create_shape(settings, item)
                measured[key] = measured.get(key, 0) + get_volume(solid.geometry)
        assert expected.keys() == measured.keys()
        for key in expected:
            assert math.isclose(expected[key], measured[key], rel_tol=2e-6, abs_tol=1e-8), key
    return frames


def verify_lattices(members, machining, takeoff, frames, joints):
    """Check all trusses in slab or cassette coordinates, including the direction of each cut."""
    import numpy as np
    from ifcopenshell.util.placement import get_local_placement

    groups = {}
    for row in machining:
        if row.get("offset_y_mm"):
            groups.setdefault(row["wall"] + "/" + row["member"], []).append(row)
    weights = {}
    seat_totals = {}
    tie_totals = {}
    track_bounds = {}
    for tag, rows in groups.items():
        row = rows[0]
        member = members[tag]
        parent = member.Decomposes[0].RelatingObject
        if row["role"] == "wall-strap":
            assert parent.is_a("IfcWall") and row["operation"] == "CUT_STRIP"
            width = float(row["strip_width_mm"])
            gauge = float(row["profile"].split("x")[-1])
            length = float(row["length_mm"])
            run, rise = float(row["brace_run_mm"]), float(row["brace_rise_mm"])
            assert math.isclose(math.hypot(run, rise), length)
            transform = np.linalg.inv(get_local_placement(parent.ObjectPlacement)) @ get_local_placement(member.ObjectPlacement)
            np.testing.assert_allclose(transform[:3, 0], [run/length, 0, rise/length], atol=1e-6)
            assert len(rows) >= 3 and all(r["operation"] == "CONNECTION_HOLE" for r in rows[1:])
            removed = sum(math.pi*(float(r["diameter_mm"])/2)**2 for r in rows[1:])
            volume = get_psets(member)["Qto_MateriaPart"]["NetVolume"]
            assert math.isclose(volume, (width*length-removed)*gauge/1e9, abs_tol=1e-9)
            continue
        frame = frames.get(row["wall"])
        assert parent.is_a("IfcRoof" if frame is not None else "IfcSlab") and parent.Representation is None
        if frame is None:
            frame = get_local_placement(parent.ObjectPlacement)
        transform = np.linalg.inv(frame) @ get_local_placement(member.ObjectPlacement)
        points = np.asarray(member.Representation.Representations[0].Items[0].Coordinates.CoordList)
        local = 1000 * (points @ transform[:3, :3].T + transform[:3, 3])
        x, y, z = (float(row[key]) for key in ("along_mm", "offset_y_mm", "elevation_mm"))
        length = float(row["length_mm"])
        if row["wall"] in joints:
            section = joints[row["wall"]]
            width, depth, seat, gauge, leg, angle = (float(section[k]) for k in (
                "width_mm", "depth_mm", "setback_mm", "gauge_mm", "leg_mm", "bevel_deg"))
            slope = math.radians(angle)
            c, s = math.cos(slope), math.sin(slope)
            assert math.isclose(s, float(section["y_z"]), abs_tol=1e-8)
            # Signed distance in world horizontal coordinates, positive toward the other face.
            distances = (local[:, 1] - width) * c - (local[:, 2] - depth) * s
            if row["member"] == "lattice/start/bottom-track" and section.get("bearing_row_mm"):
                np.testing.assert_allclose([local[:, 1].min(), local[:, 2].min()],
                                           [float(section["bearing_row_mm"]), 0], atol=0.001)
            if row["role"] == "transverse-strap":
                assert row["operation"] == "CUT_STRIP"
                span = float(row["strip_width_mm"])
                np.testing.assert_allclose(local.min(axis=0), [x, y-span/2, -gauge], atol=0.001)
                np.testing.assert_allclose(local.max(axis=0), [x+length, y+span/2, 0], atol=0.001)
                center = x + length / 2
                chords = {key for key, entries in groups.items()
                          if key.startswith(row["wall"]+"/lattice/") and key.endswith("/bottom-track")
                          and 0 <= center - float(entries[0]["along_mm"]) <= float(entries[0]["length_mm"])}
                assert len(rows)-1 == len(chords)
                assert {row["wall"]+"/"+r["fastener"].split(row["member"]+"/")[1]+"/bottom-track"
                        for r in rows[1:]} == chords
                volume = get_psets(member)["Qto_MateriaPart"]["NetVolume"]
                assert math.isclose(volume, (span*length-len(chords)*math.pi*2.55**2)*gauge/1e9, abs_tol=1e-9)
                continue
            if row["role"] in ("uplift-tie", "eave-seat"):
                high = not section["neighbor"] and y > width / 2
                bearing = float(section["high_bearing_row_mm" if high else "bearing_row_mm"])
                upper, = [r["fastener"] for r in rows if r["fastener"].endswith("/upper")]
                chord = "/lattice/end/bottom-track" if high else "/lattice/start/bottom-track"
                assert any(r["fastener"] == upper for r in groups[row["wall"] + chord])
            if row["role"] == "uplift-tie":
                assert row["operation"] == "FOLD_FLANGE"
                assert math.isclose(float(row["fold_inside_deg"]), 90 - angle if high else 90 + angle)
                assert row["member"].split("/")[1] == row["bay_end"]
                assert sum(r["operation"] == "CONNECTION_HOLE" for r in rows) == 2
                np.testing.assert_allclose([local[:, 0].min(), local[:, 0].max(), local[:, 2].max()],
                                           [x, x + length, 0], atol=0.001)
                top = local[np.abs(local[:, 2]) < 0.001, 1]
                np.testing.assert_allclose(top.min() if high else top.max(), bearing + (50 if high else 40), atol=0.001)
                volume = get_psets(member)["Qto_MateriaPart"]["NetVolume"]
                gross = length * gauge * float(row["strip_width_mm"]) / 1e9
                assert math.isclose(volume, gross - 2 * math.pi * 2.55**2 * gauge / 1e9, abs_tol=1e-9)
                tie_totals.setdefault(row["wall"], []).append(gross)
                continue
            if row["role"] == "eave-seat":
                import ifcopenshell.geom as geom

                assert row["operation"] == "FOLD_SEAT"
                assert row["member"].split("/")[1] == row["bay_end"]
                assert math.isclose(float(row["operation_length_mm"]), length)
                np.testing.assert_allclose([local[:, 0].min(), local[:, 0].max(), local[:, 2].max()],
                                           [x, x + length, 0], atol=0.001)
                top = local[np.abs(local[:, 2]) < 0.001, 1]
                assert min(top.max(), bearing + 90) > max(top.min(), bearing)
                world = local @ frame[:3, :3].T + 1000 * frame[:3, 3]
                foot = world[np.abs(world[:, 2] - world[:, 2].min()) < 0.001]
                assert len(foot) >= 4
                settings = geom.settings()
                settings.set(settings.USE_WORLD_COORDS, True)
                tracks = [members[part["wall"] + "/" + part["member"]] for part in machining
                          if part["wall"] == row["bay_end"] and part["role"] == "top-track"]
                assert tracks
                supported = np.zeros(len(foot), dtype=bool)
                for track in set(tracks):
                    if track not in track_bounds:
                        shape = geom.create_shape(settings, track)
                        vertices = np.asarray(shape.geometry.verts).reshape(-1, 3) * 1000
                        track_bounds[track] = vertices.max(axis=0), vertices.min(axis=0)
                    hi, lo = track_bounds[track]
                    np.testing.assert_allclose(foot[:, 2], hi[2], atol=0.001)
                    supported |= ((foot[:, :2] >= lo[:2] - 0.001) & (foot[:, :2] <= hi[:2] + 0.001)).all(axis=1)
                assert supported.all(), tag
                volume = get_psets(member)["Qto_MateriaPart"]["NetVolume"]
                gross = length * gauge * float(row["strip_width_mm"]) / 1e9
                removed = sum(math.pi * (float(r["diameter_mm"]) / 2)**2 * gauge / 1e9
                              for r in rows if r["operation"] == "CONNECTION_HOLE")
                assert math.isclose(volume, gross - removed, abs_tol=1e-9)
                seat_totals.setdefault(row["wall"], []).append(gross)
                continue
            if row["role"] in ("ridge-track", "ridge-closure"):
                folded = row["role"] == "ridge-track" and "fold_inside_deg" in row
                assert row["operation"] == ("FOLD_FLANGE" if folded else "EDGE_BEVEL")
                if folded:
                    assert math.isclose(float(row["fold_inside_deg"]), 90 - angle)
                else:
                    assert math.isclose(float(row["edge_bevel_deg"]), angle)
                assert math.isclose(float(row["operation_length_mm"]), length)
                track = row["role"] == "ridge-track"
                blank = seat + leg - gauge - gauge / c if track else leg
                if folded:
                    blank += leg - gauge * (1 + 2*s) / c
                assert math.isclose(float(row["strip_width_mm"]), blank), (blank, row["strip_width_mm"])
                np.testing.assert_allclose([local[:, 0].min(), local[:, 0].max(), local[:, 2].max()],
                                           [0, length, depth], atol=0.001)
                if track:
                    np.testing.assert_allclose([local[:, 1].min(), distances.max()], [width-seat, -gauge], atol=0.001)
                else:
                    np.testing.assert_allclose([distances.min(), distances.max()], [-gauge, 0], atol=0.001)
                item, = [r for r in takeoff if r["wall"] == row["wall"] and r["specification"] == row["profile"]]
                assert int(item["pieces"]) == 1
                assert math.isclose(float(item["stock_kg"]), blank * length * gauge * 7850 / 1e9, abs_tol=1e-8)
                volume = get_psets(member)["Qto_MateriaPart"]["NetVolume"]
                assert math.isclose(float(item["volume_m3"]), volume, abs_tol=1e-8)
                continue
            if section["neighbor"]:
                assert distances.max() <= -2 + 0.001, tag
            else:
                assert local[:, 1].max() <= width + 0.001, tag
                if section["high_bearing_row_mm"]:
                    seat = width - float(section["high_bearing_row_mm"]) - 90
            if row["member"] == "lattice/end/top-track":
                np.testing.assert_allclose(local[:, 1].max(), width - seat, atol=0.001)
        web, _, _, gauge = CHANNELS[row["profile"]]
        key = (row["wall"], row["profile"])
        weights.setdefault(key, []).append(length * (web + 98) * gauge * 7850 / 1e9)
        if row["role"] == "opening-header":
            assert row["member"].split("/")[1] == row["bay_end"]
            assert len(rows) >= 4 and all(r["operation"] == "CONNECTION_HOLE" for r in rows)
            assert sum("/lattice/trimmer/" in r["fastener"] for r in rows) == 4
            np.testing.assert_allclose(local.min(axis=0), [x, y-length/2, -41], atol=0.001)
            np.testing.assert_allclose(local.max(axis=0), [x+web, y+length/2, 0], atol=0.001)
            continue
        if row["role"] == "diagonal-brace":
            assert member.PredefinedType == "BRACE"
            assert [(r["operation"], r["reversed"]) for r in rows[:2]] == [("CHAMFER", "false"), ("CHAMFER", "true")]
            dx, dz = float(row["brace_run_mm"]), float(row["brace_rise_mm"])
            assert math.isclose(math.hypot(dx, dz), length)
            np.testing.assert_allclose(transform[:3, 1], [dx / length, 0, dz / length], atol=1e-6)
            # The diagonal's four nominal corners have been cut back at 45 degrees.
            cut = 41 / 3
            assert all(math.isclose(float(r["operation_length_mm"]), cut) for r in rows[:2])
            assert sum(r["operation"] == "SWAGE" for r in rows) == 2
            assert sum(r["operation"] == "CONNECTION_HOLE" for r in rows) == 2
            assert math.isclose(float(rows[0]["station_mm"]), 0)
            assert math.isclose(float(rows[1]["station_mm"]), length - cut)
            corners = np.array([(s, h) for s in (0, length) for h in (cut, 41 - cut)]
                               + [(s, h) for s in (cut, length - cut) for h in (0, 41)])
            outline = corners @ np.array([[dx, dz], [dz, -dx]]) / length + [x, z]
            x0, z0 = outline.min(axis=0)
            x1, z1 = outline.max(axis=0)
        else:
            vertical = row["role"] == "stud"
            x0, x1 = x, x + (41 if vertical else length)
            z0, z1 = z, z + (length if vertical else 41)
        np.testing.assert_allclose(local.min(axis=0), [x0, y - web / 2, z0], atol=0.001)
        np.testing.assert_allclose(local.max(axis=0), [x1, y + web / 2, z1], atol=0.001)
    for host, section in joints.items():
        if section.get("bearing_row_mm") or section.get("high_bearing_row_mm"):
            if "fold_inside_deg" in machining[0]:
                ties = [r for r in takeoff if r["wall"] == host and r["specification"] == "Uplift tie"]
                assert sum(int(r["pieces"]) for r in ties) == len(tie_totals[host])
                assert math.isclose(sum(float(r["stock_kg"]) for r in ties), 7850 * sum(tie_totals[host]), abs_tol=1e-6)
            volumes = seat_totals[host]
            items = [r for r in takeoff if r["wall"] == host and r["specification"] == "Eave seat"]
            assert sum(int(r["pieces"]) for r in items) == len(volumes)
            assert math.isclose(sum(float(r["stock_kg"]) for r in items), 7850 * sum(volumes), abs_tol=1e-6)
    for (host, profile), masses in weights.items():
        total, = [r for r in takeoff if r["wall"] == host and r["specification"] == profile]
        assert total["sku"] == "lsf_profile_" + profile.lower()
        assert int(total["pieces"]) == len(masses)
        assert math.isclose(float(total["stock_kg"]), sum(masses), abs_tol=0.000001)


def verify_dowels(model, rows, takeoff):
    """Check each shaft and both sockets independently in world coordinates."""
    import numpy as np
    from collections import Counter
    from ifcopenshell.util.placement import get_local_placement

    def points(obj):
        t = get_local_placement(obj.ObjectPlacement)
        mesh = obj.Representation.Representations[0].Items[0]
        return 1000 * (np.asarray(mesh.Coordinates.CoordList) @ t[:3, :3].T + t[:3, 3])

    pins = [p for p in model.by_type("IfcMechanicalFastener") if p.PredefinedType == "DOWEL"]
    assert len(pins) == len(rows) == len({p.Tag for p in pins})
    totals = Counter()
    parts = model.by_type("IfcBuildingElementPart")
    for pin in pins:
        r = rows[pin.Tag]
        assert [float(r[k]) for k in ("diameter_mm", "length_mm", "hole_mm", "drill_each_mm")] == [16, 200, 20, 110]
        np.testing.assert_allclose([pin.NominalDiameter, pin.NominalLength], [0.016, 0.2])
        origin = np.array([float(r[k+"_mm"]) for k in "xyz"])
        axis = "xyz".index(r["axis"])
        shaft = points(pin)-origin
        np.testing.assert_allclose([shaft[:, axis].min(), shaft[:, axis].max()], [-100, 100], atol=0.001)
        np.testing.assert_allclose(np.linalg.norm(np.delete(shaft, axis, axis=1), axis=1), 8, atol=0.001)
        ends = []
        for field in ("host", "target"):
            boxes = [p for p in parts if p.Tag == r[field]+"/concrete" or p.Tag.startswith(r[field]+"/concrete/")]
            assert boxes
            parent = boxes[0].Decomposes[0].RelatingObject
            if field == "host":
                assert parent == pin.Decomposes[0].RelatingObject
                assert parent.is_a("IfcColumn" if axis == 2 else "IfcBeam")
            else:
                assert parent.is_a("IfcFooting" if axis == 2 else "IfcColumn")
            pts = np.concatenate([points(p) for p in boxes])-origin
            radius = np.linalg.norm(np.delete(pts, axis, axis=1), axis=1)
            ring = pts[(np.abs(radius-10)<0.001) & (np.abs(pts[:, axis])<=110.001), axis]
            assert len(ring)>16, pin.Tag
            ends.append((ring.min(), ring.max()))
        np.testing.assert_allclose(sorted(ends), [(-110, 0), (0, 110)], atol=0.001)
        totals[r["host"]] += 1
    assert totals == {r["wall"]:int(r["pieces"]) for r in takeoff if r["specification"] == "Concrete dowel 16 x 200 mm"}


def verify_fasteners(model, members, machining, takeoff, anchors):
    """Check that all circular cuts actually follow the same exported shank."""
    from collections import Counter, defaultdict
    import numpy as np
    from ifcopenshell.util.placement import get_local_placement

    pairs = defaultdict(list)
    tracks = {"U153S41": "C150S41", "FERMAC-LSF01": "FERMAC-LSF02", "FERMAC-LSF03": "FERMAC-LSF04"}
    nested_hosts = {r["wall"]: r["profile"] for r in machining if r.get("profile") in tracks}
    for row in machining:
        if row["operation"] == "CONNECTION_HOLE" or (row["operation"] == "FLANGE_DIMPLE" and row.get("fastener")):
            pairs[row["fastener"]].append(row)
    pins = [p for p in model.by_type("IfcMechanicalFastener") if p.PredefinedType != "DOWEL"]
    assert len(pins) == len(pairs)
    expected, actual = Counter(), Counter()
    for row in takeoff:
        if row["material"] == "Fastener" and row["specification"] != "Concrete dowel 16 x 200 mm":
            expected[row["wall"], row["specification"]] += int(row["pieces"])
    for pin in pins:
        base = anchors.pop(pin.Tag, None)
        floor_base = base and base["mode"] == "floor-foundation"
        beam = base and base["mode"] in ("concreteBeam", "dowelledBeam")
        hanger = base and base["mode"] == "hanger"
        perimeter = base and base["mode"] in ("strip", "raft")
        concrete = base and (floor_base or beam or perimeter or base["mode"] == "foundation")
        if perimeter:
            assert base["panel"] == base["storey"] + ":derived:" + base["mode"]
            assert base["support"] == "concrete" and float(base["hole_mm"]) == 12
        gap = 25 if floor_base and base["track"].startswith("lattice/") else 0
        parent = pin.Decomposes[0].RelatingObject
        floor = "/fastener/lattice/" in pin.Tag and "/cassette/" not in pin.Tag
        flange = "/fastener/flange/" in pin.Tag
        panel_joint = "/fastener/panel/" in pin.Tag
        splice = "/fastener/splice/" in pin.Tag
        wall_joint = splice or any("/fastener/"+kind+"/" in pin.Tag for kind in ("tee", "corner", "cross"))
        if hanger:
            assert parent.is_a("IfcCovering")
            assert {r["role"] for r in pairs[pin.Tag]} == {"rim-track", "joist"}
        elif wall_joint:
            owner, path = pin.Tag.split("/fastener/")
            peer = path.split("/")[1]
            assert parent.is_a("IfcWall")
            assert {r["wall"] for r in pairs[pin.Tag]} == {owner, peer}
            for r in pairs[pin.Tag]:
                assert r["role"] == "stud" and r["operation"] == "CONNECTION_HOLE"
                end = r["wall"] == owner
                assert (members[r["wall"]+"/"+r["member"]].Decomposes[0].RelatingObject == parent) == end
                assert abs(float(r["axis_x"])) == int(end or splice)
                assert abs(float(r["axis_y"])) == int(not (end or splice))
                if splice:
                    assert r["member"] == ("end-start" if end else "end-end")
                    assert float(r["axis_x"]) == float(pairs[pin.Tag][0]["axis_x"])
                assert float(r["axis_z"]) == 0
        elif "/fastener/opening/" in pin.Tag:
            assert parent.is_a("IfcWall")
            pair = pairs[pin.Tag]
            assert all(members[r["wall"]+"/"+r["member"]].Decomposes[0].RelatingObject == parent for r in pair)
            assert all(r["operation"] == "CONNECTION_HOLE" for r in pair)
            assert len({r["panel"] for r in pair}) == 1
            opening, row, index = pin.Tag.split("/fastener/opening/")[1].split("/")
            assert int(index) > 0
            names = {"left": ("jack-start", "king-start"), "right": ("jack-end", "king-end"),
                     "head": ("header", "header-seat"), "sill": ("sill", "sill-cap")}[row]
            assert {r["member"] for r in pair} == {opening+"/"+name for name in names}
            axis = "axis_x" if row in ("left", "right") else "axis_z"
            assert abs(float(pair[0][axis])) == 1 and pair[0][axis] == pair[1][axis]
        elif "/fastener/block/" in pin.Tag:
            assert parent.is_a("IfcWall")
            pair = pairs[pin.Tag]
            assert all(members[r["wall"]+"/"+r["member"]].Decomposes[0].RelatingObject == parent for r in pair)
            assert all(r["operation"] == "CONNECTION_HOLE" for r in pair)
            clip, = [r for r in pair if r["role"] == "block-clip"]
            assert float(clip["station_mm"]) == 20
            if pin.Tag.endswith("/stud"):
                studs = [r for r in pair if r["role"] == "stud"]
                assert len(studs) == len(pair)-1 and len(studs) in (1, 2)
                assert abs(float(clip["axis_x"])) == 1
            else:
                assert pin.Tag.endswith("/channel") and abs(float(clip["axis_z"])) == 1
                assert {r["role"] for r in pair} == {"block-clip", "blocking"}
                assert len({r["panel"] for r in pair}) == 1
        elif "/fastener/wall-strap/" in pin.Tag:
            assert parent.is_a("IfcWall")
            assert {r["role"] for r in pairs[pin.Tag]} == {"wall-strap", "stud"}
            assert all(members[r["wall"]+"/"+r["member"]].Decomposes[0].RelatingObject == parent for r in pairs[pin.Tag])
        elif "/fastener/bay/" in pin.Tag:
            pair = pairs[pin.Tag]
            assert parent.is_a("IfcSlab") or parent.is_a("IfcCovering")
            assert len({r["wall"] for r in pair}) == 2
            edges = {r["member"] for r in pair}
            assert edges in ({"joist/start", "joist/end"}, {"rim/start", "rim/end"})
            axis = "axis_x" if "joist/start" in edges else "axis_y"
            assert all(r["operation"] == "CONNECTION_HOLE" and abs(float(r[axis])) == 1 for r in pair)
        elif flange or panel_joint:
            assert all(members[r["wall"]+"/"+r["member"]].Decomposes[0].RelatingObject == parent for r in pairs[pin.Tag])
        else:
            assert parent.is_a("IfcSlab" if base or floor else "IfcRoof")
        assert pin.PredefinedType == ("ANCHORBOLT" if concrete else "BOLT" if hanger else "RIVET")
        diameter = pin.NominalDiameter * 1000
        small = parent.is_a("IfcWall") and not concrete and math.isclose(diameter, 4)
        assert math.isclose(diameter, 10 if concrete or hanger else 4 if small else 4.8)
        head_radius, head_height = (4, 1.2) if small else (4.5, 1.5)
        spec = f"Rivet {diameter:g} mm grip {pin.NominalLength * 1000:g} mm"
        nested_return = wall_joint and not splice and peer in nested_hosts
        if nested_return:
            returning, = [r for r in pairs[pin.Tag] if r["wall"] == owner]
            backing, = [r for r in pairs[pin.Tag] if r["wall"] == peer]
            rail = nested_hosts[peer]
            assert backing["profile"] == tracks[rail]
            clearance = (CHANNELS[rail][0] - CHANNELS[backing["profile"]][0]) / 2
            spec += f" with {clearance:g} mm junction spacer OD {2*head_radius:g} mm"
        if flange:
            profiles = {r["profile"] for r in pairs[pin.Tag]}
            if profiles.intersection(tracks):
                rail, = profiles.intersection(tracks)
                assert profiles == {rail, tracks[rail]}
                gauge = CHANNELS[rail][3]
                spacer = (CHANNELS[rail][0] - CHANNELS[tracks[rail]][0]) / 2 - gauge
            else:
                profile, = profiles
                gauge = CHANNELS[profile][3]
                spacer = 2*gauge
            assert math.isclose(pin.NominalLength * 1000, 2*gauge + spacer)
            spec += f" flush with {spacer:g} mm spacer" if spacer else " flush"
        if base:
            spec = "Foundation anchor 10 mm embed 80 mm" if concrete else "Floor rivet " + spec[6:]
            if hanger:
                drop = float(base["grip_mm"]) - sum(CHANNELS[r["profile"]][3] for r in pairs[pin.Tag])
                spec = f"Suspension rod 10 mm drop {drop:g} mm"
            elif beam:
                spec = "Beam anchor 10 mm embed 80 mm"
            elif base["mode"] == "wall":
                spec = f"Bearing rivet 4.8 mm grip {pin.NominalLength * 1000:g} mm"
            if gap:
                spec += " with 25 mm spacer"
            actual[base["wall"], spec] += 1
            np.testing.assert_allclose(get_local_placement(pin.ObjectPlacement)[:3, 3] * 1000,
                                       [float(base[k+"_mm"]) for k in "xyz"], atol=0.001)
            np.testing.assert_allclose(float(base["grip_mm"]), pin.NominalLength * 1000, atol=0.001)
            assert math.isclose(float(base["diameter_mm"]), pin.NominalDiameter * 1000)
        else:
            actual[pin.Tag.split("/fastener/")[0], spec] += 1
        holes = pairs.pop(pin.Tag)
        seam = "/fastener/seam/" in pin.Tag and "fold_inside_deg" in holes[0]
        double_web = "/fastener/block/" in pin.Tag and pin.Tag.endswith("/stud") and len(holes) == 3
        count = 1 if concrete else 4 if seam else 3 if double_web else 2
        if base:
            tags = {(base["wall"], base["track"])}
            if not concrete:
                tags.add((base["panel"], base["support"]))
            assert {(r["wall"], r["member"]) for r in holes} == tags
        assert len(holes) == len({(r["wall"], r["member"]) for r in holes}) == count
        if panel_joint:
            assert parent.is_a("IfcWall")
            assert {r["role"] for r in holes} == {"stud"}
            assert len({r["panel"] for r in holes}) == 2
            assert all(r["operation"] == "CONNECTION_HOLE" and abs(float(r["axis_x"])) == 1
                       and float(r["axis_x"]) == float(holes[0]["axis_x"])
                       and float(r["axis_y"]) == float(r["axis_z"]) == 0 for r in holes)
            assert len({float(r["station_mm"]) + float(r["elevation_mm"]) for r in holes}) == 1
            assert sorted(float(r["bore_x_mm"]) for r in holes) == [-20.5, 20.5]
        if seam:
            assert Counter(r["role"] for r in holes) == {"ridge-track": 2, "ridge-closure": 2}
        if flange:
            assert all(r["operation"] == "FLANGE_DIMPLE" for r in holes)
            track, = [r for r in holes if r["seat_depth_mm"]]
            post, = [r for r in holes if not r["seat_depth_mm"]]
            assert post["role"] == ("joist" if track["role"] == "rim-track" else "stud")
            assert post["panel"] == track["panel"]
            assert float(track["seat_diameter_mm"]) == 2*head_radius
            assert math.isclose(float(track["seat_depth_mm"]), gauge/2)
        if "/fastener/lattice/" in pin.Tag:
            brace, = [r for r in holes if r["role"] == "diagonal-brace"]
            lower = pin.Tag.endswith("/start") == (float(brace["brace_rise_mm"]) > 0)
            assert {r["member"] for r in holes} == {brace["member"], brace["panel"] + ("/bottom-track" if lower else "/top-track")}
        if "/fastener/opening-header/" in pin.Tag:
            assert {r["role"] for r in holes} == {"opening-header", "bottom-track"}
        if "/fastener/transverse-strap/" in pin.Tag:
            assert {r["role"] for r in holes} == {"transverse-strap", "bottom-track"}
        if "/uplift-tie/" in pin.Tag:
            assert {r["role"] for r in holes} == {"uplift-tie", "top-track" if pin.Tag.endswith("/wall") else "bottom-track"}
        inverse = np.linalg.inv(get_local_placement(pin.ObjectPlacement))
        ends = []
        for hole in holes:
            target = members[hole["wall"] + "/" + hole["member"]]
            transform = inverse @ get_local_placement(target.ObjectPlacement)
            points = np.asarray(target.Representation.Representations[0].Items[0].Coordinates.CoordList)
            local = 1000 * (points @ transform[:3, :3].T + transform[:3, 3])
            radius = float(hole["diameter_mm"]) / 2
            assert math.isclose(radius, 6 if concrete or hanger else 2.15 if small else 2.55)
            local = local[np.abs(local[:, 2]) <= pin.NominalLength * 1000 + 0.001]
            ring = local[np.abs(np.linalg.norm(local[:, :2], axis=1) - radius) < 0.001]
            assert len(ring) > 16, (pin.Tag, target.Tag)
            low, high = ring[:, 2].min(), ring[:, 2].max()
            ends.append((low, high))
        if concrete:
            slab, = [p for p in model.by_type("IfcBuildingElementPart") if p.Tag == base["panel"] + "/concrete"]
            if beam:
                assert slab.Decomposes[0].RelatingObject.is_a("IfcBeam")
            else:
                assert slab.Decomposes[0].RelatingObject == parent
            transform = inverse @ get_local_placement(slab.ObjectPlacement)
            points = np.asarray(slab.Representation.Representations[0].Items[0].Coordinates.CoordList)
            local = 1000 * (points @ transform[:3, :3].T + transform[:3, 3])
            rim = local[np.abs(np.linalg.norm(local[:, :2], axis=1) - 6) < 0.001]
            assert len(rim) > 16
            np.testing.assert_allclose([rim[:, 2].min(), rim[:, 2].max()], [-90-gap, -gap], atol=0.001)
            np.testing.assert_allclose(ends[0], [0, pin.NominalLength * 1000 - 80-gap], atol=0.001)
            if floor_base:
                item, = [r for r in takeoff if r["wall"] == base["panel"] and r["material"] == "Concrete"]
                volume = get_psets(slab)["Qto_MateriaPart"]["NetVolume"]
                assert math.isclose(float(item["volume_m3"]), volume, abs_tol=1e-8)
                assert math.isclose(local[:, 2].max(), -gap, abs_tol=0.001)
            assert float(base["drill_depth_mm"]) == 90
            continue
        ends.sort()
        if hanger:
            np.testing.assert_allclose([ends[0][1], ends[1][0]], [0, drop], atol=0.001)
            np.testing.assert_allclose(ends[1][1]-ends[0][0], pin.NominalLength*1000, atol=0.001)
            points = np.asarray(pin.Representation.Representations[0].Items[0].Coordinates.CoordList)*1000
            washers = points[np.abs(np.linalg.norm(points[:, :2], axis=1)-12)<0.001, 2]
            for z in (ends[0][0], ends[1][1]):
                assert np.any(np.abs(washers-z)<0.001)
            continue
        if flange:
            np.testing.assert_allclose(ends, [(-spacer-gauge,-spacer),(0,gauge/2)], atol=0.001)
            points = np.asarray(pin.Representation.Representations[0].Items[0].Coordinates.CoordList)*1000
            radii = np.linalg.norm(points[:, :2], axis=1)
            head = points[np.abs(radii-head_radius)<0.001, 2]
            seats = [0, -spacer] if spacer else []
            for z in [gauge,gauge/2,*seats,-spacer-gauge,-spacer-gauge-head_height]:
                assert np.any(np.abs(head-z)<0.001), (pin.Tag, z)
            continue
        if nested_return:
            # Infer the shim orientation from the end stud and the drilling axis.
            direction = 1 if returning["member"] == "end-start" else -1
            sign = direction * float(returning["axis_x"])
            front = CHANNELS[returning["profile"]][3]
            back = CHANNELS[backing["profile"]][3]
            expected_ends = [(-back-clearance, -clearance), (0, front)]
            if sign < 0:
                expected_ends = [(-hi, -lo) for lo, hi in reversed(expected_ends)]
            np.testing.assert_allclose(ends, expected_ends, atol=0.001)
            np.testing.assert_allclose(pin.NominalLength*1000, front+back+clearance, atol=0.001)
            points = np.asarray(pin.Representation.Representations[0].Items[0].Coordinates.CoordList)*1000
            rings = points[np.abs(np.linalg.norm(points[:, :2], axis=1)-head_radius)<0.001, 2]
            for z in [0, -sign*clearance, sign*(front+head_height), -sign*(clearance+back+head_height)]:
                assert np.any(np.abs(rings-z)<0.001), (pin.Tag, z)
            continue
        np.testing.assert_allclose([a[1] for a in ends[:-1]], [b[0] for b in ends[1:]], atol=0.001)
        np.testing.assert_allclose(ends[2 if double_web else count//2][0], 0, atol=0.001)
        np.testing.assert_allclose(ends[-1][1]-ends[0][0], pin.NominalLength * 1000, atol=0.001)
        if seam:
            np.testing.assert_allclose(ends, [(-3,-1.5),(-1.5,0),(0,1.5),(1.5,3)], atol=0.001)
    assert not anchors and not pairs and expected == actual


def verify_roof_openings(openings, panels, machining):
    headers = {(r["wall"], r["bay_end"], r["member"]): r
               for r in machining if r["role"] == "opening-header"}
    assert len(headers) == 2 * len(openings)
    for cut in openings:
        host, key = cut["cassette"], cut["opening"]
        left, right, low, high, start, end = (float(cut[k + "_mm"]) for k in (
            "clear_left", "clear_right", "clear_low", "clear_high", "left_header_outer", "right_header_outer"))
        assert start + 90 <= left + 0.001 and end - 90 >= right - 0.001
        for side, x in (("left", start), ("right", end - 90)):
            header = headers.pop((host, key, f"opening-header/{key}/{side}"))
            assert math.isclose(float(header["along_mm"]), x, abs_tol=0.001)
            assert math.isclose(float(header["offset_y_mm"]), (low + high) / 2, abs_tol=0.001)
            assert math.isclose(float(header["length_mm"]), high - low + 380, abs_tol=0.001)
        for p in panels:
            if p["cassette"] != host:
                continue
            x, y, w, h = (float(p[k]) for k in ("x_mm", "y_mm", "panel_length_mm", "panel_width_mm"))
            assert x+w <= left+0.001 or x >= right-0.001 or y+h <= low+0.001 or y >= high-0.001
        for row in machining:
            if row["wall"] != host or row["role"] != "bottom-track":
                continue
            x, y, w = (float(row[k]) for k in ("along_mm", "offset_y_mm", "length_mm"))
            assert x+w <= left+0.001 or x >= right-0.001 or y+45 <= low+0.001 or y-45 >= high-0.001
    for host in {cut["cassette"] for cut in openings}:
        pieces = [p for p in panels if p["cassette"] == host]
        p = pieces[0]
        gross = float(p["length_mm"]) * (float(p["width_mm"]) - float(p["eps_trim_mm"]))
        removed = sum((float(c["clear_right_mm"]) - float(c["clear_left_mm"])) *
                      (float(c["clear_high_mm"]) - float(c["clear_low_mm"])) for c in openings if c["cassette"] == host)
        net = sum(float(p["panel_length_mm"])*float(p["panel_width_mm"]) for p in pieces)
        assert math.isclose(net, gross - removed, abs_tol=0.001)


def verify(path, fasteners=None):
    with ZipFile(path) as issue:
        assert issue.testzip() is None
        openings = []
        if "roof-openings.csv" in issue.namelist():
            openings = list(csv.DictReader(io.StringIO(issue.read("roof-openings.csv").decode())))
            assert openings
        panels = []
        if "cassettes.csv" in issue.namelist():
            panels = list(csv.DictReader(io.StringIO(issue.read("cassettes.csv").decode())))
            assert panels
        dowels = {}
        if "dowels.csv" in issue.namelist():
            rows = list(csv.DictReader(io.StringIO(issue.read("dowels.csv").decode())))
            dowels = {r["fastener"]:r for r in rows}
            assert rows and len(dowels) == len(rows)
        anchors = {}
        if "anchors.csv" in issue.namelist():
            rows = list(csv.DictReader(io.StringIO(issue.read("anchors.csv").decode())))
            anchors = {r["fastener"]: r for r in rows}
            assert rows and len(anchors) == len(rows)
        audit = csv.DictReader(io.StringIO(issue.read("connection-audit.csv").decode()))
        assert audit.fieldnames == ["severity", "code", "host", "member", "connection", "detail"]
        findings = list(audit)
        assert not [r for r in findings if r["severity"] == "error"]
        assert set(issue.namelist()) - {"dowels.csv", "roof-openings.csv", "cassettes.csv", "anchors.csv", "connection-audit.csv"} == {
            "elevations.pdf", "cut-list.csv", "machining.csv", "material-takeoff.csv", "building.ifc"
        }
        assert issue.read("elevations.pdf").startswith(b"%PDF-")
        cuts = list(csv.DictReader(io.StringIO(issue.read("cut-list.csv").decode())))
        machining = list(csv.DictReader(io.StringIO(issue.read("machining.csv").decode())))
        takeoff = list(csv.DictReader(io.StringIO(issue.read("material-takeoff.csv").decode())))
        model = ifcopenshell.file.from_string(issue.read("building.ifc").decode())

    schema = ifcopenshell.validate.json_logger()
    ifcopenshell.validate.validate(model, schema)
    assert not schema.statements, schema.statements

    def identity(row):
        return row["wall"] + "/" + row["member"]

    physical = {identity(row): row for row in cuts}
    assert len(physical) == len(cuts)
    assert len({(row["wall"], row["mark"]) for row in cuts}) == len(cuts)
    assert {identity(row) for row in machining} == set(physical)
    operations = {}
    for row in machining:
        operations.setdefault(identity(row), row)
        assert row["profile"] == physical[identity(row)]["profile"]
        assert row["mark"] == physical[identity(row)]["mark"]
        assert row["panel"] == physical[identity(row)]["panel"]
        assert row["length_mm"] == physical[identity(row)]["length_mm"]
        for key in ("joist_axis", "frame_detail", "strip_width_mm", "edge_bevel_deg", "fold_inside_deg"):
            assert row.get(key) == physical[identity(row)].get(key)

    members = {member.Tag: member for member in model.by_type("IfcMember")}
    assert set(members) == set(physical)
    paths = {"ANCHORED_PATH", "INFERRED_PATH", "ISOLATED_MEMBER", "NO_FOUNDATION_PATH"}
    covered = [r["host"] + "/" + r["member"] for r in findings if r["code"] in paths]
    assert sorted(covered) == sorted(members)
    verify_dowels(model, dowels, takeoff)
    # Concrete orders use the gross raft. IFC carries the drilled solid.
    for row in takeoff:
        if row["specification"] != "Raft gross" or row["material"] != "Concrete":
            continue
        bores = [a for a in anchors.values() if a["mode"] == "raft" and a["panel"] == row["wall"]]
        if bores:
            concrete, = [p for p in model.by_type("IfcBuildingElementPart") if p.Tag == row["wall"] + "/concrete"]
            net = get_psets(concrete)["Qto_MateriaPart"]["NetVolume"]
            removed = sum(math.pi * (float(a["hole_mm"])/2)**2 * float(a["drill_depth_mm"]) for a in bores)
            assert math.isclose(net + removed/1e9, float(row["volume_m3"]), abs_tol=1e-8)
    verify_fasteners(model, members, machining, takeoff, anchors)
    if fasteners is not None:
        for pin in model.by_type("IfcMechanicalFastener"):
            assert pin.Tag not in fasteners
            fasteners[pin.Tag] = pin.GlobalId
    verify_finishes(model, takeoff)
    verify_stock(cuts, takeoff)
    verify_floors(members, machining, takeoff)
    frames = verify_cassettes(model, panels, takeoff)
    verify_roof_openings(openings, panels, machining)
    joints = {p["cassette"]: p for p in panels if "setback_mm" in p}
    for host, section in joints.items():
        for role in ("ridge-track", "ridge-closure"):
            assert (host + "/" + role in members) == bool(section["neighbor"])
        if not section["neighbor"]:
            assert all(float(section[k]) == 0 for k in ("setback_mm", "eps_trim_mm", "leg_mm"))
        if not section["panel"]:
            continue
        eps_end = max(float(p["y_mm"]) + float(p["panel_width_mm"]) for p in panels if p["cassette"] == host)
        assert math.isclose(eps_end, float(section["width_mm"]) - float(section["eps_trim_mm"]))
    verify_lattices(members, machining, takeoff, frames, joints)
    for tag, member in members.items():
        properties = get_psets(member)
        part = properties["Pset_MateriaPart"]
        assert part["Mark"] == physical[tag]["mark"]
        if operations[tag]["role"] in ("blocking", "block-clip"):
            row = operations[tag]
            length = float(row["length_mm"])
            if row["role"] == "block-clip":
                assert row["operation"] == "FOLD_CLIP" and float(row["fold_inside_deg"]) == 90
                assert float(row["strip_width_mm"]) == 90.5 and length == 40
                blank = 90.5
            else:
                blank = 126
            holes = [r for r in machining if identity(r) == tag and r["operation"] == "CONNECTION_HOLE"]
            assert len(holes) == 2
            removed = sum(math.pi*(float(r["diameter_mm"])/2)**2 for r in holes)
            assert math.isclose(properties["Qto_MateriaPart"]["NetVolume"], (length*blank-removed)*1.5/1e9, abs_tol=1e-9)
        for column, attribute in (("track_angle_deg", "TrackAngle"), ("head_angle_deg", "HeadAngle")):
            if column not in operations[tag]:
                continue
            angle = float(operations[tag][column])
            assert math.isclose(math.degrees(part.get(attribute, 0)), angle, abs_tol=0.000001)
            if angle:
                assert attribute in part
                assert member.Representation.Representations[0].RepresentationType == "Tessellation"
        assert properties["Pset_MateriaPart"].get("Panel", "") == physical[tag]["panel"]
        assert math.isclose(properties["Qto_MateriaPart"]["Length"] * 1000, float(physical[tag]["length_mm"]),
                            abs_tol=0.001)
    return {tag: (member.GlobalId, physical[tag]["mark"]) for tag, member in members.items()}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original")
    parser.add_argument("edited", nargs="?")
    args = parser.parse_args()
    before, after = {}, {}
    original = verify(args.original, before)
    print(f"Verified {len(original)} members in {args.original}")
    if args.edited:
        edited = verify(args.edited, after)
        shared = before.keys() & after.keys()
        assert all(before[tag] == after[tag] for tag in shared)
        print(f"Verified {len(shared)} retained fastener IDs")
        retained = original.keys() & edited.keys()
        assert retained and all(original[tag] == edited[tag] for tag in retained)
        print(f"Verified {len(edited)} members and {len(retained)} stable IDs and marks in {args.edited}")
