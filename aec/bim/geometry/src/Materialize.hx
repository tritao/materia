package materia.bim.geometry;

import materia.arch.OpeningBlueprint;
import materia.bim.BimError;
import materia.bim.BimSchema;
import materia.bim.IfcExporter;
import materia.bim.core.Building;
import materia.bim.core.Wall;
import materia.bim.geometry.CadProjection.CadProjectionHooks;
import materia.bim.geometry.FastPreviewModel.FastPreviewCache;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.parametric.Definition;
import materia.cad.parametric.Document;
import materia.cad.parametric.Element;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.Placement;
import materia.cad.parametric.QuantityKind;
import materia.cad.parametric.TypedProperty;
import materia.component.Blueprint;

/** Target CAD document, host storey/wall elements, and definition cache for `Materialize` opening helpers. */
typedef OpeningHostContext = {
  cad:Document,
  buildingId:String,
  storey:Element,
  wall:Element,
  types:Map<String, Definition>,
  ?cache:CompiledBlueprintCache
}

/** Placement and identity metadata for `Materialize.hostedBlueprint`. */
typedef BlueprintHostPlacement = {
  along:Float,
  sill:Float,
  id:String,
  label:String,
  ?spec:materia.bim.core.Opening
}

class Materialize {
  // Published IFC property set names are part of the interchange format.
  public static inline final SourceProperty:String = "ifc.ArchKit.Source";

  public static function place(element:Element, x:Float, y:Float, z:Float, vertical:Bool):Void {
    final plane = element.localPlacement.location.plane;
    final origin = plane.origin;
    if (origin.x == x && origin.y == y && origin.z == z && plane.xDirection.x == (vertical ? 0 : 1)
      && plane.xDirection.y == (vertical ? 1 : 0)) {
      return;
    }
    element.setPlacement(Placement(Plane(Vector(x, y, z), vertical ? Vector.Y() : Vector.X(), Vector.Z())));
  }

  public static function tag(buildingId:String, element:Element, id:String):Void {
    // Retain the original IFC namespace so existing product GUIDs survive the package move.
    final seed = switch id {
      case ":project": "project";
      case ":site": "site";
      case "project", "site": "element:" + id;
      default: id;
    };
    final guid = IfcExporter.guidFor("archkit:" + buildingId + ":" + seed);
    element.setProperty(TypedProperty.text(BimSchema.GlobalId, guid));
    element.setProperty(TypedProperty.text(SourceProperty, id));
  }

  internal static function placeStair(member:Element, s:materia.bim.core.Stair):Void {
    place(member, s.spec.x, s.spec.y, s.bottom, false);
  }

  /** Sweep each strip relative to the first riser and join them as one selectable stair. */
  internal static function stair(cad:Document, storey:Element, s:materia.bim.core.Stair, group:String):Element {
    final pieces:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    for (p in s.pieces) {
      if (s.group(p) == group) {
        labels.push(p.role + "-" + pieces.length);
        final flat = p.horizontal;
        final points = [for (v in p.path) flat ? Vector(v.u - s.spec.x, v.z - s.spec.y)
          : Vector(v.u - (p.vertical ? s.spec.y : s.spec.x), v.z)];
        final plane = if (flat) Plane(Vector(0, 0, p.low), Vector.X(),
          Vector.Z()) else if (p.vertical) Plane(Vector(p.low - s.spec.x, 0, 0), Vector.Y(),
          Vector.X()) else Plane(Vector(0, p.high - s.spec.y, 0), Vector.X(), Vector(0, -1, 0));
        final profile = cad.add(materia.cad.parametric.features.PolygonFeature(points, plane));
        cad.trackFeatureCreation(profile);
        final depth = p.high - p.low;
        final piece = cad.add(materia.cad.parametric.features.ExtrudeFeature(profile,
          !flat && p.vertical ? depth : 0, !flat && !p.vertical ? -depth : 0, flat ? depth : 0));
        cad.trackFeatureCreation(piece);
        pieces.push(piece);
      }
    }
    final solid:materia.cad.parametric.Feature = if (pieces.length == 1) pieces[0] else if (group != ""
      || s.spec.railing.autoGuard || s.spec.railing.infill != "none") {
        final assembly = cad.add(materia.cad.parametric.features.ToolCollectionFeature(pieces, labels));
        cad.trackFeatureCreation(assembly);
        assembly;
      } else {
      final joined = cad.add(materia.cad.parametric.features.UnionAllFeature(pieces));
      cad.trackFeatureCreation(joined);
      joined;
    };
    final member = cad.createElement(s.spec.label, solid);
    member.setProperty(TypedProperty.token("bim.class", BimSchema.Stair, BimSchema.ElementClass));
    _ = CadProjection.stageAddToStorey(cad, storey.id, member.id);
    placeStair(member, s);
    return member;
  }

