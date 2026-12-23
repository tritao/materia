/** Initial SR6 shop packet, authored stock/joints plus geometry-derived seam candidates. */
class SheetRouterFabrication {
  static function point(v:cadkit.modeling.Vector):Array<Float> return [v.x, v.y, v.z];
  public static function main():Void {
    var root = std.process.Environment.variable("SHEET_ROUTER_FABRICATION_OUTPUT");
    if (root == null) root = "build/sheet-router-work/sr6/native";
    if (!std.fs.Files.metadata(root).isOk()) std.fs.Files.createDirectory(root).unwrap();
    for (length in [2600.0, 3150.0]) {
      var report = root + '/y' + length.toInt() + '.json';
      if (std.fs.Files.metadata(report).isOk()) std.fs.Files.delete(report).unwrap();
      var machine = new SheetRouter(new SheetRouterSpec(length));
      var prep = new SheetRouterFramePreparation(machine);
      prep.findSeams();
      var service = SheetRouterServiceChecks.check(machine, prep);
      var folder = root + '/y' + length.toInt();
      if (!std.fs.Files.metadata(folder).isOk()) std.fs.Files.createDirectory(folder).unwrap();
      var members:Array<{
        id:String,
        sourceStock:String,
        profile:String,
        startMm:Array<Float>,
        endMm:Array<Float>,
        centrelineLengthMm:Float,
        stockLengthMm:Float,
        volumeMm3:Float,
        stepFile:String
      }> = [];
      for (piece in prep.pieces) {
        var path = folder + '/' + piece.id + '.step';
        piece.part.shape.exportStep(path);
        members.push({
          id: piece.id,
          sourceStock: piece.stock.id,
          profile: piece.stock.profile.profileDesignation(),
          startMm: piece.startMm,
          endMm: piece.endMm,
          centrelineLengthMm: piece.stockLengthMm,
          stockLengthMm: piece.stockLengthMm,
          volumeMm3: piece.part.volume(),
          stepFile: path
        });
      }
      var groups:Map<String, {designation:String, description:String, quantity:Int, totalLength:Float}> = new Map();
      for (m in members) {
        var g = groups.get(m.profile);
        var next = g == null ? {
          designation: m.profile,
          description: m.profile,
          quantity: 1,
          totalLength: m.stockLengthMm
        } : {
          designation: g.designation,
          description: g.description,
          quantity: g.quantity + 1,
          totalLength: g.totalLength + m.stockLengthMm
        };
        groups.set(m.profile, next);
      }
      var feet = [for (side in 0...2) for (station in 0...4) {
        id: 'foot$side$station', x: machine.zeroPose('foot$side$station').x,
        y: machine.zeroPose('foot$side$station').y, z: machine.zeroPose('foot$side$station').z
      }];
      var result = {
        status: prep.failures.length == 0 ? "Prepared contacts and seam graph pass; shop checklist still gates release"
          : "Prepared frame checks failed; no release",
        workY: length,
        members: members,
        cutList: [for (g in groups) g],
        declaredWelds: prep.joints,
        seams: prep.seams,
        seamDiagnostics: prep.failures,
        serviceAccess: service,
        preparations: prep.preparations,
        removedInteriorVolumeMm3: prep.removedVolumeMm3,
        jigFootDatumsMm: feet,
        railPadDatumsMm: [machine.zeroPose("railPadYLeft"), machine.zeroPose("railPadYRight")],
        source: "Frozen SheetRouter envelopes; continuous stringers, coped/intersection-trimmed pieces"
      };
      std.fs.Files.writeText(report,
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(result), "  ") + "\n").unwrap();
      println('SR6 Y=$length: ' + members.length + ' prepared pieces, '
        + prep.joints.length + ' joints, ' + prep.seams.length + ' seams, ' + prep.failures.length + ' findings');
      for (failure in prep.failures) println("SR6: " + failure);
      println('SR6 service: ' + service.status);
      for (failure in (cast service.errors:Array<String>)) println('SR6 service: ' + failure);
      prep.close();
    }
  }
}
