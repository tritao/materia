package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.Box3;
import materia.casting.BoxAlgebra;
import materia.casting.CastingFeature;
import materia.casting.CastingProfileGeometry as G;
import materia.casting.CastingRegion;
import materia.casting.CastingSection.CastingSectionContour;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingStrategies.ResolvedFeatureStrategy;
import materia.tooling.casting.CoreSupport.CoreSupportKind;

typedef EPSAccessNetwork = {
  var id:String;
  var featureIds:Array<String>;
  var cavity:CastingRegion;
  var kind:CoreSupportKind;
  var receiverFeatureId:String;
  var receiver:Box3;
}

/** Connected EPS cuts can share a declared opening. A service branch does not
 * need a new breakout merely because its own cut is inside the body. This box
 * path never substitutes a stock envelope for curved material.
 */
class EPSAccessNetworks {
  static inline final EPS = 1e-7;

  /** Existing routed-foot construction, sized from the actual receiver section. */
  public static function add(p:CastingMoldPlan, network:EPSAccessNetwork):CastingMoldPlan.CastingMoldCore {
    var core = MoldCoreLayers.network(network.cavity,
      network.featureIds[0],
      network.id,
      p.document.recipe,
      network.kind);
    if (network.kind == RoutedSocket) {
      // The first certified constant-profile band defines the real foam
      // contact. A protruding insert can put the bed below the body opening;
      // the locating foot spans that dry backing gap without moving the source.
      final kernel = CastingMoldPlanner.geometry;
      if (kernel == null) throw "EPS socket requires the exact section kernel: " + core.id;
      final foam = MoldRegions.exactBounds(core.foamEnvelope, core.id);
      if (Math.abs(foam.z - network.receiver.z) > EPS) throw "EPS socket misses its declared body opening: " + core.id;
      final local = MoldRegions.moved(core.foamEnvelope, F.translation(-foam.x, -foam.y, -foam.z));
      final bands = kernel.prismaticBands(local, foam.width, foam.depth, foam.height, core.id);
      final contact = bands.filter(band -> Math.abs(band.bottomMm) <= EPS);
      if (contact.length != 1) throw "EPS socket has no certified bed contact band: " + core.id;
      final rows = [for (row in contact[0].contours) {
        depth: row.depth, contour: materia.tooling.panel.PanelContours.placed(row.contour, 0, foam.x, foam.y)
      }];
      final bounds = contactRectangle(rows,
        network.receiver,
        core.id,
        3 * p.document.recipe.routerDiameter + 2 * p.document.recipe.minimumLigament);
      final records:Array<CastingMoldPlan.PenetrationPlan> = [];
      core = CoreSupports.socketFoot(core,
        {
          foam: {x: bounds.x, y: bounds.y, width: bounds.width, depth: bounds.depth},
          cavityContact: {
            x: network.receiver.x,
            y: network.receiver.y,
            width: network.receiver.width,
            depth: network.receiver.depth
          },
          baseZ: p.cavity.z,
          contactZ: foam.z
        },
        p.document.recipe,
        p.panels.members[0],
        records);
      for (record in records) p.openings.push(CastingMoldPlan.MoldOpenings.fromRecord(record));
    }
    p.cores.push(core);
    for (id in network.featureIds) p.features.push({featureId: id, kind: EPSFeature, memberIds: [core.id]});
    return core;
  }