  internal static function placeRoof(member:Element, r:materia.bim.core.Roof):Void {
    place(member, r.west, r.originY(), r.low, false);
  }

  internal static function polygonPart(cad:Document, storey:Element,
      part:materia.bim.core.PolygonRoom.PolygonPart):Element {
    final points = [for (p in part.path) part.floor ? Vector(p.x, p.y, part.rise(p.x, p.y))
      : Vector(part.along(p.x, p.y), part.across(p.x, p.y) + part.depth / 2, 0)];
    if (materia.bim.core.PolygonRoom.area(part.path) < 0) points.reverse();
    final body:materia.cad.parametric.Feature = if (part.assembly == null) verticalPanel(cad, points,
      part.height) else {
        final pieces:Array<materia.cad.parametric.Feature> = [];
        final labels:Array<String> = [];
        for (course in part.layers()) {
          final raised = [for (p in points) Vector(p.x, p.y, p.z + course.offset)];
          pieces.push(verticalPanel(cad, raised, course.layer.thickness));
          labels.push(course.layer.id);
        }
        final stack = cad.add(materia.cad.parametric.features.ToolCollectionFeature(pieces, labels));
        cad.trackFeatureCreation(stack);
        stack;
      };
    final member = cad.createElement(part.label, body);
    if (part.floor) {
      member.setProperty(TypedProperty.token("bim.class", BimSchema.Slab, BimSchema.ElementClass));
      place(member, 0, 0, part.bottom, false);
    } else {
      CadProjection.installProfileWall(cad, member.id, body, part.length(), part.depth, part.height);
      final origin = part.point(0, -part.depth / 2);
      member.setPlacement(Placement(Plane(Vector(origin.x, origin.y, part.bottom),
        Vector(part.ux(), part.uy(), 0), Vector.Z())));
    }
    _ = CadProjection.stageAddToStorey(cad, storey.id, member.id);
    return member;
  }

  internal static function verticalPanel(cad:Document, points:Array<Vector>, dz:Float):materia.cad.parametric.Feature {
    final axis = points[1].subtract(points[0]);
    final plane = Plane(points[0], axis, axis.cross(points[2].subtract(points[0])));
    final local = [for (p in points) {
      final v = plane.toLocal(p);
      Vector(v.x, v.y);
    }];
    final profile = cad.add(materia.cad.parametric.features.PolygonFeature(local, plane));
    cad.trackFeatureCreation(profile);
    final panel = cad.add(materia.cad.parametric.features.ExtrudeFeature(profile, 0, 0, dz));
    cad.trackFeatureCreation(panel);
    return panel;
  }

