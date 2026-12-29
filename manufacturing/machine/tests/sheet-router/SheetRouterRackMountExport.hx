import materia.machine.structural.fem.AssemblyFemExport;
import materia.machine.component.ComponentValues;
import materia.machine.component.ComponentValue.Boolean;
import materia.machine.component.ComponentValue.Integer;
import materia.machine.component.ComponentValue.Number;
import materia.machine.component.ComponentValue.Token;
import materia.machine.component.ComponentValue.Unset;
import materia.machine.motion.transmission.GearRackRun;
import materia.machine.motion.transmission.PinionPivotAnchor;
import materia.machine.motion.transmission.RadialPinionCarrier;
import materia.machine.structural.LinearMountCleat;
import materia.machine.structural.MountDrilledPlate;
import materia.machine.structural.RectTubeMember;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.MachineAssembly.MachineAssemblyComponent;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.assembly.AssemblyFrames as F;
import std.json.JsonValue;

/** The frozen structural model excludes independently floor-supported services.
 * Keep their declared masses in a separate ledger; do not invent their inertia. */
private class RouterFrameMassView extends MachineAssembly {
  public function new(final source:SheetRouter, final excluded:Array<String>) {
    super();
  }
  override public function components():Array<MachineAssemblyComponent> return [for (row in source.components())
    if (!excluded.contains(row.id)) row];
  override public function mateParents():Map<String, String> return source.mateParents();
  override public function solvedPoses(?state:AssemblyState):Map<String, AssemblyFrame> return source.solvedPoses(state);
}

/** Geometry/material ownership for the local mount solve. No STEP/mesh packet is
 * emitted here; native mass, inertia, poses and source drilling remain auditable. */
