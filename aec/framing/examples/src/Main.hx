import materia.building.BuildingCli;
import std.process.Environment;

function main():Void BuildingCli.run(Environment.arguments(), Embed.text("../wall.hxon"));
