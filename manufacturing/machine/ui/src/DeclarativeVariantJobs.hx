package materia.machine.ui;

import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.component.extensions.ExtensionCapability;
import materia.jobs.CamPostProcessor;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.jobs.MissionJobExtension.MissionJobAttachment;
import materia.jobs.PressBrakeJobExtension.PressBrakeJobAttachment;
import materia.jobs.PrintJobExtension.PrintJobAttachment;
import materia.jobs.WireCutJobExtension.WireCutJobAttachment;
import materia.sim.blueprint.ui.ProjectVariantModel.JobInspectorCard;
import materia.sim.blueprint.ui.ProjectVariantModel.JobInspectorFact;
import materia.sim.blueprint.ui.ProjectVariantModel.JobInspectorItem;
import materia.sim.blueprint.ui.VariantJobContributor;
import materia.sim.blueprint.ui.VariantJobContributor.VariantCamProgram;
import std.fs.Path;

/** Inspector cards and CAM posting for the 5 declarative `.job.hxon` attachment types of `materia-jobs`. */
class DeclarativeVariantJobs implements VariantJobContributor {
  public function new() {}

  public function canPost(payload:ExtensionCapability):Bool return CamPostProcessor.defaultFormat(payload) != null;

  public function post(payload:ExtensionCapability, format:Null<String>):Result<VariantCamProgram, String> {
    return switch CamPostProcessor.post(payload, format) {
      case Ok(posted): Ok({
        kind: posted.kind,
        format: posted.format,
        extension: posted.extension,
        programText: posted.programText,
        lineCount: posted.lineCount,
        estimatedCycleTimeSec: posted.estimatedCycleTimeSec
      });
      case Err(reason): Err(reason);
    };
  }

  public function describe(record:AttachedDocumentRecord, projectDir:Null<String>):Null<JobInspectorCard> {
    final payload = record.payload;
    if (payload == null) return null;
    if (payload is MachiningJobAttachment) return describeMachining(payload, record.path, projectDir);
    if (payload is PrintJobAttachment) return describePrint(payload, record.path, projectDir);
    if (payload is WireCutJobAttachment) return describeWireCut(payload, record.path, projectDir);
    if (payload is MissionJobAttachment) return describeMission(payload, record.path, projectDir);
    if (payload is PressBrakeJobAttachment) return describePressBrake(payload, record.path, projectDir);
    return null;
  }

  static function describeMachiningTool(diameter:Null<Float>, flutes:Null<Int>, rpm:Null<Float>,
      catalog:Null<String>):String {
    if (diameter != null && flutes != null && rpm != null)
      return 'Ø${fmtNum(diameter)} mm ${flutes}F @ ${fmtNum(rpm)} rpm';
    return catalog ?? "catalog tool";
  }

  static function numberOrAuto(value:Null<Float>):String return value == null ? "auto" : fmtNum(value);

  static function describeMachining(att:MachiningJobAttachment, recordPath:String,
      projectDir:Null<String>):JobInspectorCard {
    final srcPath = resolveSourcePath(att.path, recordPath, projectDir);
    final toolLabels = [
      for (t in att.tools) describeMachiningTool(t.diameter, t.flutes, t.rpm, t.catalog)
    ];
    final axisLabels = [for (a in att.axes) formatAxis(a.name, a.joint, a.stage)];
    final facts:Array<JobInspectorFact> = [
      {
        label: "Stock",
        value: '${fmtNum(att.stock.x)} × ${fmtNum(att.stock.y)} × ${fmtNum(att.stock.z)} mm (${att.stock.material})'
      },
      {
        label: "Tools",
        value: '${att.tools.length}' + (toolLabels.length > 0 ? ' · ${toolLabels.join("; ")}' : "")
      },
      {label: "Operations", value: '${att.operations.length}'},
      {label: "Bound Axes", value: axisLabels.length > 0 ? axisLabels.join(", ") : "None"}
    ];
    if (srcPath != null) facts.push({label: "Source", value: srcPath});
    final items:Array<JobInspectorItem> = [];
    for (idx in 0...att.operations.length) {
      final op = att.operations[idx];
      final stepdownNote = op.stepdown != null ? ' · step ${fmtNum(op.stepdown)} mm' : "";
      items.push({
        id: op.id,
        label: '${idx + 1}. ${op.label} [${op.kind}]',
        detail: 'Tool #${op.toolId} · depth ${numberOrAuto(op.depth)} mm$stepdownNote · ${numberOrAuto(op.feedrate)} mm/min'
      });
    }
    return {
      kind: "machining-job",
      kindLabel: "Machining Job",
      title: att.label,
      subtitle: '${att.stock.material} · ${att.tools.length} tool${plural(att.tools.length)} · ${att.operations.length} op${plural(att.operations.length)}',
      sourcePath: srcPath,
      facts: facts,
      itemsHeading: 'Operations (${att.operations.length})',
      items: items
    };
  }

