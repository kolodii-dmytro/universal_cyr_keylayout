#!/usr/bin/env python3
"""install_hotkey.py — install "Switch Layout" as a system-wide Quick Action.

Builds an Automator Quick Action in ~/Library/Services that receives the
selected text, pipes it through layout-switch, and replaces the selection with
the result.  Then assigns it a keyboard shortcut.

    ./src/install_hotkey.py                     install with the default key
    ./src/install_hotkey.py --key '@$\\'         use a different key
    ./src/install_hotkey.py --uninstall         remove it

Key equivalents are written in Cocoa's notation: @ command, ^ control,
~ option, $ shift, followed by the (lowercase) key.  So '@^~l' is Ctrl+Opt+Cmd+L
and '^~ ' is Ctrl+Opt+Space.

Unlike the clipboard route (switch_selection.sh), this needs no Accessibility
permission: macOS itself hands the service the selection and puts the result
back.  Apps that do not support Services text replacement are the exception --
use switch_selection.sh there.
"""

import argparse
import os
import plistlib
import shutil
import subprocess
import sys
import uuid

NAME = "Switch Layout"
SERVICE_DIR = os.path.expanduser(f"~/Library/Services/{NAME}.workflow")
DEFAULT_KEY = "@^~l"          # Ctrl+Opt+Cmd+L
STATUS_ID = f"(null - {NAME} - runWorkflowAsService)"
PBS = "/System/Library/CoreServices/pbs"


def build_bundle(binary, key_equivalent):
    action = {
        "action": {
            "AMAccepts": {"Container": "List", "Optional": True,
                          "Types": ["com.apple.cocoa.string"]},
            "AMActionVersion": "2.0.3",
            "AMApplication": ["Automator"],
            "AMParameterProperties": {
                "COMMAND_STRING": {}, "CheckedForUserDefaultShell": {},
                "inputMethod": {}, "shell": {}, "source": {},
            },
            "AMProvides": {"Container": "List", "Types": ["com.apple.cocoa.string"]},
            "ActionBundlePath": "/System/Library/Automator/Run Shell Script.action",
            "ActionName": "Run Shell Script",
            "ActionParameters": {
                "COMMAND_STRING": f'exec "{binary}"\n',
                "CheckedForUserDefaultShell": True,
                "inputMethod": 0,           # 0 = pass the selection on stdin
                "shell": "/bin/zsh",
                "source": "",
            },
            "BundleIdentifier": "com.apple.Automator.RunShellScript",
            "CFBundleVersion": "2.0.3",
            "CanShowSelectedItemsWhenRun": False,
            "CanShowWhenRun": True,
            "Category": ["AMCategoryUtilities"],
            "Class Name": "RunShellScriptAction",
            "InputUUID": str(uuid.uuid4()).upper(),
            "OutputUUID": str(uuid.uuid4()).upper(),
            "UUID": str(uuid.uuid4()).upper(),
            "UnlocalizedApplications": ["Automator"],
            "arguments": {},
            "isViewVisible": 1,
            "location": "309.000000:253.000000",
            "nibPath": "/System/Library/Automator/Run Shell Script.action"
                       "/Contents/Resources/Base.lproj/main.nib",
        },
        "isViewVisible": 1,
    }

    workflow = {
        "AMApplicationBuild": "521",
        "AMApplicationVersion": "2.10",
        "AMDocumentVersion": "2",
        "actions": [action],
        "connectors": {},
        "workflowMetaData": {
            "serviceInputTypeIdentifier": "com.apple.Automator.text",
            "serviceOutputTypeIdentifier": "com.apple.Automator.text",
            "serviceApplicationBundleID": "",
            "serviceApplicationPath": "",
            "serviceInputDefault": False,
            "serviceProcessesInput": 1,     # output replaces the selected text
            "workflowTypeIdentifier": "com.apple.Automator.servicesMenu",
        },
    }

    info = {
        "CFBundleName": NAME,
        "CFBundlePackageType": "APPL",
        "CFBundleIdentifier": "com.apple.automator." + NAME.replace(" ", "-"),
        "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "1.0",
        "NSServices": [{
            "NSMenuItem": {"default": NAME},
            "NSMessage": "runWorkflowAsService",
            "NSSendTypes": ["NSStringPboardType"],
            "NSReturnTypes": ["NSStringPboardType"],
            "NSKeyEquivalent": {"default": key_equivalent},
        }],
    }

    shutil.rmtree(SERVICE_DIR, ignore_errors=True)
    os.makedirs(os.path.join(SERVICE_DIR, "Contents"))
    for filename, payload in (("document.wflow", workflow), ("Info.plist", info)):
        with open(os.path.join(SERVICE_DIR, "Contents", filename), "wb") as fh:
            plistlib.dump(payload, fh)


def set_shortcut(key_equivalent):
    """Record the shortcut in the pbs defaults, where System Settings reads it."""
    entry = (
        '{"%s" = {"enabled_context_menu" = 1; "enabled_services_menu" = 1; '
        '"key_equivalent" = "%s";};}' % (STATUS_ID, key_equivalent)
    )
    subprocess.run(["defaults", "write", "pbs", "NSServicesStatus", entry], check=True)


def clear_shortcut():
    subprocess.run(["defaults", "delete", "pbs", "NSServicesStatus"],
                   check=False, capture_output=True)


def flush():
    subprocess.run([PBS, "-flush"], check=False, capture_output=True)
    subprocess.run([PBS, "-update"], check=False, capture_output=True)


def smoke_test(sample="Ghbdit"):
    """Run the Quick Action exactly as the Services menu would."""
    result = subprocess.run(["automator", "-i", sample, SERVICE_DIR],
                            capture_output=True, text=True)
    return result.returncode == 0 and sample not in result.stdout, result.stdout.strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--key", default=DEFAULT_KEY, help=f"key equivalent (default {DEFAULT_KEY!r})")
    parser.add_argument("--binary", default=os.path.expanduser("~/.local/bin/layout-switch"))
    parser.add_argument("--uninstall", action="store_true")
    args = parser.parse_args()

    if args.uninstall:
        shutil.rmtree(SERVICE_DIR, ignore_errors=True)
        clear_shortcut()
        flush()
        print(f"Removed {SERVICE_DIR} and its keyboard shortcut.")
        return 0

    if not os.path.exists(args.binary):
        print(f"{args.binary} not found — run ./install.sh first.", file=sys.stderr)
        return 1

    build_bundle(args.binary, args.key)
    set_shortcut(args.key)
    flush()

    ok, output = smoke_test()
    print(f"Installed {SERVICE_DIR}")
    print(f"Shortcut : {args.key}")
    print(f"Test     : 'Ghbdit' -> {output}  [{'ok' if ok else 'FAILED'}]")
    if not ok:
        return 1
    print("\nSelect text in any app and press the shortcut.")
    print("It is also in the app menu under Services, and in the right-click menu.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
