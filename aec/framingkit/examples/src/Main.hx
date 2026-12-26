import deliverykit.DeliveryCli;
import std.process.Environment;

function main():Void DeliveryCli.run(Environment.arguments(), Embed.text("../wall.hxon"));
