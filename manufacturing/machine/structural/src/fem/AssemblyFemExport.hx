package materia.machine.structural.fem;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.material.MaterialLibrary;
import materia.project.FileAccess;
import materia.project.Patterns;
import std.crypto.Sha256;

typedef FemMountTermRecord = {
  var name:String;
  var members:Array<String>;
  var flexibilityMPerN:{x:Float, y:Float, z:Float};
  var reference:String;
  var assumed:Bool;
}

typedef FemMountRecord = {
  var receiverId:String;
  var hostId:String;
  var elementId:String;
  var frameMm:materia.assembly.AssemblyRecord.AssemblyFrame;
  var stiffnessNPerMLocal:{x:Float, y:Float, z:Float};
  var terms:Array<FemMountTermRecord>;
  var model:String;
  var massSource:String;
}

typedef FemMaterialRecord = {
  var id:String;
  var densityKgPerM3:Float;
  var youngsModulusPa:Null<Float>;
  var propertiesAssumed:Bool;
  var poissonRatio:Null<Float>;
  var source:String;
}

typedef FemPartRecord = {
  var id:String;
  var parentId:Null<String>;
  var materialId:String;
  var representation:String;
  var poseMm:materia.assembly.AssemblyRecord.AssemblyFrame;
  var massKg:Float;
  var massSource:String;
  var centreOfMassMm:{x:Float, y:Float, z:Float};
  var volumeMm3:Float;
  var centroidalInertiaKgMm2World:materia.cad.InertiaTensor;
  var inertiaSource:String;
  var boundsMm:materia.machine.assembly.PosedParts.PartBox;
  var stepFile:Null<String>;
  var stepSha256:Null<String>;
}

/** Study-independent posed bodies. Callers own selections, interfaces and solver assumptions. */
class AssemblyFemExport {
  /** Preserve geometry while stabilizing timestamps and OCCT's Product N labels. */
  public static function stepText(text:String, memberId:String):String {
    final split = text.splitOnce("DATA;");
    if (split == null) throw "STEP export has no DATA section";
    final timestamp = Patterns.compile("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}");
    final normalized = timestamp.replace(split.before, "1970-01-01T00:00:00") + "DATA;" + split.after;
    final product = Patterns.compile("PRODUCT\\('Product [0-9]+','Product [0-9]+'");
    final label = memberId.replace("'", "''");
    return product.replace(normalized, "PRODUCT('" + label + "','" + label + "'");
  }

