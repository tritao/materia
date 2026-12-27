package app;

import nativekit.sim.SimulationAcceptance;
import nativekit.sim.SimulationRequirement;

/** One named project-source check, or a named group of other cases. */
class ProjectSourceCase {
  public final name:String;
  public final run:Null<(String) -> Void>;
  public final members:Array<String>;
  /** Part of the default suite, which runs these in registry order. */
  public final full:Bool;
  /** Explicit Model or simulation evidence contract; no unclassified default. */
  public final requirement:SimulationRequirement;

  function new(name:String,
      run:Null<(String) -> Void>,
      members:Array<String>,
      full:Bool,
      requirement:SimulationRequirement) {
    this.name = name;
    this.run = run;
    this.members = members;
    this.full = full;
    this.requirement = requirement;
  }

  /** A check of the default suite. */
  public static function suite(name:String,
      requirement:SimulationRequirement,
      run:(String) -> Void):ProjectSourceCase return new ProjectSourceCase(name,
    run,
    [],
    true,
    requirement);

  /** A check run only when named: a variant, a slower long form or a fixture for iterating. */
  public static function focused(name:String,
      requirement:SimulationRequirement,
      run:(String) -> Void):ProjectSourceCase return new ProjectSourceCase(name,
    run,
    [],
    false,
    requirement);

  /** A name for several cases, run in the order given. */
  public static function group(name:String, members:Array<String>):ProjectSourceCase return new ProjectSourceCase(name,
    null,
    members,
    false,
    SimulationRequirement.Model);
}

/**
 * Selects and runs project-source cases, one report line each.
 *
 * - `PROJECT_SOURCE_ONLY=a,b` runs the named cases (or groups) in that order.
 * - `PROJECT_SOURCE_FROM=a` runs the default suite from case `a` on.
 * - `PROJECT_SOURCE_LIST=1` prints the default suite's case names, one per line, and runs nothing.
 *
 * Each case reports its wall time, the process's resident and peak resident memory, and the GC heap
 * after a full collection, so a runner can schedule cases by cost and a heap that only grows shows up.
 */
class ProjectSourceSuite {
  public static function run(root:String, cases:Array<ProjectSourceCase>):Int {
    final byName = new Map<String, ProjectSourceCase>();
    for (entry in cases) {
      if (byName.exists(entry.name)) throw 'Project-source case "${entry.name}" is registered twice';
      byName.set(entry.name, entry);
    }
    for (entry in cases) {
      for (member in entry.members) {
        if (!byName.exists(member) || byName.get(member).run
          == null) {
          throw 'Project-source group "${entry.name}" names "$member", which is not a case';
        }
      }
    }
    final defaults = [for (entry in cases) if (entry.full) entry];
    if (nonEmpty(std.process.Environment.variable("PROJECT_SOURCE_LIST"))) {
      for (entry in defaults) println(entry.name);
      return 0;
    }
    final only = std.process.Environment.variable("PROJECT_SOURCE_ONLY"),
      from = std.process.Environment.variable("PROJECT_SOURCE_FROM");
    if (nonEmpty(only) && nonEmpty(from)) throw "PROJECT_SOURCE_ONLY and PROJECT_SOURCE_FROM are exclusive";
    var selected:Array<ProjectSourceCase> = [];
    if (only != null && nonEmpty(only)) {
      for (name in only.split(",")) {
        final entry = byName.get(name.trim());
        if (entry == null) throw 'Unknown project-source case "$name"; cases: ' + [for (c in cases) c.name].join(", ");
        if (entry.run != null) selected.push(entry);
        else for (member in entry.members) selected.push(Present.of(byName.get(member)));
      }
    } else if (nonEmpty(from)) {
      var start = -1;
      for (index in 0...defaults.length) {
        if (defaults[index].name == from) start = index;
      }
      if (start < 0) throw 'PROJECT_SOURCE_FROM names "$from", which is not in the default suite';
      selected = defaults.slice(start);
    } else {
      selected = defaults;
    }
    for (entry in selected) runCase(root, entry);
    return 0;
  }

  static function runCase(root:String, entry:ProjectSourceCase):Void {
    final run = entry.run;
    if (run == null) throw 'Project-source group "${entry.name}" cannot run as a case';
    final check:(String) -> Void = run;
    final started = std.time.Clock.unixTime();
    SimulationAcceptance.run(entry.name, entry.requirement, () -> check(root));
    final seconds = std.time.Clock.unixTime() - started;
    #if hl
    std.memory.Collector.collectFully();
    var heap = Math.round(std.memory.Collector.heapBytes().toFloat() / 1048576);
    #else
    var heap = -1;
    #end
    var memory = residentMegabytes();
    println('project-source case ${entry.name}: ${seconds.roundTo(1)} s, rss ${memory.rss} MB, '
      + 'peak ${memory.peak} MB, heap ${heap} MB');
  }

  /** Current and peak resident set of this process from `/proc/self/status`; -1 where unavailable. */
  static function residentMegabytes():{rss:Int, peak:Int} {
    var rss = -1, peak = -1;
    final status = std.fs.Files.readText("/proc/self/status").unwrapOr("");
    final blanks = materia.project.Patterns.compile("\\s+");
    for (line in status.split("\n")) {
      final fields = [for (field in blanks.split(line)) if (field != "") field];
      if (fields.length < 2) continue;
      if (fields[0] == "VmRSS:") rss = Math.round(Float.parse(fields[1].trim()).unwrapOr(Math.NaN) / 1024);
      if (fields[0] == "VmHWM:") peak = Math.round(Float.parse(fields[1].trim()).unwrapOr(Math.NaN) / 1024);
    }
    return {rss: rss, peak: peak};
  }

  static inline function nonEmpty(value:Null<String>):Bool return value != null && value != "";
}
