from pathlib import Path
import hashlib, subprocess, struct

p = Path("Sources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
source = Path("branding/dragon-preview.jpg")
# A manually committed full-resolution AppIcon.png always takes precedence.
if not p.exists():
    assert hashlib.sha256(source.read_bytes()).hexdigest() == "91de07a55e7fb445a6dfe0af7cd744bffb41cc2e6ce738cb00cb40ebd3962b7a"
    subprocess.run(["sips", "-s", "format", "png", "-z", "1024", "1024", str(source), "--out", str(p)], check=True)
data = p.read_bytes()
assert data[:8] == b"\x89PNG\r\n\x1a\n"
assert struct.unpack(">II", data[16:24]) == (1024, 1024)
assert data[25] == 2, "App icon must be RGB without alpha"
print("Verified 1024x1024 RGB AppIcon")