  /** A locating foot needs a real rectangular patch, not the bounds of an
   * entire branched section. Grid cells are certified against exact line/arc
   * contours; hole bounds conservatively exclude contact without changing foam.
   */
  public static function contactRectangle(rows:Array<CastingSectionContour>,
      receiver:Box3,
      id:String,
      minimumSide:Float = 0):Box3 {
    var candidates:Array<Box3> = [];
    for (outer in rows) {
      if (outer.depth % 2 == 0) {
        final bounds = G.bounds(outer.contour);
        final domain = BoxAlgebra.intersection(receiver,
          {x: bounds.x, y: bounds.y, z: receiver.z, width: bounds.width, depth: bounds.height,
          height: receiver.height});
        if (domain == null) continue;
        final holes = rows.filter(row -> row.depth == outer.depth + 1 && G.inside(outer.contour,
          row.contour[0].start.x,
          row.contour[0].start.y));
        var xs = [domain.x, domain.x + domain.width];
        var ys = [domain.y, domain.y + domain.depth];
        for (row in [outer].concat(holes)) {
          for (edge in row.contour) {
            for (point in G.extrema(edge)) {
              if (point.x > domain.x && point.x < domain.x + domain.width) xs.push(point.x);
              if (point.y > domain.y && point.y < domain.y + domain.depth) ys.push(point.y);
            }
          }
        }
        function unique(values:Array<Float>):Array<Float> {
          std.Comparison.sort(values);
          final out:Array<Float> = [];
          for (value in values) {
            if (out.length == 0 || value - out[out.length - 1] > EPS) out.push(value);
          }
          return out;
        }
        xs = unique(xs);
        ys = unique(ys);
        final cells:Array<Box3> = [];
        for (x in 0...xs.length - 1) {
          for (y in 0...ys.length - 1) {
            final width = xs[x + 1] - xs[x];
            final depth = ys[y + 1] - ys[y];
            if (G.containsRect(outer.contour, xs[x], ys[y], width, depth)) {
              cells.push({
                x: xs[x],
                y: ys[y],
                z: receiver.z,
                width: width,
                depth: depth,
                height: receiver.height
              });
            }
          }
        }
        final exclusions = [for (hole in holes) {
          final b = G.bounds(hole.contour);
          {
            x: b.x, y: b.y, z: receiver.z, width: b.width, depth: b.height, height: receiver.height
          };
        }];
        candidates = candidates.concat(BoxAlgebra.coalesce(BoxAlgebra.subtract(cells, exclusions)));
      }
    }
    candidates = candidates.filter(box -> box.width > minimumSide + EPS && box.depth > minimumSide + EPS);
    candidates.sort((a, b) -> if (a.width * a.depth != b.width * b.depth) std.Comparison.compare(b.width * b.depth,
      a.width * a.depth) else if (a.x != b.x) std.Comparison.compare(a.x,
      b.x) else std.Comparison.compare(a.y,
      b.y));
    if (candidates.length == 0) throw "EPS socket has no certified rectangular contact: " + id;
    return candidates[0];
  }