  static function roofSolid(cad:Document, r:materia.bim.core.Roof, offset:Float,
      thickness:Float):materia.cad.parametric.Feature {
    function extrude(points:Array<Vector>, plane:Plane, dx:Float, dy:Float, dz:Float):materia.cad.parametric.Feature {
      final profile = cad.add(materia.cad.parametric.features.PolygonFeature(points, plane));
      cad.trackFeatureCreation(profile);
      final panel = cad.add(materia.cad.parametric.features.ExtrudeFeature(profile, dx, dy, dz));
      cad.trackFeatureCreation(panel);
      return panel;
    }
    var solid:materia.cad.parametric.Feature = if (r.panels != null || r.spec.form == "hip") {
      final panels:Array<materia.cad.parametric.Feature> = [];
      for (face in r.surface.faces) {
        final points = [for (index in face) {
          final p = r.surface.vertices[index];
          Vector(p.x - r.west, p.y - r.south, p.z - r.low + offset);
        }];
        panels.push(verticalPanel(cad, points, thickness));
      }
      if (panels.length == 1) panels[0] else {
        final joined = cad.add(materia.cad.parametric.features.UnionAllFeature(panels, r.panels != null));
        cad.trackFeatureCreation(joined);
        joined;
      }
    } else {
      // Constant-section panels only require a single sweep.
      final base = r.surface.section(!r.alongX(), r.alongX() ? (r.west + r.east) / 2 : (r.south + r.north) / 2);
      final profile = materia.bim.core.Roof.band(base, offset, thickness);
      final points = [for (p in profile) Vector(p.u - r.start(), p.z - r.low)];
      final plane = r.alongX() ? Plane(Vector(), Vector.Y(), Vector.X())
        : Plane(Vector(), Vector.X(), Vector(0, -1, 0));
      extrude(points, plane, r.alongX() ? r.east - r.west : 0, r.alongX() ? 0 : r.south - r.north, 0);
    };
    for (s in r.openings) {
      final tool = s.round ? cylinder(cad, s.x - r.west, s.y - r.originY(), s.width / 2, -1,
        r.rise + r.spec.thickness + 1)
        : verticalPanel(cad, [for (p in s.polygon()) Vector(p.x - r.west, p.y - r.originY(), -1)],
        r.rise + r.spec.thickness + 2);
      solid = cad.add(materia.cad.parametric.features.BooleanFeature(solid, tool, Cut));
      cad.trackFeatureCreation(solid);
    }
    return solid;
  }

  static function cylinder(cad:Document, x:Float, y:Float, radius:Float, lo:Float,
      hi:Float):materia.cad.parametric.Feature {
    final solid = cad.add(materia.cad.parametric.features.CylinderAlongFeature(Vector(x, y, 0), Vector.Z(),
      radius, lo, hi));
    cad.trackFeatureCreation(solid);
    return solid;
  }

  static function sleeve(cad:Document, r:materia.bim.core.Roof,
      s:materia.bim.core.RoofPenetration.RoofSleeve):materia.cad.parametric.Feature {
    final x = s.x - r.west;
    final y = s.y - r.south;
    final z = s.base - r.low;
    final delta = (Math.abs(s.dx) * s.width + Math.abs(s.dy) * s.depth) / 2;
    function panel(w:Float, d:Float, base:Float, height:Float):materia.cad.parametric.Feature {
      function p(u:Float, v:Float):Vector return Vector(x + u, y + v, base + u * s.dx + v * s.dy);
      return verticalPanel(cad, [p(-w, -d), p(w, -d), p(w, d), p(-w, d)], height);
    }
    function track(f:materia.cad.parametric.Feature):materia.cad.parametric.Feature {
      final piece = cad.add(f);
      cad.trackFeatureCreation(piece);
      return piece;
    }
    final margin = delta == 0 ? 0.0 : delta + 1;
    var solid = s.round ? cylinder(cad, x, y, s.width / 2, z - margin, z + s.height + margin)
      : panel(s.width / 2, s.depth / 2, z, s.height);
    if (s.innerWidth > 0) {
      final bore = s.round ? cylinder(cad, x, y, s.innerWidth / 2, z - margin - 1, z + s.height + margin + 1)
        : panel(s.innerWidth / 2, s.innerDepth / 2, z - 1, s.height + 2);
      solid = track(materia.cad.parametric.features.BooleanFeature(solid, bore, Cut));
    }
    // Slice the upright ring between the two parallel flashing planes.
    if (s.round && delta > 0) {
      solid = track(materia.cad.parametric.features.BooleanFeature(solid,
        panel(s.width / 2 + 1, s.depth / 2 + 1, z, s.height), Common));
    }
    return solid;
  }

