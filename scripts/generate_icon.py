from pathlib import Path
import struct, zlib
p = Path("Sources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
if not p.exists():
    n = 1024
    rows = []
    for y in range(n):
        row = bytearray([0])
        for x in range(n):
            color = (23, 102, 196)
            if (190 <= x < 834 and 350 <= y < 740) or (190 <= x < 450 and 270 <= y < 350):
                color = (246, 250, 255)
            if 245 <= x < 779 and 425 <= y < 680:
                color = (112, 182, 255)
            row.extend(color)
        rows.append(row)
    def chunk(tag, data):
        return struct.pack(">I",len(data))+tag+data+struct.pack(">I",zlib.crc32(tag+data)&0xffffffff)
    p.write_bytes(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",n,n,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(b"".join(rows),9))+chunk(b"IEND",b""))
