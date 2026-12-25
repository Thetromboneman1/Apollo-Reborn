#!/usr/bin/env python3
"""Write the Swift that Xcode generates from a .intentdefinition, for Linux.

    intentdefinition_to_swift.py Widgets.intentdefinition > Intents.swift

Covers what a widget configuration needs: the @objc enums and the INIntent
subclasses with their parameters. The Siri handling protocols and responses
Xcode also emits aren't used by the widgets.
"""
import plistlib
import sys

VALUE_TYPES = {"String": "String?", "Boolean": "NSNumber?"}


def main():
    with open(sys.argv[1], "rb") as handle:
        root = plistlib.load(handle)
    out = ["// Generated from the .intentdefinition by intentdefinition_to_swift.py.", "import Intents", ""]
    enums = set()
    for enum in root["INEnums"]:
        name = enum["INEnumName"]
        enums.add(name)
        out += [f"@objc public enum {name}: Int {{", "    case unknown = 0"]
        out += [f"    case {v['INEnumValueName']} = {v['INEnumValueIndex']}" for v in enum["INEnumValues"]]
        out += ["}", ""]
    for intent in root["INIntents"]:
        name = intent["INIntentName"] + "Intent"
        out += [f"@objc({name})", f"public class {name}: INIntent {{"]
        for param in intent.get("INIntentParameters", []):
            enum = param.get("INIntentParameterEnumType")
            if param.get("INIntentParameterSupportsMultipleValues"):
                sys.exit(f"{name}: multiple-value parameters aren't supported")
            kind = enum if enum in enums else VALUE_TYPES.get(param["INIntentParameterType"])
            if kind is None:
                sys.exit(f"{name}: unsupported type {param['INIntentParameterType']}")
            out.append(f"    @NSManaged public var {param['INIntentParameterName']}: {kind}")
        out += ["}", ""]
    print("\n".join(out))


if __name__ == "__main__":
    main()
