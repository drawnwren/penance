# Reads locks and changes them, for tests.
{ lib }:
let
  editIf =
    condition: edit: value:
    if condition value then value // edit value else value;
in
rec {
  readLock = src: builtins.fromJSON (builtins.readFile (src + "/penance.lock"));
  unitNamed =
    name: lock:
    lib.findFirst (
      unit: unit.name == name
    ) (throw "the lock has no unit of `${name}`") lock.externalUnits;
  # The edits return the fields to set, for each unit or component that fits.
  editUnits =
    condition: edit: lock:
    lock // { externalUnits = map (editIf condition edit) lock.externalUnits; };
  editHackageUnits = editUnits (unit: unit.source == "hackage");
  editComponent =
    name: edit: lock:
    lock
    // {
      packages = map (
        package:
        package
        // {
          components = map (editIf (component: component.name == name) edit) package.components;
        }
      ) lock.packages;
    };
}
