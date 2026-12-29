package materia.human.job;

import materia.human.HumanLimb;
import materia.human.action.HumanAction;

typedef HumanJobHold = {
  var action:HumanAction;
  var objectId:String;
  var grasp:Array<Float>;
  var hand:HumanLimb;
}