  static function describePrint(att:PrintJobAttachment, recordPath:String,
      projectDir:Null<String>):JobInspectorCard {
    final srcPath = resolveSourcePath(att.path, recordPath, projectDir);
    var maxHeightMm = 0.0;
    for (region in att.regions) {
      final top = region.origin[2] + region.height;
      if (top > maxHeightMm) maxHeightMm = top;
    }
    var maxMoveLayer = 0;
    for (mv in att.moves) {
      if (mv.layer > maxMoveLayer) maxMoveLayer = mv.layer;
    }
    final regionLayers = att.extruder.layerHeight > 0.0 && maxHeightMm > 0.0
      ? Math.ceil(maxHeightMm / att.extruder.layerHeight) : 0;
    final layerCount = regionLayers > maxMoveLayer ? regionLayers : maxMoveLayer;
    final axisLabels = [for (a in att.axes) formatAxis(a.name, a.joint, a.stage)];
    final layerSummary =
      '$layerCount layer${plural(layerCount)} · ${att.regions.length} region${plural(att.regions.length)}'
      + (att.moves.length > 0 ? ' · ${att.moves.length} moves' : "");

    final facts:Array<JobInspectorFact> = [
      {
        label: "Filament",
        value: '${att.filament.material} · Ø${fmtNum(att.filament.diameter)} mm · ${fmtNum(att.filament.nozzleTemp)} °C / ${fmtNum(att.filament.bedTemp)} °C bed'
      },
      {
        label: "Nozzle / Layer",
        value: 'Ø${fmtNum(att.extruder.nozzleDiameter)} mm nozzle · ${fmtNum(att.extruder.layerHeight)} mm layer · ${fmtNum(att.extruder.printSpeed)} mm/s'
      },
      {
        label: "Build Volume",
        value: '${fmtNum(att.bed.x)} × ${fmtNum(att.bed.y)} × ${fmtNum(att.bed.z)} mm'
      },
      {label: "Layers / Regions", value: layerSummary},
      {label: "Bound Axes", value: axisLabels.length > 0 ? axisLabels.join(", ") : "None"}
    ];
    if (srcPath != null) facts.push({label: "Source", value: srcPath});

    final items:Array<JobInspectorItem> = [];
    for (idx in 0...att.regions.length) {
      final r = att.regions[idx];
      items.push({
        id: r.id,
        label: '${idx + 1}. ${r.label} [${r.kind}]',
        detail: '${fmtNum(r.x)} × ${fmtNum(r.y)} × ${fmtNum(r.height)} mm · ${r.walls} walls · ${fmtNum(r.infill)}% infill'
      });
    }
    return {
      kind: "print-job",
      kindLabel: "3D Print Job",
      title: att.label,
      subtitle: '${att.filament.material} · Ø${fmtNum(att.extruder.nozzleDiameter)} mm · ${fmtNum(att.extruder.layerHeight)} mm layer · $layerCount layers',
      sourcePath: srcPath,
      facts: facts,
      itemsHeading: 'Regions (${att.regions.length})',
      items: items
    };
  }

