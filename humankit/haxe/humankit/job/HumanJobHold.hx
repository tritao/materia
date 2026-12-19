package humankit.job;

import humankit.HumanLimb;
import humankit.action.HumanAction;

typedef HumanJobHold = {
  var action:HumanAction;
  var objectId:String;
  var grasp:Array<Float>;
  var hand:HumanLimb;
}
