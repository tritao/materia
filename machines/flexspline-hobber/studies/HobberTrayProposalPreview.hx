import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.component.PartRecordings;
import materia.project.FileAccess;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactPart;

/** Exploded 3D review of the dimensioned proposal, deliberately separate from the working enclosure. */
class HobberTrayProposalPreview {
  static function polygon(b:DocumentBuilder, loop:Array<Array<Float>>, z0:Float,
      z1:Float):Feature return b.extrude(b.polygon([for (p in loop) Vector(p[0], p[1], 0)],
    Plane.XY().offset(z0)),
    z1 - z0);
  static function shifted(loop:Array<Array<Float>>, offset:Float):Array<Array<Float>> {
    return [for (i in 0...loop.length) {
      final p = loop[i];
      final a = loop[(i + loop.length - 1) % loop.length];
      final b = loop[(i + 1) % loop.length];
      final vx = p[0] - a[0];
      final vy = p[1] - a[1];
      final wx = b[0] - p[0];
      final wy = b[1] - p[1];
      final vl = Math.sqrt(vx * vx + vy * vy);
      final wl = Math.sqrt(wx * wx + wy * wy);
      [p[0] + offset * (-vy / vl - wy / wl), p[1] + offset * (vx / vl + wx / wl)];
    }];
  }
  static function area(loop:Array<Array<Float>>):Float {
    var sum = 0.0;
    for (i in 0...loop.length) {
      final p = loop[i];
      final q = loop[(i + 1) % loop.length];
      sum += p[0] * q[1] - q[0] * p[1];
    }
    return sum / 2;
  }
  static function move(part:Part, x:Float, y:Float, z:Float):Part {
    final result = part.translated(Vector(x, y, z));
    part.close();
    return result;
  }
  public static function main():Void {
    final proposal = HobberTrayProposal();
    final loops = proposal.outlineLoopsMm;
    final points = proposal.socketPositionsMm;
    final outer = [for (l in loops) if (area(l) > 0) l][0];
    final inner = [for (l in loops) if (area(l) < 0) l][0];
    final parts:Array<SceneArtifactPart> = [];
    function add(id:String, name:String, body:Part, color:Array<Float>):Void {
      final material = if (id == "tray-proposal") "compact-laminate" else if (id.startsWith("anchor-"))
        "stainless-sheet" else if (id.startsWith("compression-")) "machined-steel" else "rubber";
      final rendered = AssemblyPreview.part(id, name, body, material);
      parts.push({
        id: rendered.id,
        name: rendered.name,
        closed: rendered.closed,
        comparisonTarget: rendered.comparisonTarget,
        red: color[0],
        green: color[1],
        blue: color[2],
        appearance: rendered.appearance,
        materialId: rendered.materialId,
        materialDensity: rendered.materialDensity,
        materialSpec: rendered.materialSpec,
        volume: rendered.volume,
        centerOfMass: rendered.centerOfMass,
        inertia: rendered.inertia,
        physicalMassKg: rendered.physicalMassKg,
        physicalMassDeclared: rendered.physicalMassDeclared,
        physicalInertiaKgM2: rendered.physicalInertiaKgM2,
        vertexCount: rendered.vertexCount,
        indexCount: rendered.indexCount,
        vertices: rendered.vertices,
        normals: rendered.normals,
        indices: rendered.indices,
        edgeSegments: rendered.edgeSegments,
        edgeIds: rendered.edgeIds,
        faceRanges: rendered.faceRanges,
        faceDescriptors: rendered.faceDescriptors,
        threads: rendered.threads,
        details: rendered.details
      });
    }
    // Lift the sheet 40 mm and the gasket 15 mm to expose the fastening/sealing interfaces.
    final bottom = proposal.trayUndersideMm + 40;
    final top = proposal.trayTopMm + 40;
    final seat = proposal.socketMouthMm;
    final tray = PartRecordings.evaluate(b -> {
      final cuts = [polygon(b, inner, bottom - 1, top + 1)];
      for (pt in points) {
        cuts.push(b.cylinderZ(5.25, bottom - 1, top + 1, pt[0], pt[1]));
        cuts.push(b.cylinderZ(8, top - 7, top + 1, pt[0], pt[1]));
      }
      b.cutAll(polygon(b, outer, bottom, top), cuts);
    });
    if (tray.solidCount() != 1) throw "Proposal tray must be a single solid";
    add("tray-proposal",
      "PROPOSAL: one-piece 13 mm tray; shown 40 mm above installed position",
      tray,
      [0.45, 0.56, 0.64]);
    add("inner-tape-proposal",
      "PROPOSAL: 15 mm tape, 2 mm installed thickness; rear support still to detail",
      PartRecordings.evaluate(b -> b.subtract(polygon(b, shifted(inner, 15), seat + 15, seat + 17),
      polygon(b, inner, seat + 14, seat + 18))),
      [0.15, 0.65, 0.40]);
    add("outer-tape-proposal",
      "PROPOSAL: outer gasket loop; shown 15 mm above installed position",
      PartRecordings.evaluate(b -> b.subtract(polygon(b, shifted(outer, 5), seat + 15, seat + 17),
      polygon(b, shifted(outer, 20), seat + 14, seat + 18))),
      [0.15, 0.65, 0.40]);
    final socket = hobber.HobberSkeleton.reference().traySocket();
    final socketGeometry = socket.geometry();
    if (socketGeometry.solidCount() != 1) throw "Socket must be one solid";
    final freeProbe = PartRecordings.evaluate(b -> b.cylinderZ(2.4, 16, 39.8));
    final freeCommon = socketGeometry.intersect(freeProbe);
    if (freeCommon.volume() > 0.001) throw "Socket blind insertion cavity is obstructed";
    freeCommon.close();
    freeProbe.close();
    final closedProbe = PartRecordings.evaluate(b -> b.cylinderZ(0.5, 14, 14.9));
    final closedCommon = socketGeometry.intersect(closedProbe);
    if (closedCommon.volume() < 0.1) throw "Socket tail must close the insertion cavity";
    closedCommon.close();
    closedProbe.close();
    socketGeometry.close();
    final recipeAssembly = materia.machine.assembly.MachineAssembly();
    recipeAssembly.group("Floor tray");
    recipeAssembly.addComponent("socket", socket);
    final recreated = materia.machine.assembly.MachineAssembly.decode(recipeAssembly.encode());
    final recreatedSocket = recreated.components()[0].component as? materia.machine.structural.CastInsert
      ?? throw Exception("Expected CastInsert for recreated socket");
    if (recreatedSocket.insertSpec().holes[0].threadDepth != 6
      || recreatedSocket.insertSpec().holes[0].depth != 25) {
      throw "Socket recipe lost dimensions";
    }
    for (i in 0...points.length) {
      final pt = points[i];
      add("anchor-socket-" + i,
        "PROPOSAL: M6 x 40 socket, blind bore and crimped tail; OD/tail nominal",
        move(socket.geometry(), pt[0], pt[1], seat - materia.machine.structural.FixingSockets.LENGTH),
        [0.67, 0.70, 0.74]);
      add("compression-sleeve-" + i,
        "PROPOSAL: removable compression sleeve OD10 ID6.6 x 8 mm; lifted with sheet",
        PartRecordings.evaluate(b -> b.subtract(b.cylinderZ(5, seat + 40, seat + 48, pt[0], pt[1]),
        b.cylinderZ(3.3, seat + 39, seat + 49, pt[0], pt[1]))),
        [0.75, 0.76, 0.78]);
    }
    final model = AssemblyModel("mm");
    for (part in parts) {
      model.add(part.id);
      model.ground(part.id);
    }
    final definition = withoutCollisionHulls(model.definition("tray-direct-mount-proposal"));
    final scene:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: parts,
      assemblyDefinition: definition,
      assemblyState: model.initialState("tray-direct-mount-proposal").record(),
      recipeDiagnostics: [
        "EXPLODED DESIGN PROPOSAL. Sheet lifted 40 mm; gasket lifted 15 mm. M6 sockets have nominal OD and crimp dimensions; not vendor CAD.",
        "Rear gasket support, actual anchor fit, coolant grade and full machine travel remain unresolved. Separate from the accepted enclosure scene."
      ]
    };
    final out = proposal.folder + "/build/tray-mounting";
    FileAccess.createDirectory(out);
    final bytes = SceneArtifact.encode(scene);
    final decoded = SceneArtifact.decode(bytes);
    if (decoded.parts.length != parts.length) throw "Tray proposal save/reopen lost parts";
    FileAccess.write(out + "/tray-proposal.mtrg", bytes);
    final detailParts:Array<SceneArtifactPart> = [];
    final detailBody = AssemblyPreview.part("cast-in-socket",
      "M6 x 40 crimped fixing socket; nominal OD/tail, a=25 e=6",
      socket.geometry(),
      "stainless-sheet");
    detailParts.push(detailBody);
    final detailModel = AssemblyModel("mm");
    detailModel.add(detailBody.id);
    detailModel.ground(detailBody.id);
    final detailDefinition = withoutCollisionHulls(detailModel.definition("cast-in-socket-detail"));
    FileAccess.write(out + "/anchor-detail.mtrg",
      SceneArtifact.encode({
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: detailParts,
        assemblyDefinition: detailDefinition,
        assemblyState: detailModel.initialState("cast-in-socket-detail").record(),
        recipeDiagnostics: ["PFEIFER M6 x 40 reference: a=25 / e=6. OD8 and tail shape are nominal study assumptions, not manufacturer CAD."]
      }));
    println('Tray proposal scene: ${parts.length} parts; one solid sheet, routed holes, gasket loops, sleeves and nominal crimped sockets; cavity, closed tail, recipe and scene save/reopen passed.');
  }

  static function withoutCollisionHulls(definition:materia.assembly.AssemblyDefinition):materia.assembly.AssemblyDefinition return {
    schemaVersion: definition.schemaVersion,
    id: definition.id,
    lengthUnit: definition.lengthUnit,
    definitions: [for (d in definition.definitions) {
      id: d.id,
      connectors: d.connectors,
      robotFlangeConnector: d.robotFlangeConnector,
      collisionHulls: []
    }],
    occurrences: definition.occurrences,
    joints: definition.joints,
    couplings: definition.couplings,
    assemblies: definition.assemblies,
    exposedConnectors: definition.exposedConnectors,
    mates: definition.mates,
    actuators: definition.actuators,
    encoders: definition.encoders,
    elasticNetworks: definition.elasticNetworks,
    sensors: definition.sensors,
    switches: definition.switches
  };
}