  internal static function edgeBoards(cad:Document, storey:Element, r:materia.bim.core.Roof,
      part:materia.bim.core.RoofTrim):Element {
    final parts = [for (face in part.panels.faces)
      verticalPanel(cad, [for (p in face) Vector(p.x - r.west, p.y - r.south, p.z - r.low)], part.height)];
    for (s in part.sleeves) parts.push(sleeve(cad, r, s));
    for (w in part.wedges) {
      // Intersect two opposing sweeps so a cheek or eave can taper to zero.
      final lower = w.bottom.faces[0];
      final upper = w.top.faces[0];
      var span = 1.0;
      for (i in 0...lower.length) span = Math.max(span, upper[i].z - lower[i].z + 1);
      final a = verticalPanel(cad, [for (p in lower) Vector(p.x - r.west, p.y - r.south, p.z - r.low)], span);
      final b = verticalPanel(cad, [for (p in upper) Vector(p.x - r.west, p.y - r.south, p.z - r.low)], -span);
      final piece = cad.add(materia.cad.parametric.features.BooleanFeature(a, b, Common));
      cad.trackFeatureCreation(piece);
      parts.push(piece);
    }
    for (board in part.prisms) {
      final points = [for (p in board.path) Vector(p.u - (board.vertical ? r.south : r.west), p.z - r.low)];
      final plane = board.vertical ? Plane(Vector(board.start - r.west, 0, 0), Vector.Y(), Vector.X())
        : Plane(Vector(0, board.end - r.south, 0), Vector.X(), Vector(0, -1, 0));
      final profile = cad.add(materia.cad.parametric.features.PolygonFeature(points, plane));
      cad.trackFeatureCreation(profile);
      final d = board.end - board.start;
      final piece = cad.add(materia.cad.parametric.features.ExtrudeFeature(profile, board.vertical ? d : 0,
        board.vertical ? 0 : -d, 0));
      cad.trackFeatureCreation(piece);
      parts.push(piece);
    }
    final solid = cad.add(materia.cad.parametric.features.ToolCollectionFeature(parts,
      [for (i in 0...parts.length) part.label + i]));
    cad.trackFeatureCreation(solid);
    final member = cad.createElement(r.spec.label + " / " + part.label, solid);
    member.setProperty(TypedProperty.token("bim.class", BimSchema.Roof, BimSchema.ElementClass));
    _ = CadProjection.stageAddToStorey(cad, storey.id, member.id);
    place(member, r.west, r.south, r.low, false);
    return member;
  }

  internal static function roof(cad:Document, storey:Element, r:materia.bim.core.Roof):Element {
    // Keep material boundaries in one selectable element. Fusing the courses
    // would discard their individual solids and the interfaces at the fascia.
    final solid:materia.cad.parametric.Feature = if (r.layers.length == 0) roofSolid(cad, r, 0, r.spec.thickness) else {
      final parts = [for (part in r.layers) roofSolid(cad, r, part.offset, part.layer.thickness)];
      final labels = [for (part in r.layers) part.layer.id];
      final compound = cad.add(materia.cad.parametric.features.ToolCollectionFeature(parts, labels));
      cad.trackFeatureCreation(compound);
      compound;
    };
    final member = cad.createElement(r.spec.label, solid);
    member.setProperty(TypedProperty.token("bim.class", BimSchema.Roof, BimSchema.ElementClass));
    _ = CadProjection.stageAddToStorey(cad, storey.id, member.id);
    placeRoof(member, r);
    describeRoof(member, r);
    return member;
  }

  internal static function beam(cad:Document, storey:Element, b:materia.bim.core.Beam):Element {
    final member = CadProjection.createBeam(cad, b.spec.label, b.sizeX(), b.sizeY(), b.spec.depth);
    _ = CadProjection.stageAddToStorey(cad, storey.id, member.id);
    place(member, b.left, b.south, b.bottom, false);
    return member;
  }

  internal static function column(cad:Document, storey:Element, c:materia.bim.core.Column):Element {
    final member = CadProjection.createColumn(cad, c.label, c.width, c.depth, c.height);
    _ = CadProjection.stageAddToStorey(cad, storey.id, member.id);
    place(member, c.left(), c.south(), c.bottom, false);
    return member;
  }

