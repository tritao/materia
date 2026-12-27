/** Extra simulation restrictions; physical stops and clearance remain unqualified. */
class StraightPlanningWindow {
  public static function apply(definition:materia.assembly.AssemblyDefinition, layoutPath:String):String {
    var directory = ZeroErrArmPreview.DIRECTORY;
    var path = directory + "/straight-planning-window.json";
    var text = std.fs.Files.readText(path).unwrap(), config = cadkit.parametric.DocumentCodec.parseJsonObject(text);
    if (config.int("schema") != 1 || config.string("status") != "simulation_planning_restriction_only"
      || config.bool("hardwareQualified") != false || config.bool("requiresPoseAndContinuousCollisionChecks") != true
      || config.string("layoutSha256")
      != std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(layoutPath).unwrap())).toHex()
      || config.string("reviewConfigSha256")
      != std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(directory
      + "/clearance-review-config.json").unwrap())).toHex()) {
      throw "Straight planning restriction needs review for the current geometry";
    }
    var limits = config.object("limitsDeg");
    var ids = limits == null ? [] : [for (entry in limits) entry.name];
    if (limits == null || ids.length != 2 || !ids.contains("j3")
      || !ids.contains("j4")) {
      throw "Expected J3/J4 planning restrictions";
    }
    for (id in ids) {
      var range = [for (bound in limits.array(id) ?? []) bound.asNumber() ?? Math.NaN];
      if (range.length != 2 || !Math.isFinite(range[0]) || !Math.isFinite(range[1]) || range[0] >= 0
        || range[1] <= 0 || range[0] < -180 || range[1] > 180) {
        throw "Invalid simulation planning restriction";
      }
      var matched = 0;
      for (j in 0...definition.joints.length) {
        var joint = definition.joints[j];
        if (joint.id == id && joint.type == "revolute") {
          var l = joint.limits;
          definition.joints[j] = {
            id: joint.id,
            type: joint.type,
            role: joint.role,
            parent: joint.parent,
            parentConnector: joint.parentConnector,
            child: joint.child,
            childConnector: joint.childConnector,
            axis: joint.axis,
            limits: {
              lower: range[0] * Math.PI / 180,
              upper: range[1] * Math.PI / 180,
              velocity: l.velocity,
              effort: l.effort,
              overtravel: l.overtravel,
              acceleration: l.acceleration,
              jerk: l.jerk,
              rackingTolerance: l.rackingTolerance,
              assumptions: l.assumptions,
              detents: l.detents,
              rest: l.rest
            },
            defaultValue: joint.defaultValue,
            closureTolerance: joint.closureTolerance,
            driven: joint.driven,
            includePath: joint.includePath,
            passive: joint.passive,
            stop: joint.stop,
            biasForce: joint.biasForce
          };
          matched++;
        }
      }
      if (matched != 1) throw "Missing restricted joint: " + id;
    }
    return std.crypto.Sha256.digest(std.bytes.Bytes.ofString(text)).toHex();
  }
}