  public static function plan(d:ToolingDocument,
      strategies:Array<ResolvedFeatureStrategy>,
      excluded:Array<String>,
      ?reserved:Array<Box3>):Array<EPSAccessNetwork> {
    final ids = [for (strategy in strategies) if (strategy.strategy == SacrificialEPS
      && !excluded.contains(strategy.featureId)) strategy.featureId];
    // Non-box features keep their exact native allocation path. An unrelated
    // circular or stepped cut must not disable a connected box access network.
    final selected = d.input.features.filter(feature -> ids.contains(feature.id)
      && MoldRegions.boxes(MoldRegions.feature(d,
      feature.id)) != null);
    final seeds = selected.filter(feature -> {
      final openings = feature.openings.filter(opening -> opening.kind == BodyFace);
      if (openings.length == 0) return true;
      // A datum crossing a bed-facing void needs the existing shaped network
      // and locating foot. A full-width through-bed access would remove its
      // receiver and the surrounding ligament.
      if (reserved == null || reserved.length == 0) return false;
      final bedFacing = openings.filter(opening -> {
        final normal = materia.casting.CastingCavities.bodyFaceNormal(d.input.envelope,
          opening.target);
        return F.transformVector(d.setup.sourceToMold, normal.x, normal.y, normal.z).z < -1 + EPS;
      });
      if (bedFacing.length == 0) return false;
      final boxes = MoldRegions.boxes(MoldRegions.feature(d, feature.id));
      if (boxes == null) return false;
      return reserved != null && boxes.any(box -> reserved.any(piece -> BoxAlgebra.intersection(box,
        piece) != null));
    });
    if (seeds.length == 0) return [];
    final byFeature = Map<String, Array<Box3>>();
    var voids:Array<Box3> = [];
    for (feature in selected) {
      final boxes = MoldRegions.boxes(MoldRegions.feature(d, feature.id));
      if (boxes == null) throw "Unsupported non-box EPS access network: " + feature.id;
      byFeature.set(feature.id, boxes);
      voids = voids.concat(boxes);
    }
    var steel:Array<Box3> = [];
    final round:Array<{id:String, region:CastingRegion}> = [];
    for (insert in d.input.inserts) {
      final region = MoldRegions.insert(d, insert.id);
      final boxes = MoldRegions.boxes(region);
      if (boxes == null) round.push({id: insert.id, region: region});
      else steel = steel.concat(boxes);
    }
    if (reserved != null) steel = steel.concat(reserved);
    final result:Array<EPSAccessNetwork> = [];
    final bedZ = MoldRegions.exactBounds(MoldRegions.envelope(d), d.input.id).z;
    for (group in BoxAlgebra.groups(BoxAlgebra.subtract(voids, steel))) {
      final members = selected.filter(feature -> {
        final boxes = byFeature.get(feature.id);
        return boxes != null && BoxAlgebra.volume(BoxAlgebra.subtract(boxes, group)) < BoxAlgebra.volume(boxes) - EPS;
      });
      if (!members.any(feature -> seeds.contains(feature))) continue;
      final portals:Array<{featureId:String, kind:CoreSupportKind, box:Box3, area:Float}> = [];
      for (feature in members) {
        for (opening in feature.openings) {
          if (opening.kind == BodyFace) {
            final source = materia.casting.CastingCavities.bodyFaceNormal(d.input.envelope, opening.target);
            final normal = F.transformVector(d.setup.sourceToMold, source.x, source.y, source.z);
            if (Math.abs(normal.z) < 1 - EPS) continue;
            final boxes = byFeature.get(feature.id);
            if (boxes == null) throw "Missing EPS portal geometry: " + feature.id;
            for (box in boxes) {
              final bed = normal.z < 0 && Math.abs(box.z - bedZ) < EPS;
              final fill = normal.z > 0 && Math.abs(box.z + box.height - d.setup.fillHeightMm) < EPS;
              if (bed || fill) {
                portals.push({
                  featureId: feature.id,
                  kind: fill ? Bridge : RoutedSocket,
                  box: box,
                  area: box.width * box.depth
                });
              }
            }
          }
        }
      }
      if (portals.length == 0) continue;
      final region = CastingRegion.Union([for (box in group) MoldRegions.box(box)]);
      for (insert in round) {
        final bounds = materia.casting.CastingRegionBounds.box(insert.region);
        if (bounds != null && !group.any(box -> BoxAlgebra.intersection(box, bounds) != null)) continue;
        if (MoldRegions.overlaps(region,
          insert.region, EPS, insert.id)) {
          throw "Unsupported round insert in box EPS access topology: " + insert.id;
        }
      }
      for (feature in members) {
        final boxes = byFeature.get(feature.id);
        if (boxes == null || BoxAlgebra.volume(BoxAlgebra.subtract(boxes,
          steel.concat(group))) > EPS) {
          throw "EPS access network splits source feature: " + feature.id;
        }
      }
      // Prefer the largest real opening, avoiding a small stem as the load path
      // when the same unit has a full pour-face opening. IDs stabilize equal areas.
      portals.sort((a, b) -> a.area == b.area ? std.Comparison.compare(a.featureId,
        b.featureId) : std.Comparison.compare(b.area,
        a.area));
      final portal = portals[0];
      final featureIds = [for (feature in members) feature.id];
      std.Comparison.sort(featureIds);
      final limits = [for (box in group) BoxAlgebra.limits(box)];
      limits.sort((a, b) -> std.Comparison.compare(ToolingCodec.canonical(a), ToolingCodec.canonical(b)));
      final limitsDigest = ToolingCodec.digest(limits);
      result.push({
        id: "access-core-" + limitsDigest.slice(limitsDigest.startIndex(), limitsDigest.utf8Bytes().textIndex(20)),
        featureIds: featureIds,
        cavity: region,
        kind: portal.kind,
        receiverFeatureId: portal.featureId,
        receiver: portal.box
      });
    }
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
  }
}