  static function describeWireCut(att:WireCutJobAttachment, recordPath:String,
      projectDir:Null<String>):JobInspectorCard {
    final srcPath = resolveSourcePath(att.path, recordPath, projectDir);
    var totalWaypoints = 0;
    for (cut in att.cuts) totalWaypoints += cut.waypoints.length;
    final axisLabels = [for (a in att.axes) formatAxis(a.name, a.joint, a.stage)];
    final facts:Array<JobInspectorFact> = [
      {
        label: "Foam Block",
        value: '${fmtNum(att.stock.x)} × ${fmtNum(att.stock.y)} × ${fmtNum(att.stock.span)} mm (${att.stock.material})'
      },
      {
        label: "Hot Wire",
        value: 'kerf ${fmtNum(att.wire.kerf)} mm · ${fmtNum(att.wire.temperature)} °C · ${fmtNum(att.wire.feedrate)} mm/min'
      },
      {
        label: "4-Axis Waypoints",
        value: '$totalWaypoints synced XY/UV waypoints (${att.cuts.length} cut${plural(att.cuts.length)})'
      },
      {label: "Bound Axes", value: axisLabels.length > 0 ? axisLabels.join(", ") : "None"}
    ];
    if (srcPath != null) facts.push({label: "Source", value: srcPath});

    final items:Array<JobInspectorItem> = [];
    for (idx in 0...att.cuts.length) {
      final cut = att.cuts[idx];
      items.push({
        id: cut.id,
        label: '${idx + 1}. ${cut.label}',
        detail: '${cut.waypoints.length} synchronized 4-axis waypoints'
      });
    }
    return {
      kind: "wirecut-job",
      kindLabel: "Hot-Wire Cut Job",
      title: att.label,
      subtitle: '${att.stock.material} · kerf ${fmtNum(att.wire.kerf)} mm · $totalWaypoints waypoints',
      sourcePath: srcPath,
      facts: facts,
      itemsHeading: 'Cut Paths (${att.cuts.length})',
      items: items
    };
  }

  static function describeMission(att:MissionJobAttachment, recordPath:String,
      projectDir:Null<String>):JobInspectorCard {
    final srcPath = resolveSourcePath(att.path, recordPath, projectDir);
    final jointLabels = [for (j in att.joints) '${j.name.toUpperCase()} (${j.kind})'];
    final stepKinds:Array<String> = [];
    for (step in att.steps) {
      if (!stepKinds.contains(step.kind)) stepKinds.push(step.kind);
    }
    final toolDetail = '${att.tool.mode} · ${att.tool.label} · ${fmtNum(att.tool.defaultSpeedMmS)} mm/s';
    final wsReach = att.workspace.maxReachMm != null ? ' · reach ${fmtNum(att.workspace.maxReachMm)} mm' : "";
    final facts:Array<JobInspectorFact> = [
      {label: "Tool Mode", value: toolDetail},
      {
        label: "Bound Joints",
        value: '${att.joints.length}' + (jointLabels.length > 0 ? ' · ${jointLabels.join(", ")}' : "")
      },
      {
        label: "Steps",
        value: '${att.steps.length} (${stepKinds.join(", ")})'
      },
      {
        label: "Workspace",
        value: '${fmtNum(att.workspace.x)} × ${fmtNum(att.workspace.y)} × ${fmtNum(att.workspace.z)} mm$wsReach'
      }
    ];
    if (srcPath != null) facts.push({label: "Source", value: srcPath});

    final items:Array<JobInspectorItem> = [];
    for (idx in 0...att.steps.length) {
      final step = att.steps[idx];
      final parts:Array<String> = ['${fmtNum(step.speedMmS)} mm/s'];
      if (step.durationS != null) parts.push('${fmtNum(step.durationS)} s');
      if (step.torqueNm != null) parts.push('${fmtNum(step.torqueNm)} Nm');
      if (step.jointTargets.length > 0) parts.push('${step.jointTargets.length} joint targets');
      if (step.toolActive) parts.push("tool active");
      items.push({
        id: step.id,
        label: '${idx + 1}. ${step.label} [${step.kind}]',
        detail: parts.join(" · ")
      });
    }
    return {
      kind: "robot-mission",
      kindLabel: "Robot Mission",
      title: att.label,
      subtitle: 'Mode: ${att.tool.mode} · ${att.joints.length} bound joint${plural(att.joints.length)} · ${att.steps.length} step${plural(att.steps.length)}',
      sourcePath: srcPath,
      facts: facts,
      itemsHeading: 'Mission Steps (${att.steps.length})',
      items: items
    };
  }