  public static function verify(element:Element, expected:Float):Void {
    final actual = element.shape().volume();
    if (!Math.isFinite(actual) || actual <= 0 || Math.abs(actual - expected) > Math.max(0.001, expected * 1e-8))
      throw Exception('Invalid solid ${element.id.value}: expected $expected mm³, found $actual');
  }

  internal static function describeRoof(member:Element, r:materia.bim.core.Roof):Void {
    final assembly = r.spec.assembly;
    if (assembly != null) describeAssembly(member, assembly);
  }

  internal static function layers(cad:Document, member:Element, wall:Wall, height:Int,
      head:Null<materia.bim.core.WallHead>):Void {
    final parts = materia.bim.core.WallLayer.ordered(wall);
    var peak = 0.0;
    if (head != null) {
      if (head.patches != null) peak = head.patches.peak - head.base;
      else for (p in head.x) peak = Math.max(peak, p.z - head.base);
    }
    WallLayers.stage(cad, member, wall.span(), height + peak,
      [for (part in parts) part.layer.id], [for (part in parts) 1.0 * part.layer.thickness]);
  }

  public static function describe(wall:Element, w:Wall):Void describeAssembly(wall, w.assembly);

  static function describeAssembly(member:Element, assembly:materia.bim.core.Assembly):Void {
    member.setProperty(TypedProperty.text("ifc.ArchKit.Assembly", assembly.id));
    for (i in 0...assembly.layers.length) {
      final layer = assembly.layers[i];
      member.setProperty(TypedProperty.text("ifc.ArchKit.Layer" + i,
        layer.material + " " + layer.thickness + " mm"));
    }
    var count = assembly.layers.length;
    while (member.property("ifc.ArchKit.Layer" + count) != null) {
      member.removeProperty("ifc.ArchKit.Layer" + count);
      count++;
    }
  }

  public static function position(wall:Element, w:Wall, elevation:Int):Void {
    place(wall, w.vertical ? w.right() : w.left(), w.bottom(), elevation, w.vertical);
  }

  public static function opening(host:OpeningHostContext, w:Wall,
      o:materia.bim.core.Opening):materia.cad.parametric.InstanceElement {
    return hosted(host, w.assembly.thickness, o.along - w.startTrim, o);
  }

  /** Compile and host an ADR-006 opening `Blueprint` (`WindowBlueprint` or `DoorBlueprint`)
      onto `host.wall` via `BlueprintCompiler`, preserving wall boolean cuts and IFC GUID parity. */
  public static function hostedBlueprint(host:OpeningHostContext, placement:BlueprintHostPlacement,
      blueprint:Blueprint):Result<materia.cad.parametric.InstanceElement, String> {
    final cad = host.cad;
    final spec = placement.spec;
    final hash = blueprint.hash();
    final hashBytes = hash.utf8Bytes();
    final shortHash = hashBytes.length <= 16 ? hash : hash.slice(hash.startIndex(), hashBytes.textIndex(16));
    final cutSuffix = spec == null ? "" : '-${spec.cutKey()}';
    final name = '${blueprint.componentId}-$shortHash$cutSuffix';
    final cached = host.types.get(name);
    final type = if (cached != null) cached else {
      final created = try OpeningDefinition.fromBlueprint(cad, name, blueprint, spec, host.cache);
      host.types.set(name, created);
      created;
    };
    final door = OpeningDefinition.isDoorBlueprint(blueprint);
    final instance = door ? CadProjection.createDoor(cad, placement.label, type)
      : CadProjection.createWindow(cad, placement.label, type);
    tag(host.buildingId, instance, placement.id);
    if (spec != null && spec.installationGap > 0) {
      instance.setProperty(TypedProperty.quantity("ifc.ArchKit.InstallationGap", QuantityKind.Length,
        spec.installationGap, "mm"));
      instance.setProperty(TypedProperty.quantity("ifc.ArchKit.CutBelow", QuantityKind.Length, spec.cutBelow(), "mm"));
    }
    if (cad.hasActiveTransaction()) _ = CadProjection.stageAddToStorey(cad, host.storey.id, instance.id);
    else _ = CadProjection.addToStorey(cad, host.storey.id, instance.id);
    CadProjection.hostOpening(cad, instance, host.wall.id, placement.along, placement.sill);
    return Ok(instance);
  }

