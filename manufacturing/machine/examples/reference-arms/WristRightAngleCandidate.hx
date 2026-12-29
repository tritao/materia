import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Manufacturer right-angle connector candidate, kept distinct from a qualified wrist mate. */
class WristRightAngleCandidate {
  public static function main():Void {
    final root = ReferenceAssetLocation.DIRECTORY;
    final file = root + "/cad/right-angle-candidate/889D-E5AC-2.stp";
    if (ReferenceWristInterfaces.digest(std.fs.Files.read(file).unwrap())
      != "30ab9dd25f3605885a66fd69ff466d67a67fce81725dd07c7e1832100ef08ea1") {
      throw "Changed right-angle supplier STEP";
    }
    final directory = root + "/wrist-right-angle-candidate";
    final shape = WristPlugCandidate.inspectFile(file, directory,
      "Rockwell 889D-E5AC-* right-angle supplier reference");
    if (shape.subshapeCount(CadKit.ShapeKind.Solid) != 1
      || shape.subshapeCount(CadKit.ShapeKind.Face) != 488) {
      throw "Changed right-angle topology";
    }
    // Keep the complete connector and 5.08 mm of the original cable; remove the
    // supplier illustration's long cable, label sleeve and stripped wire ends.
    final box = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(-25, 75, 5.226 - 25, 5.226 + 25,
      -40,
      40));
    final cropped = shape.common(box.shape);
    box.close();
    final normalized = WristPlugCandidate.pose(cropped,
      AssemblyFrame(0, 0, 0, 0, -Math.sqrt(0.5), 0, Math.sqrt(0.5)));
    cropped.close();
    final check = materia.cad.modeling.Part(normalized.cloneShape());
    if (!check.valid() || check.solidCount() != 1) throw "Derived right-angle connector must remain one valid solid";
    check.close();
    final mesh = normalized.tessellate(0.1);
    std.fs.Files.write(directory + "/layout-plug.vertices", mesh.vertices).unwrap();
    std.fs.Files.write(directory + "/layout-plug.indices", mesh.indices).unwrap();
    normalized.exportStep(directory + "/connector-with-short-stub.step");
    WristPlugCandidate.layout(root,
      directory,
      normalized,
      {
        id: "rockwell-889d-e5ac-right-angle",
        description: "Rockwell right-angle M12 candidate",
        externalBodyStartZMm: 16.002,
        preferredClockDeg: 180,
        offsetsMm: [-8.0, 0.0, 8.0],
        clocksDeg: [0.0, 90.0, 180.0, 270.0],
        separationBoundMm: 5,
        inspectMatingZone: false
      });
    normalized.close();
    shape.close();
    println("Imported supplier right-angle STEP for reference-frame inspection");
  }
}