  static function describePressBrake(att:PressBrakeJobAttachment, recordPath:String,
      projectDir:Null<String>):JobInspectorCard {
    final srcPath = resolveSourcePath(att.path, recordPath, projectDir);
    final angles = [for (b in att.bends) '${fmtNum(b.angleDeg)}°'];
    final axisLabels = [for (a in att.axes) formatAxis(a.name, a.joint, a.stage)];
    final facts:Array<JobInspectorFact> = [
      {
        label: "Sheet Blank",
        value: '${att.sheet.material} · ${fmtNum(att.sheet.thicknessMm)} mm × ${fmtNum(att.sheet.widthMm)} mm × ${fmtNum(att.sheet.lengthMm)} mm'
      },
      {
        label: "Bend Stations",
        value: '${att.bends.length} (${angles.join(", ")})'
      },
      {
        label: "Peak Tonnage",
        value: '${fmtNum(att.maxTonnageT)} t (air bending)'
      },
      {
        label: "Max Ram Stroke",
        value: '${fmtNum(att.maxStrokeMm)} mm'
      },
      {label: "Bound Axes", value: axisLabels.length > 0 ? axisLabels.join(", ") : "None"}
    ];
    if (srcPath != null) facts.push({label: "Source", value: srcPath});

    final items:Array<JobInspectorItem> = [];
    for (idx in 0...att.bends.length) {
      final b = att.bends[idx];
      items.push({
        id: b.id,
        label: '${idx + 1}. ${b.label} (${fmtNum(b.angleDeg)}°)',
        detail: 'V-die ${fmtNum(b.vDieOpeningMm)} mm · ${fmtNum(b.requiredTonnageT)} t · stroke ${fmtNum(b.ramStrokeMm)} mm · X ${fmtNum(b.backgaugeXMm)} mm'
      });
    }
    return {
      kind: "press-brake-job",
      kindLabel: "Press Brake Job",
      title: att.label,
      subtitle: '${att.sheet.material} · ${att.bends.length} bend${plural(att.bends.length)} · ${fmtNum(att.maxTonnageT)} t · ${fmtNum(att.maxStrokeMm)} mm stroke',
      sourcePath: srcPath,
      facts: facts,
      itemsHeading: 'Bend Stations (${att.bends.length})',
      items: items
    };
  }

  static function formatAxis(name:String, joint:Null<String>, stage:Null<String>):String {
    final refs:Array<String> = [];
    if (joint != null && joint != "") refs.push('#$joint');
    if (stage != null && stage != "") refs.push(stage);
    final label = name.toUpperCase();
    return refs.length > 0 ? '$label (${refs.join("/")})' : label;
  }

  static function resolveSourcePath(attPath:Null<String>, recordPath:String,
      projectDir:Null<String>):Null<String> {
    final raw = if (attPath != null && attPath != "") attPath else if (recordPath != "") recordPath else null;
    if (raw == null) return null;
    if (projectDir != null && projectDir != "") {
      final prefix = projectDir.endsWith("/") ? projectDir : projectDir + "/";
      if (raw.startsWith(prefix)) return raw.slice(prefix.endIndex());
    }
    return Path.of(raw).name();
  }

  static function plural(count:Int):String return count == 1 ? "" : "s";

  static function fmtNum(value:Float):String {
    final rounded = value.roundTo(2);
    final whole = Math.floor(rounded + 0.5);
    if (Math.abs(rounded - whole) < 1e-6 && Math.abs(whole) < 1e9) {
      return '$whole';
    }
    return '$rounded';
  }
}
