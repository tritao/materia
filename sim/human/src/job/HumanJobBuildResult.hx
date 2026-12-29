package materia.human.job;

typedef HumanJobBuildResult = {
  var job:HumanJob;
  var holds:Array<HumanJobHold>;
  var actionSteps:Array<Int>;
}
