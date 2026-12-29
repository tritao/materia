import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.Axis;
import materia.cad.modeling.Curve;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactPart;
import std.bytes.Bytes;
import std.text.StringBuilder;

/** Pinned supplier reference with a separately routed electrical cable; synchronized reference jaw motion. */
class DhGripperPreview {
  public static final DIRECTORY = "manufacturing/machine/examples/dh-gripper";
  public static private(set) var referenceFrame:Null<{offset:Array<Float>, flange:Array<Float>, grasp:Array<Float>}>;
  static final HASH = "8803e2416e133a9ec4766dc77e85595859bfa27d91081fb9154e1e0cebbc4a7c";
  static final EXIT = Vector(242.503081202068, -79.27830199531, 307.089453582398);
  static final TAIL = Vector(395.503081202068, EXIT.y, EXIT.z);
  public static final STRAIGHT_MM = 100.0;
  public static final BEND_RADIUS_MM = 55.0;
  public static final RETURN_MM = 40.0;
  public static final DIAMETER_MM = 6.4;
  public static function directory():String {
    final configured = materia.machine.catalog.SupplierLibraries.dhGripper();
    if (std.fs.Files.metadata(configured + "/build/vendor/PGC-140-50.step").isOk()) return configured;
    var current = std.fs.Files.canonical(std.fs.Files.workingDirectory().toString()).unwrap().toString();
    while (true) {
      final candidate = current + "/" + DIRECTORY;
      if (std.fs.Files.metadata(candidate + "/build/vendor/PGC-140-50.step").isOk()) return candidate;
      if (std.fs.Files.metadata(current + "/build/vendor/PGC-140-50.step").isOk()) return current;
      final parent = ({final _p = std.fs.Path.of(current).parent();
      _p?.toString() ?? "";
      });
      if (parent == current || parent == "") throw "Run prepare-reference.py before building the DH reference";
      current = parent;
    }
  }
  public static function render(id:String, name:String, shape:Shape, color:Array<Float>):SceneArtifactPart {
    final mesh = shape.tessellate(0.15);
    return {
      id: id,
      name: name,
      closed: shape.hasSolidBoundary(),
      red: color[0],
      green: color[1],
      blue: color[2],
      physicalMassKg: 0,
      physicalMassDeclared: true,
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: mesh.edgeSegments,
      edgeIds: mesh.edgeIds,
      faceRanges: [for (r in mesh.faceRanges) {
        faceIndex: r.faceIndex, firstIndex: r.firstIndex, indexCount: r.indexCount
      }]
    };
  }
  // Preserve supplier connector faces without falsely declaring its invalid shell a solid.
  static function renderFaces(id:String, name:String, faces:Array<Shape>, color:Array<Float>):SceneArtifactPart {
    final meshes:Array<materia.cad.Mesh> = [];
    var empty = 0;
    for (face in faces) {
      try {
        meshes.push(face.tessellate(0.15));
      } catch (error:Exception) {
        if (!('$error').contains("shape produced no triangles")) throw error;
        empty++;
      }
    }
    println('Connector: ${faces.length} supplier faces, $empty without renderable triangles');
    var nv = 0;
    var ni = 0;
    for (mesh in meshes) {
      nv += mesh.vertexCount;
      ni += mesh.indexCount;
    }
    final vertices = Bytes.alloc(nv * 24);
    final normals = Bytes.alloc(nv * 24);
    final indices = Bytes.alloc(ni * 4);
    var vo = 0;
    var io = 0;
    final ranges = [];
    for (mesh in meshes) {
      vertices.blit(vo * 24, mesh.vertices, 0, mesh.vertexCount * 24);
      normals.blit(vo * 24, mesh.normals, 0, mesh.vertexCount * 24);
      for (i in 0...mesh.indexCount) indices.setInt32((io + i) * 4, mesh.indices.getInt32(i * 4) + vo);
      for (r in mesh.faceRanges) {
        ranges.push({
          faceIndex: ranges.length,
          firstIndex: io + r.firstIndex,
          indexCount: r.indexCount
        });
      }
      vo += mesh.vertexCount;
      io += mesh.indexCount;
    }
    return {
      id: id,
      name: name,
      red: color[0],
      green: color[1],
      blue: color[2],
      physicalMassKg: 0,
      physicalMassDeclared: true,
      vertexCount: nv,
      indexCount: ni,
      vertices: vertices,
      normals: normals,
      indices: indices,
      faceRanges: ranges
    };
  }
  static function ends():Array<Vector> {
    final bendStart = EXIT.add(Vector(STRAIGHT_MM, 0, 0));
    final bendEnd = bendStart.add(Vector(0, -2 * BEND_RADIUS_MM, 0));
    return [bendStart, bendEnd, bendEnd.add(Vector(-RETURN_MM, 0, 0))];
  }
  static function cable():Part {
    if (STRAIGHT_MM < 100 || BEND_RADIUS_MM < 50
      || DIAMETER_MM >= 2 * BEND_RADIUS_MM) {
      throw "Cable exit clearance or bend radius is below specification";
    }
    final e = ends();
    final centre = e[0].add(Vector(0, -BEND_RADIUS_MM, 0));
    final middle = centre.add(Vector(BEND_RADIUS_MM, 0, 0));
    final curves = [Curve.line(EXIT, e[0]), Curve.arc(e[0], middle, e[1]), Curve.line(e[1], e[2])];
    final path = Curve.wire(curves);
    final profile = Sketch.circle(DIAMETER_MM / 2, Plane(EXIT, Vector.Y(), Vector.X()));
    final result = profile.sweep(path);
    profile.close();
    path.close();
    for (curve in curves) curve.close();
    if (!result.valid() || result.solidCount() != 1) {
      result.close();
      throw "Routed cable is not one valid solid";
    }
    final length = STRAIGHT_MM + BEND_RADIUS_MM * Math.PI + RETURN_MM;
    final expectedVolume = Math.PI * Math.pow(DIAMETER_MM / 2, 2) * length;
    if (Math.abs(result.shape.volume() / expectedVolume - 1) > 0.001) {
      result.close();
      throw "Cable sweep volume disagrees with analytic centreline length";
    }
    println('Cable: diameter $DIAMETER_MM mm; straight $STRAIGHT_MM mm; bend R$BEND_RADIUS_MM mm; length $length mm');
    return result;
  }
  public static function preview():Bytes return build(false);
  public static function previewCustom():Bytes return build(true);
  public static function previewSls():Bytes return build(true, "sls-pa12");
  static function build(custom:Bool, variant:String = "cnc-aluminium"):Bytes {
    final file = directory() + "/build/vendor/PGC-140-50.step";
    final digest = std.crypto.Sha256.digest(std.fs.Files.read(file).unwrap());
    final hex = StringBuilder();
    for (i in 0...digest.length) hex.append(std.text.Format.hex(digest.get(i), 2));
    if (hex.toString() != HASH) throw "Supplier STEP revision changed";
    final source = Shape.importStep(file);
    final owned:Array<Shape> = [source];
    try {
      // This AP203 export mixes 30 free shells (housing, cable/connectors) with
      // ten jaw solids. Keep solids whole; never reconstruct the housing from solids alone.
      final shells = source.subshapeCount(CadKit.ShapeKind.Shell);
      final solids = source.subshapeCount(CadKit.ShapeKind.Solid);
      if (shells != 40 || solids != 10) throw 'Supplier topology changed: $shells shells, $solids solids';
      final rigid:Array<Shape> = [];
      final tail:Array<Shape> = [];
      final removed:Array<Shape> = [];
      var jawLeft:Array<Shape> = [];
      var jawRight:Array<Shape> = [];
      for (i in 0...30) {
        final shell = source.subshape(CadKit.ShapeKind.Shell, i);
        owned.push(shell);
        if (i == 18 || i == 24) {
          for (j in 0...shell.subshapeCount(CadKit.ShapeKind.Face)) {
            final face = shell.subshape(CadKit.ShapeKind.Face, j);
            owned.push(face);
            final bounds = face.bounds();
            final low = bounds.get_min();
            final high = bounds.get_max();
            if (high.get_x() <= EXIT.x + 0.001) rigid.push(face);
            else if (low.get_x() >= TAIL.x - 0.001) tail.push(face);
            else removed.push(face);
          }
        } else {
          final target = shell.bounds().get_min().get_x() > 400 ? tail : rigid;
          for (j in 0...shell.subshapeCount(CadKit.ShapeKind.Face)) {
            final face = shell.subshape(CadKit.ShapeKind.Face, j);
            owned.push(face);
            target.push(face);
          }
        }
      }
      // Two semicylinders per supplier cable span, plus any joining end faces.
      if (removed.length != 6) throw 'Unexpected supplier cable partition: ${removed.length} faces';
      for (i in 0...solids) {
        final solid = source.subshape(CadKit.ShapeKind.Solid, i);
        owned.push(solid);
        if (i < 5) jawLeft.push(solid);
        else jawRight.push(solid);
        final check = Part(solid.cloneShape());
        final valid = check.valid();
        check.close();
        if (!valid) throw 'Invalid supplier jaw solid $i';
      }
      println("Compounding rigid supplier faces");
      final body = Shape.compound(rigid);
      owned.push(body);
      if (custom) {
        // Remove supplier pad and fingertip; keep carriage and its two real screws.
        jawLeft = jawLeft.slice(1, 4);
        jawRight = jawRight.slice(1, 4);
      }
      final leftOpen = Shape.compound(jawLeft);
      final rightOpen = Shape.compound(jawRight);
      owned.push(leftOpen);
      owned.push(rightOpen);
      // Source is fully open. Put meshes at closed; joint coordinates open them.
      var left = leftOpen.translate(Vector(25, 0, 0).native());
      owned.push(left);
      var right = rightOpen.translate(Vector(-25, 0, 0).native());
      owned.push(right);
      var padLeft:Shape;
      var padRight:Shape;
      var fingerLeft:Null<Shape> = null;
      var fingerRight:Null<Shape> = null;
      if (custom) {
        final fl = DhCustomFingers.make(true, variant);
        final fr = DhCustomFingers.make(false, variant);
        final fLeft = fl.shape.cloneShape();
        final fRight = fr.shape.cloneShape();
        fingerLeft = fLeft;
        fingerRight = fRight;
        fl.close();
        fr.close();
        owned.push(fLeft);
        owned.push(fRight);
        final pl = DhCustomFingers.contact(true);
        final pr = DhCustomFingers.contact(false);
        padLeft = pl.shape.cloneShape();
        padRight = pr.shape.cloneShape();
        pl.close();
        pr.close();
        final carriages:Array<Shape> = [];
        final fasteners:Array<Shape> = [];
        for (i in 0...2) {
          for (j in 0...3) {
            final shape = (i == 0 ? jawLeft[j] : jawRight[j]).translate(Vector(i == 0 ? 25 : -25, 0, 0).native());
            owned.push(shape);
            if (j == 0) carriages.push(shape);
            else fasteners.push(shape);
          }
        }
        DhCustomFingers.check(fLeft, fRight, carriages, fasteners, variant);
        // Jaw motion is X only. A separating Y plane proves housing clearance
        // for every jaw coordinate, even though supplier housing is surface-only.
        for (finger in [fLeft, fRight]) {
          if (finger.bounds().get_min().get_y()
            - body.bounds().get_max().get_y() < 1) {
            throw "Custom finger has less than 1 mm housing clearance";
          }
        }
        println("Custom fingers clear the fixed housing by at least 1 mm throughout X travel");
        final l = Shape.compound([left, fLeft]);
        final r = Shape.compound([right, fRight]);
        owned.push(l);
        owned.push(r);
        left = l;
        right = r;
      } else {
        padLeft = jawLeft[0].translate(Vector(25, 0, 0).native());
        padRight = jawRight[0].translate(Vector(-25, 0, 0).native());
      }
      owned.push(padLeft);
      owned.push(padRight);
      final removedCable = Shape.compound(removed);
      owned.push(removedCable);
      // The old cable must actually touch the retained gripper exit.
      if (body.distance(removedCable) > 0.001) throw "Cable partition lost its supplier attachment";
      final e = ends();
      final placement = Location.translation(e[2]).compose(Location.rotation(Axis.Z(),
        -Math.PI)).compose(Location.translation(TAIL.scale(-1)));
      final route = cable();
      owned.push(route.shape.cloneShape());
      route.close();
      final cableShape = owned[owned.length - 1];
      if (cableShape.distance(body) > 0.001) throw "Routed cable does not meet the fixed connector exit";
      if (cableShape.bounds().get_min().get_x()
        < body.bounds().get_max().get_x() - 0.001) {
        throw "Cable route enters the rigid gripper envelope";
      }

      // Both connector joints are intentional contacts; these are static references.
      final envelope = Shape.compound([body, leftOpen, rightOpen]);
      owned.push(envelope);
      final b = envelope.bounds();
      final lo = b.get_min();
      final hi = b.get_max();
      final offset = Vector(-(lo.get_x() + hi.get_x()) / 2, -(lo.get_y() + hi.get_y()) / 2, -lo.get_z());
      // Shared reference frame for composed tools; the annular seat is 2.5 mm
      // ahead of the rear-most 31.5 mm centring boss in the pinned supplier STEP.
      referenceFrame = {
        offset: [offset.x, offset.y, offset.z],
        flange: [194.503081202068 + offset.x, -100.27830199531 + offset.y, 307.089453582398 + offset.z],
        grasp: [194.503081202068 + offset.x, 60 + offset.y, 307.089453582398 + offset.z]
      };
      std.fs.Files.writeText(directory() + "/build/reference-frame.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(referenceFrame), "  ")).unwrap();
      final parts:Array<SceneArtifactPart> = [];
      final shapes = [body, cableShape];
      final ids = ["pgc-140-50", "electrical-cable", "cable-end-connector"];
      final names = [
        "PGC-140-50 fixed housing and cable exit",
        "Wrist-directed electrical lead — R55 return / 100 mm straight",
        "Supplier cable-end connector"
      ];
      final colors = [[0.48, 0.50, 0.53], [0.08, 0.09, 0.11], [0.3, 0.32, 0.35]];
      for (i in 0...shapes.length) {
        final displayed = shapes[i].translate(offset.native());
        owned.push(displayed);
        parts.push(render(ids[i], names[i], displayed, colors[i]));
        shapes[i].exportStep(directory() + '/build/${ids[i]}.step');
        displayed.exportStep(directory() + '/build/${ids[i]}-local.step');
      }
      parts.push(renderFaces(ids[2], names[2], tail, colors[2]));
      // The supplier connector is invalid as a compound. Preserve its actual
      // faces visually and export a conservative box for composed-tool checks.
      var tlo = Vector(Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY);
      var thi = Vector(Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY);
      for (face in tail) {
        final bounds = face.bounds();
        final a = bounds.get_min();
        final hiBound = bounds.get_max();
        tlo = Vector(Math.min(tlo.x, a.get_x()), Math.min(tlo.y, a.get_y()), Math.min(tlo.z, a.get_z()));
        thi = Vector(Math.max(thi.x, hiBound.get_x()), Math.max(thi.y, hiBound.get_y()),
          Math.max(thi.z, hiBound.get_z()));
      }
      final tailBox = materia.machine.component.PartRecordings.evaluate(doc -> doc.boxBetween(tlo.x, thi.x, tlo.y,
        thi.y,
        tlo.z, thi.z));
      final tailReference = tailBox.shape.cloneShape();
      tailBox.close();
      owned.push(tailReference);
      tailReference.exportStep(directory() + "/build/cable-end-connector-envelope.step");
      final model = materia.cad.modeling.AssemblyModel("mm");
      for (i in 0...ids.length) {
        if (i < 2) {
          model.add(ids[i]);
        }
        else {
          final pose = Location.translation(offset).compose(placement).plane;
          // Assembly frame is derived from the same orthonormal cable tangent placement.
          model.add(ids[i], AssemblyFrame(pose.origin.x, pose.origin.y, pose.origin.z, 0, 0, -1, 0));
        }
      }
      for (i in 0...2) {
        final jaw = if (custom)(if (i == 0) jawLeft[0] else jawRight[0]).translate(Vector((if (i == 0) 25 else -25),
          0, 0).native()) else (if (i == 0) left else right).cloneShape();
        owned.push(jaw);
        final shape = jaw.translate(offset.native());
        owned.push(shape);
        final id = i == 0 ? "jaw-left" : "jaw-right";
        parts.push(render(id, i == 0 ? "Left supplier jaw" : "Right supplier jaw", shape, [0.68, 0.7, 0.73]));
        shape.exportStep(directory() + '/build/$id.step');
        if (custom) {
          // Existing composed-tool clearance checks consume this rigid group as one B-rep.
          final group = (i == 0 ? leftOpen : rightOpen).translate(Vector((i == 0 ? 25 : -25) + offset.x,
            offset.y,
            offset.z).native());
          owned.push(group);
          group.exportStep(directory() + '/build/$id-with-screws.step');
        }
      }
      DhGripperJaws.configure(model);
      if (custom) {
        // Each screw is a separate occurrence so service instructions can move it independently.
        for (side in 0...2) {
          for (index in 0...2) {
            final id = "finger-" + (side == 0 ? "left" : "right") + "-screw-" + index;
            final jaw = side == 0 ? "jaw-left" : "jaw-right";
            final closed = (side == 0
              ? jawLeft[index + 1] : jawRight[index + 1]).translate(Vector(side == 0 ? 25 : -25,
              0,
              0).native());
            owned.push(closed);
            final screw = closed.translate(offset.native());
            owned.push(screw);
            parts.push(render(id, "Supplier finger mounting screw", screw, [0.68, 0.7, 0.73]));
            model.add(id);
            model.connector(jaw, id, materia.assembly.AssemblyFrames.identity());
            model.connector(id, "mount", materia.assembly.AssemblyFrames.identity());
            model.mate(id + "-mount", "fixed", jaw, id, id, "mount");
          }
        }
        std.fs.Files.createDirectory(directory() + "/build/" + variant).unwrap();
        final fLeft = fingerLeft;
        final fRight = fingerRight;
        if (fLeft == null || fRight == null) throw "Missing custom fingers";
        for (i in 0...2) {
          final id = i == 0 ? "finger-left" : "finger-right";
          final jaw = i == 0 ? "jaw-left" : "jaw-right";
          final finger = (i == 0 ? fLeft : fRight).translate(offset.native());
          owned.push(finger);
          parts.push(render(id,
            (variant == "sls-pa12" ? "SLS PA12 " : "CNC aluminium ") + (i == 0 ? "left finger" : "right finger"),
            finger,
            variant == "sls-pa12" ? [0.72, 0.73, 0.75] : [0.72, 0.55, 0.26]));
          finger.exportStep(directory() + '/build/$variant/$id.step');
          model.add(id);
          model.connector(jaw, "finger", materia.assembly.AssemblyFrames.identity());
          model.connector(id, "mount", materia.assembly.AssemblyFrames.identity());
          model.mate(id + "-mount", "fixed", jaw, "finger", id, "mount");
        }
        if (variant == "sls-pa12") {
          for (i in 0...2) {
            final component = materia.machine.robotics.OffsetGripperFinger(i == 0, variant);
            final sleeves = component.compressionSleeves();
            for (j in 0...sleeves.length) {
              final sleeve = sleeves[j].shape.translate(offset.native());
              sleeves[j].close();
              owned.push(sleeve);
              final id = 'sleeve-$i-$j';
              final jaw = i == 0 ? "jaw-left" : "jaw-right";
              parts.push(render(id, "Steel compression sleeve", sleeve, [0.55, 0.57, 0.6]));
              model.add(id);
              model.connector(jaw, id, materia.assembly.AssemblyFrames.identity());
              model.connector(id, "mount", materia.assembly.AssemblyFrames.identity());
              model.mate(id + "-mount", "fixed", jaw, id, id, "mount");
              sleeve.exportStep(directory() + '/build/$variant/$id.step');
            }
          }
        }
        final blank = DhCustomFingers.blank();
        final stock = blank.shape.translate(offset.native());
        blank.close();
        owned.push(stock);
        stock.exportStep(directory() + "/build/blank-60-local.step");
        parts.push(render("blank-60", "Aluminium blank 60 x 60 x 20 mm", stock, [0.55, 0.67, 0.78]));
        model.add("blank-60");
      }
      DhGripperJaws.check(model, left, right, padLeft, padRight, custom ? 26 : 0);
      final baseDefinition = model.definition("dh-pgc-articulated-reference");
      final definition:materia.assembly.AssemblyDefinition = {
        schemaVersion: baseDefinition.schemaVersion,
        id: baseDefinition.id,
        lengthUnit: baseDefinition.lengthUnit,
        definitions: [for (component in baseDefinition.definitions) {
          id: component.id,
          connectors: component.connectors,
          robotFlangeConnector: component.robotFlangeConnector,
          collisionHulls: []
        }],
        occurrences: baseDefinition.occurrences,
        joints: baseDefinition.joints,
        couplings: baseDefinition.couplings,
        assemblies: baseDefinition.assemblies,
        exposedConnectors: baseDefinition.exposedConnectors,
        mates: baseDefinition.mates,
        actuators: baseDefinition.actuators,
        encoders: baseDefinition.encoders,
        elasticNetworks: baseDefinition.elasticNetworks,
        sensors: baseDefinition.sensors,
        switches: baseDefinition.switches
      };
      final presentation = if (custom) {
        final bounds = body.bounds();
        final low = bounds.get_min();
        final high = bounds.get_max();
        DhGripperPresentation.build(definition,
          AssemblyVector((low.get_x() + high.get_x()) / 2 + offset.x, (low.get_y() + high.get_y()) / 2 + offset.y,
          (low.get_z() + high.get_z()) / 2 + offset.z));
      } else {
        null;
      }
      final artifact:materia.project.SceneArtifact.SceneArtifactData = presentation == null
        ? {
          lengthUnit: "mm",
          metresPerUnit: 0.001,
          parts: parts,
          assemblyDefinition: definition,
          assemblyState: model.initialState("dh-pgc-articulated-reference").record()
        }
        : {
          lengthUnit: "mm",
          metresPerUnit: 0.001,
          parts: parts,
          assemblyDefinition: definition,
          assemblyState: model.initialState("dh-pgc-articulated-reference").record(),
          presentation: presentation
        };
      final result = SceneArtifact.encode(artifact);
      for (shape in owned) shape.close();
      println(custom ? 'Retained six supplier carriage/screw solids and both connectors; fitted two custom fingers'
        : 'Retained ten supplier jaw solids and both connectors');
      return result;
    } catch (error:Exception) {
      for (shape in owned) shape.close();
      throw error;
    }
  }
  public static function main():Void {
    final custom = !std.process.Environment.arguments().contains("--supplier");
    final sls = std.process.Environment.arguments().contains("--sls");
    final prefix = if (custom)(if (sls) "pgc-sls-fingers" else "pgc-custom-fingers") else "pgc-140-50";
    final output = directory() + '/build/$prefix.mtrg';
    if (custom) {
      final family = materia.machine.robotics.OffsetGripperFinger.family();
      final id = sls ? "sls-pa12" : "cnc-aluminium";
      final variant = family.variant(id);
      final bom = [for (side in ["left", "right"]) family.create(id,
        materia.machine.component.ComponentValues().setToken("side", side)).bom];
      std.fs.Files.writeText(directory() + '/build/$prefix-manufacturing.json',
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          family: family.id,
          interfaceId: family.interfaceId,
          variant: variant.id,
          process: variant.process,
          material: variant.material,
          status: variant.status,
          pendingChecks: variant.pendingChecks(),
          requiredHardwarePerFinger: variant.hardware(),
          bom: bom,
          hardwareBom: [for (item in variant.hardware()) {
            partNumber: item.partNumber, description: item.description, material: item.material,
            quantity: item.quantity * 2
          }],
          fingerStepFiles: ['build/$id/finger-left.step', 'build/$id/finger-right.step']
        }), "  ")).unwrap();
    }
    final bytes = if (custom)(if (sls) previewSls() else previewCustom()) else preview();
    std.fs.Files.write(output, bytes).unwrap();
    println('Exported $output');
    for (opening in (custom ? [26, 60, 76] : [0, 25, 50])) {
      var scene = SceneArtifact.decode(bytes);
      var definition = scene.assemblyDefinition;
      if (definition == null) throw "Preview lost assembly definition";
      if (custom && opening < 60) {
        scene = materia.project.SceneOccurrences.remove(scene, ["blank-60"]);
        definition = scene.assemblyDefinition;
        if (definition == null) throw "Preview lost assembly definition";
      }
      final state = materia.cad.modeling.AssemblyState(definition);
      state.setJoint(DhGripperJaws.MASTER, (opening - (custom ? 26 : 0)) / 2);
      final updatedPresentation = if (custom && scene.presentation != null) {
        final details = scene.presentation.views.filter(view -> view.id == "jaw-detail");
        if (details.length != 1
          || details[0].sections.length != 1) {
          throw "Jaw detail requires exactly one guide section";
        }
        DhGripperPresentation.build(definition, details[0].sections[0].point);
      } else {
        scene.presentation;
      }
      final updatedScene:materia.project.SceneArtifact.SceneArtifactData = {
        extensions: scene.extensions,
        lengthUnit: scene.lengthUnit,
        metresPerUnit: scene.metresPerUnit,
        parts: scene.parts,
        assemblyDefinition: scene.assemblyDefinition,
        assemblyState: state.record(),
        presentation: updatedPresentation,
        recipeDocument: scene.recipeDocument,
        recipeDiagnostics: scene.recipeDiagnostics,
        machining: scene.machining,
        mobileBase: scene.mobileBase,
        missions: scene.missions,
        robotTools: scene.robotTools,
        robotSensors: scene.robotSensors,
        machineMotion: scene.machineMotion,
        controllers: scene.controllers,
        signals: scene.signals,
        project: scene.project,
        printing: scene.printing,
        wireCutting: scene.wireCutting
      };
      std.fs.Files.write(directory() + '/build/$prefix-opening-$opening.mtrg',
        SceneArtifact.encode(updatedScene)).unwrap();
    }
  }
}