  public static function bodies(assembly:MachineAssembly,
      state:AssemblyState,
      folder:String,
      exportSolid:(String) -> Bool):{
        parts:Array<FemPartRecord>,
        materials:Array<FemMaterialRecord>,
        totalMassKg:Float,
        solidMassKg:Float,
        mounts:Array<FemMountRecord>
      } {
    final poses = assembly.solvedPoses(state),
      parts:Array<FemPartRecord> = [],
      materials:Array<FemMaterialRecord> = [],
      materialIds:Array<String> = [];
    final members = assembly.components(), parents = assembly.mateParents();
    members.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final mounts:Array<FemMountRecord> = [], memberIds:Map<String, Bool> = [];
    for (member in members) memberIds.set(member.id, true);
    // Resolve interfaces before expensive CAD work. Mass remains owned by bodies;
    // these records add flexibility only, never a second lumped mount mass.
    for (member in members) {
      final facet = materia.machine.structural.LinearMountCompliance.of(member.component);
      if (facet == null) continue;
      final record = facet.snapshot(), parent = member.id.splitOnceLast("/")?.before;
      final prefix = parent == null ? "" : parent + "/";
      function resolve(id:String):String {
        final path = prefix + id;
        if (!memberIds.exists(path)) throw "Missing FEM mount load-path member: " + path;
        return path;
      }
      final host = resolve(record.host), element = resolve(record.element);
      final terms:Array<FemMountTermRecord> = [];
      for (term in record.terms) {
        terms.push({
          name: term.name,
          members: term.members.map(resolve),
          flexibilityMPerN: {x: term.xMPerN, y: term.yMPerN, z: term.zMPerN},
          reference: term.reference,
          assumed: term.assumed
        });
      }
      final pose = poses.get(member.id);
      if (pose == null) throw "Missing FEM mount pose: " + member.id;
      mounts.push({
        receiverId: member.id,
        hostId: host,
        elementId: element,
        frameMm: F.compose(pose, record.frame),
        stiffnessNPerMLocal: facet.stiffnessNPerM(),
        terms: terms,
        model: "translational series; rotational compliance unqualified",
        massSource: "parts only"
      });
    }
    var totalMass = 0.0, solidMass = 0.0;
    PosedParts.scope(cache -> {
      for (member in members) {
        final id = member.id, component = member.component, pose = poses.get(id);
        if (pose == null) throw 'No FEM pose for $id';
        materia.assembly.AssemblyCodec.validateFrame(pose);
        final material = MaterialLibrary.require(component.materialId);
        if (!materialIds.contains(material.id)) {
          materialIds.push(material.id);
          materials.push({
            id: material.id,
            densityKgPerM3: material.physical.density,
            youngsModulusPa: material.physical.youngsModulusPa,
            propertiesAssumed: material.physical.propertiesAssumed == true,
            poissonRatio: null,
            source: "core/project/src/materia/project/MaterialLibrary.hx"
          });
        }
        final mass = component.massProperties(), c = mass.centreOfMass;
        if (!Math.isFinite(mass.mass) || mass.mass <= 0) throw 'Invalid FEM mass: $id';
        final centre = F.transformPoint(pose, c.x, c.y, c.z);
        var inertia = mass.inertia?.rotated(pose.qx, pose.qy, pose.qz, pose.qw);
        var inertiaSource = mass.inertia == null ? "missing" : "component centroidal tensor rotated to world axes";
        var solid = exportSolid(id), file:Null<String> = null, digest:Null<String> = null;
        var volume:Null<Float> = null, bounds:Null<materia.machine.assembly.PosedParts.PartBox> = null;
        {
          final part = cache.posed(component, pose);
          {
            defer part.close();
            volume = part.volume();
            if (!part.valid() || (solid && part.solidCount() != 1) || !Math.isFinite(volume)
              || volume <= 0) {
              throw 'FEM solid must be valid, connected and positive-volume: $id';
            }
            bounds = PosedParts.boxOf(part);
            if (inertia == null) {
              final physical = part.massProperties();
              if (Math.abs(physical.centerOfMass.x
                - centre.x) + Math.abs(physical.centerOfMass.y - centre.y)
                + Math.abs(physical.centerOfMass.z - centre.z)
                > 1e-5) {
                throw 'Declared FEM mass needs an explicit centroidal tensor when its COM differs from CAD: $id';
              }
              inertia = physical.inertiaAtDensity(mass.mass / physical.volume);
              inertiaSource = "assumed CAD mass distribution scaled to declared component mass";
            }
            if (solid) {
              file = id.replace("/", "__") + ".step";
              part.shape.exportStep(folder + "/" + file);
              final text = stepText(FileAccess.readText(folder + "/" + file), id);
              FileAccess.writeText(folder + "/" + file, text);
              digest = Sha256.digest(std.bytes.Bytes.ofString(text)).toHex();
            }
          }
          if (solid) solidMass += mass.mass;
        }
        totalMass += mass.mass;
        final massSource = switch (mass.source) {
          case Computed(_):
            "Computed";
          case Declared:
            "Declared";
          case EffectiveDensity(_):
            "EffectiveDensity";
          case Modelled:
            "Modelled";
        };
        parts.push({
          id: id,
          parentId: parents.get(id),
          materialId: material.id,
          representation: solid ? "solid" : "mass-only",
          poseMm: pose,
          massKg: mass.mass,
          massSource: massSource,
          centreOfMassMm: centre,
          volumeMm3: volume,
          centroidalInertiaKgMm2World: inertia,
          inertiaSource: inertiaSource,
          boundsMm: bounds,
          stepFile: file,
          stepSha256: digest
        });
      }
    });
    materials.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return {parts: parts, materials: materials, totalMassKg: totalMass, solidMassKg: solidMass, mounts: mounts};
  }
}