  /** Bridge a `materia.bim.core.Opening` through `OpeningBlueprint` + `BlueprintCompiler` and host it on `host.wall`. */
  public static function hostedOpeningBlueprint(host:OpeningHostContext, wallDepth:Float, along:Float,
      o:materia.bim.core.Opening, ?wallFace:String):Result<materia.cad.parametric.InstanceElement, String> {
    final bp = try OpeningBlueprint.fromOpening(o, wallDepth, wallFace);
    return hostedBlueprint(host, {
      along: along,
      sill: o.sill,
      id: o.id,
      label: o.label,
      spec: o
    }, bp);
  }

  internal static function hosted(host:OpeningHostContext, t:Float, along:Float,
      o:materia.bim.core.Opening):materia.cad.parametric.InstanceElement {
    return switch hostedOpeningBlueprint(host, t, along, o) {
      case Ok(instance): instance;
      case Err(message): throw BimError(message);
    };
  }

  /** Caller owns the returned CadKit document. A failed candidate is closed before propagation. */
  public static function build(snapshot:Building, ?cache:CompiledBlueprintCache):Document {
    final built = buildChecked(snapshot, SolidChecks(), cache);
    CadProjection.removeHooks(built.cad, built.hooks);
    return built.cad;
  }

  /**
   * Build an opt-in Manifold fast-preview mesh model for `snapshot` without allocating an OCCT
   * `Document` on supported geometry (walls with rectangular opening cutouts, slabs, roofs,
   * beams, columns, foundations, stairs, polygon parts, and FeatureGraph opening blueprints).
   */
  public static function preview(snapshot:Building, ?cache:FastPreviewCache, ?fallbackLive:LiveModel,
      circularSegments:Int = 0, includeOpeningParts:Bool = false):FastPreviewModel {
    return FastPreviewModel.build(snapshot, cache, fallbackLive, circularSegments, includeOpeningParts);
  }

  /**
   * Compile an eligible ADR-006 `Blueprint` (window, door, kitchen cabinet, or lowerable part)
   * directly into a Manifold `FastPreviewMesh`.
   */
  public static function previewBlueprint(blueprint:Blueprint, ?cache:FastPreviewCache,
      circularSegments:Int = 0):Result<materia.cad.parametric.BlueprintCompiler.FastPreviewMesh, String> {
    return FastPreviewModel.previewBlueprint(blueprint, cache, circularSegments);
  }

