#!/usr/bin/env python3
"""Leave out the parts a free Apple account cannot sign.

Edits project.yml in the build checkout only. The resulting app uses the local
connection of another app, such as LocalDevVPN, instead of its own VPN.
"""
from pathlib import Path
import re

path = Path(__file__).resolve().parents[1] / "project.yml"
text = path.read_text()


def remove(pattern, value):
    result, count = re.subn(pattern, "", value, flags=re.M)
    if count != 1:
        raise SystemExit(f"Expected one match for {pattern!r}, found {count}")
    return result


text = remove(r"^  GlideTunnel:\n(?:    .*\n)+", text)
text = remove(r"^      - target: GlideTunnel\n        embed: true\n", text)
text = remove(r"^        CODE_SIGN_ENTITLEMENTS: Config/SkyPhone\.entitlements\n", text)
if "GlideTunnel" in text or "entitlements" in text.lower():
    raise SystemExit("The project still needs a paid capability")
path.write_text(text)
print("Configured for a free Apple account")