class SheetRouterRackMountExport {
  static function inputParameters(part:materia.machine.component.MachineComponent):JsonValue {
    // Some machined hardware has no reconstructible catalogue recipe. Its
    // posed mass/bounds remain mandatory; explicit stock/bores are added below.
    try return parameters(part.values()) catch (error:Exception) {
      if ('$error' != 'Component "' + part.designation + '" has no recipe values') throw error;
      return materia.project.CanonicalJson.toJsonValue({recipeAvailable: false, designation: part.designation});
    }
  }
  static function parameters(values:ComponentValues):JsonValue {
    final fields:Array<std.json.JsonField> = [];
    for (name in values.names()) {
      final entry = values.get(name);
      if (entry == null) throw "Missing component parameter: " + name;
      fields.push(std.json.JsonField(name,
        switch entry {
          case Token(text) if (name == "holes" || name == "mountingRequirements"):
            std.json.Json.parse(text).unwrap();
          case Token(text):
            JsonValue.Text(text);
          case Number(v):
            JsonValue.Number(v);
          case Integer(v):
            JsonValue.Integer(v);
          case Boolean(v):
            JsonValue.Bool(v);
          case Unset:
            JsonValue.Null;
        }));
    }
    return std.json.JsonValue.Object(std.json.JsonObject.of(fields));
  }
  public static function write(machine:SheetRouter, folder:String):Void {
    if (!std.fs.Files.metadata(folder).isOk()) std.fs.Files.createDirectory(folder).unwrap();
    final state = AssemblyState(machine.definition());
    state.setJoint("x", 0);
    state.setJoint("y", machine.routerSpec.workY / 2);
    state.setJoint("z", machine.routerSpec.travelZ);
    state.forwardKinematics();
    final floorSeeds = [
      "vacuumBlower",
      "cabinet",
      "vfd",
      "brakeResistor",
      "mainBreaker",
      "mainContactor",
      "safetyRelay",
      "emergencyStop"
    ];
    final parents = machine.mateParents();
    final floorIds:Array<String> = [];
    final floorParts:Array<JsonValue> = [];
    var floorMass = 0.0;
    for (member in machine.components()) {
      var cursor:Null<String> = member.id;
      final seen:Map<String, Bool> = [];
      var independent = false;
      while (cursor != null && !seen.exists(cursor)) {
        seen.set(cursor, true);
        if (floorSeeds.contains(cursor)) {
          independent = true;
          break;
        }
        cursor = parents.get(cursor);
      }
      if (!independent) continue;
      final mass = member.component.massProperties();
      final pose = state.worldPose(member.id);
      final c = mass.centreOfMass;
      final centre = F.transformPoint(pose,
        c.x,
        c.y,
        c.z);
      floorIds.push(member.id);
      floorMass += mass.mass;
      floorParts.push(materia.cad.parametric.DocumentCodec.toJsonValue({
        id: member.id,
        parentId: parents.get(member.id),
        massKg: mass.mass,
        centreOfMassMm: centre,
        poseMm: F.record(pose),
        materialId: member.component.materialId,
        centroidalInertiaKgMm2World: mass.inertia?.rotated(pose.qx,
          pose.qy,
          pose.qz,
          pose.qw),
        inertiaSource: mass.inertia == null ? "not declared; excluded from frame model" : "component tensor",
        representation: "independent-floor-mass",
        massSource: '${mass.source}'
      }));
    }
    final bodies = AssemblyFemExport.bodies(RouterFrameMassView(machine,
      floorIds), state, folder, _ -> false);
    final inputs:Array<JsonValue> = [];
    for (binding in machine.cableChainBindings) {
      final rows = [for (row in bodies.parts) if (row.id == binding.member) row];
      if (rows.length != 1) throw "Missing chain mass owner";
      final posed = materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(binding.chain.recordAt(b,
        state.joint(binding.axis) + binding.positionOffset, Preview),
        state.worldPose(binding.member)));
      final physical = posed.massProperties();
      final row = rows[0];
      final idx = bodies.parts.indexOf(row);
      bodies.parts[idx] = {
        id: row.id,
        parentId: row.parentId,
        materialId: row.materialId,
        representation: row.representation,
        poseMm: row.poseMm,
        massKg: row.massKg,
        massSource: row.massSource,
        centreOfMassMm: {x: physical.centerOfMass.x, y: physical.centerOfMass.y, z: physical.centerOfMass.z},
        volumeMm3: physical.volume,
        centroidalInertiaKgMm2World: physical.inertiaAtDensity(row.massKg / physical.volume),
        inertiaSource: "routed chain at exported pose, scaled to owned component mass",
        boundsMm: materia.machine.assembly.PosedParts.boxOf(posed),
        stepFile: row.stepFile,
        stepSha256: row.stepSha256
      };
      posed.close();
    }
    for (member in machine.components()) {
      final part = member.component;
      if (!member.id.startsWith("rackMount") && !member.id.startsWith("pinion") && !(part is RectTubeMember)
        && !(part is MountDrilledPlate) && !(part is GearRackRun)) {
        continue;
      }
      final fields:Array<std.json.JsonField> = [
        std.json.JsonField("id", materia.project.CanonicalJson.toJsonValue(member.id)),
        std.json.JsonField("designation", materia.project.CanonicalJson.toJsonValue(part.designation)),
        std.json.JsonField("material", materia.project.CanonicalJson.toJsonValue(part.materialSpec())),
        std.json.JsonField("geometryKey", materia.project.CanonicalJson.toJsonValue(part.geometryKey(Preview))),
        std.json.JsonField("parameters", materia.project.CanonicalJson.toJsonValue(inputParameters(part))),
        std.json.JsonField("pose", materia.project.CanonicalJson.toJsonValue(state.worldPose(member.id)))
      ];
      if ((part is PinionPivotAnchor)) {
        final anchor = cast(part, PinionPivotAnchor);
        fields.push(std.json.JsonField("pivotAnchor",
          materia.project.CanonicalJson.toJsonValue({
            hostZMm: anchor.hostZ,
            topMount: anchor.topMount,
            stockBoxBounds: anchor.stockRegions(),
            bores: anchor.bores
          })));
      }
      if ((part is LinearMountCleat)) {
        final cleat = cast(part, LinearMountCleat);
        fields.push(std.json.JsonField("cleat",
          materia.project.CanonicalJson.toJsonValue({
            stockBoxBounds: cleat.stockRegions(),
            cutBores: cleat.cutBores(),
            connectionEnvelopeN: {tangential: 1000, radial: 400, axial: 400},
            connection: cleat.connection(1000, 400, 400)
          })));
      }
      if ((part is RadialPinionCarrier)) {
        final carrier = cast(part, RadialPinionCarrier);
        fields.push(std.json.JsonField("carrierMotorFlange",
          materia.project.CanonicalJson.toJsonValue(materia.machine.motion.AxisMotor.of(carrier.motor).flange)));
        fields.push(std.json.JsonField("carrierStock",
          materia.project.CanonicalJson.toJsonValue({
            stockBoxBounds: carrier.stockRegions(),
            bossRadiusMm: 14,
            boreRadiusMm: 7,
            thicknessMm: 15
          })));
      }
      inputs.push(std.json.JsonValue.Object(std.json.JsonObject.of(fields)));
    }
    final result = {
      status: "local-model input; no SR5/SR6 acceptance",
      bedMm: machine.routerSpec.workY,
      poseMm: {
        x: 0.0,
        y: machine.routerSpec.workY / 2,
        z: machine.routerSpec.travelZ
      },
      stockBoundsOrder: [
        "x0",
        "x1",
        "y0",
        "y1",
        "z0",
        "z1"
      ],
      parts: bodies.parts,
      totalMassKg: bodies.totalMassKg + floorMass,
      structuralBodyMassKg: bodies.totalMassKg,
      independentFloorMassKg: floorMass,
      independentFloorParts: floorParts,
      materials: bodies.materials,
      mountInputs: inputs,
      moving: [for (axis in [
        "x",
        "y",
        "z"
      ]) {
        axis: axis, mass: SheetRouterSizing.moving(machine, axis)
      }],
      joints: machine.definition().joints,
      assumptions: [
        "Declared rack/motor masses retain their catalogue or assumed distribution basis",
        "Moving cable-chain mass is the whole-chain upper bound; routed inertia is evaluated at the exported pose",
        "Local solid sections, drilling, fastener grips and pivot geometry are inputs, not stiffness ratings",
        "Independent floor services follow the frozen model's exclusion; their declared masses remain in a separate ledger and missing inertia is not fabricated",
        "Preload/contact, bearing clearances, compound creep and actual material properties require explicit bounds",
        "Replay existing J6 histories with nominal stop only; final executed reduced-stop SR5/SR6 campaign remains held"
      ]
    };
    std.fs.Files.writeText(folder + "/mount-input.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(result), "  ") + "\n").unwrap();
    println('Built rack mount inputs ' + machine.routerSpec.workY
      + ': ' + bodies.totalMassKg + ' kg carried-body ledger; ' + floorMass + ' kg independent floor equipment');
    _ = std.io.Stdio.stdout().flush();
  }
  public static function main():Void {
    final bed = std.process.Environment.arguments().length > 0
      ? Float.parse((std.process.Environment.arguments()[0]).trim()).unwrapOr(Float.NaN) : 2600.0;
    if (bed != 2600 && bed != 3150) throw "Choose bed 2600 or 3150";
    final machine = SheetRouter(SheetRouterSpec(bed));
    machine.check().throwIfErrors();
    write(machine, 'build/router-mount-implementation/model-' + bed.toInt());
  }
}