  internal static function buildChecked(snapshot:Building, verified:SolidChecks,
      ?cache:CompiledBlueprintCache):{
        cad:Document,
        hooks:CadProjectionHooks
      } {
    final cad = Document(null, false);
    final hooks = CadProjection.installHooks(cad);
    try {
      final project = CadProjection.createProject(cad, snapshot.label);
      final site = CadProjection.createSite(cad, snapshot.label + " site", project.id);
      final building = CadProjection.createBuilding(cad, snapshot.label, site.id);
      tag(snapshot.id, project, ":project");
      tag(snapshot.id, site, ":site");
      tag(snapshot.id, building, snapshot.id);
      // Stage the whole building before evaluating dependent features and opening cuts.
      final transaction = cad.beginTransaction();
      final checks:Array<{element:Element, volume:Float}> = [];
      cad.batchInvalidations(() -> {
        final types = Map<String, Definition>();
        for (level in snapshot.storeys) {
          final base = ElementReference(cad.id, cad.createLevel(level.label, level.elevation).id);
          final top = ElementReference(cad.id,
            cad.createLevel(level.label + " top", level.elevation + level.height).id);
          final storey = CadProjection.createStorey(cad, level.label, building.id, base, top);
          tag(snapshot.id, cad.element(base.elementId), ":base:" + level.id);
          tag(snapshot.id, cad.element(top.elementId), ":top:" + level.id);
          tag(snapshot.id, storey, level.id);
          for (s in level.spaces) {
            tag(snapshot.id, CadProjection.createSpace(cad, s.label, storey.id), s.id);
          }
          for (s in snapshot.stairs) {
            if (s.spec.base == level.id) {
              for (group in s.groups) {
                final member = stair(cad, storey, s, group);
                tag(snapshot.id, member, s.spec.id + group);
                checks.push({element: member, volume: s.volume(group)});
              }
            }
          }
          for (r in snapshot.roofs) {
            if (r.spec.level == level.id) {
              final member = roof(cad, storey, r);
              tag(snapshot.id, member, r.spec.id);
              checks.push({element: member, volume: r.volume()});
              for (part in r.trim) {
                final boards = edgeBoards(cad, storey, r, part);
                tag(snapshot.id, boards, part.id);
                checks.push({element: boards, volume: part.volume()});
              }
            }
          }
          for (b in snapshot.beams) {
            if (b.spec.level == level.id) {
              final member = beam(cad, storey, b);
              tag(snapshot.id, member, b.spec.id);
              checks.push({element: member, volume: b.volume()});
            }
          }
          for (c in snapshot.columns) {
            if (c.base == level.id) {
              final member = column(cad, storey, c);
              tag(snapshot.id, member, c.id);
              checks.push({element: member, volume: c.volume()});
            }
          }
          for (pad in snapshot.pads) {
            if (pad.column.base == level.id) {
              final footing = SlabSolid.concrete(cad, storey, "Pad footing", pad.bottom, pad.parts);
              tag(snapshot.id, footing, pad.id);
              checks.push({element: footing, volume: pad.volume()});
            }
          }
          final raft = snapshot.raft;
          if (raft != null && raft.spec.level == level.id) {
            final member = SlabSolid.concrete(cad, storey, "Raft foundation", raft.bottom, raft.parts);
            tag(snapshot.id, member, raft.id);
            checks.push({element: member, volume: raft.volume()});
          }
          final strip = snapshot.foundation;
          if (strip != null && strip.spec.level == level.id) {
            final member = SlabSolid.foundation(cad, storey, strip);
            tag(snapshot.id, member, strip.id);
            checks.push({element: member, volume: strip.volume()});
          }
          for (part in snapshot.polygonParts(level)) {
            final member = polygonPart(cad, storey, part);
            for (o in part.openings) {
              _ = hosted({
                cad: cad,
                buildingId: snapshot.id,
                storey: storey,
                wall: member,
                types: types,
                cache: cache
              }, part.depth, o.along, o);
            }
            tag(snapshot.id, member, part.id);
            checks.push({element: member, volume: part.volume()});
          }
          for (panel in level.slabs) {
            final slab = SlabSolid.create(cad, storey, panel, level.elevation);
            tag(snapshot.id, slab, panel.id);
            checks.push({element: slab, volume: panel.volume()});
          }
          for (w in level.walls) {
            final t = w.assembly.thickness;
            final wall = CadProjection.stageLevelWall(cad, w.assembly.label + " " + w.id, w.span(), t, {
              base: base,
              top: top,
              baseOffset: 0,
              topOffset: level.clearHeight - level.height
            });
            final head = materia.bim.core.Roof.headFor(snapshot, w);
            if (head != null) WallHeadSolid.replace(cad, wall, w, level.elevation, head);
            position(wall, w, level.elevation);
            tag(snapshot.id, wall, w.id);
            describe(wall, w);
            _ = CadProjection.stageAddToStorey(cad, storey.id, wall.id);
            var area = w.span() * level.clearHeight;
            for (o in w.openings) {
              _ = opening({
                cad: cad,
                buildingId: snapshot.id,
                storey: storey,
                wall: wall,
                types: types,
                cache: cache
              }, w, o);
              area -= o.cutArea();
            }
            layers(cad, wall, w, level.clearHeight, head);
            if (cad.worldPlacement(wall).location.plane.origin.z != level.elevation)
              throw Exception("Wall at incorrect elevation " + w.id);
            checks.push({element: wall, volume: area * t + (head?.volume ?? 0.0)});
          }
        }
      });
      cad.recompute();
      for (check in checks) verified.check(check.element, check.volume);
      transaction.commit();
      return {cad: cad, hooks: hooks};
    } catch (error:Exception) {
      CadProjection.removeHooks(cad, hooks);
      cad.close();
      throw error;
    }
  }
}
