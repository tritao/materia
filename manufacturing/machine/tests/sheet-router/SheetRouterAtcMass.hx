import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.PosedParts;
import materia.machine.structural.fem.AssemblyFemExport.FemPartRecord;
class SheetRouterAtcMass {
  public static function main():Void {
    final saved = SheetRouterAtc.savedState(std.fs.Files
      .readText("manufacturing/machine/tests/sheet-router/atc/tool-table.json").unwrap());
    for (bed in [2600.0, 3150.0]) {
      final machine = SheetRouter(SheetRouterSpec(bed));
      final tools = SheetRouterAtc.savedTools(saved);
      final fixture = SheetRouterAtcAssembly(machine, tools);
      final state = AssemblyState(fixture.definition);
      state.setJoint("x", 800);
      state.setJoint("y", bed / 2);
      state.setJoint("z", 200);
      state.setJoint("rackCoverLift", 600);
      final atc = SheetRouterAtc(machine, tools, 1, json -> {});
      fixture.place(state, atc);
      final rows:Array<FemPartRecord> = [];
      final parents = machine.mateParents();
      for (member in machine.components()) {
        final id = member.id;
        if (id != "rackSupport" && id != "setterPad" && id != "setter"
          && id != "chainYFixedBracket" && id != "toolRack" && id != "rackCover" && !id.startsWith("fork")
          && !id.startsWith("rackCoverLift") && !id.startsWith("atc")) {
          continue;
        }
        final component = member.component;
        final pose = state.worldPose(id);
        final mass = component.massProperties();
        final c = mass.centreOfMass;
        final cache = PosedParts();
        final part = cache.posed(component, pose);
        defer {
          part.close();
          cache.close();
        }
        final physical = part.massProperties();
        final inertia = mass.inertia?.rotated(pose.qx,
          pose.qy,
          pose.qz,
          pose.qw) ?? physical.inertiaAtDensity(mass.mass / physical.volume);
        rows.push({
          id: id,
          parentId: parents.get(id),
          materialId: component.materialId,
          representation: "mass-only",
          poseMm: pose,
          massKg: mass.mass,
          massSource: "CAD/declared",
          centreOfMassMm: F.transformPoint(pose, c.x, c.y, c.z),
          volumeMm3: physical.volume,
          centroidalInertiaKgMm2World: inertia,
          inertiaSource: "CAD distribution scaled to component mass",
          boundsMm: PosedParts.boxOf(part),
          stepFile: null,
          stepSha256: null
        });
      }
      std.fs.Files.writeText('build/sheet-router-work/sr7/mass-y${bed.toInt()}.json',
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          workY: bed,
          parts: rows,
          guideAllowanceKg: 3
        }),
        "  ") + "\n").unwrap();
      fixture.close();
      println('SR7 mass Y=$bed: ' + rows.length + ' parts');
    }
  }
}
