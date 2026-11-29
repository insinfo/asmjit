import sys

src, dst, unit, xd, yd = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5])
d = bytearray(open(src, 'rb').read())
assert d[2:4] == b'\xff\xe0' and d[6:11] == b'JFIF\x00'
d[13] = unit
d[14:16] = xd.to_bytes(2, 'big')
d[16:18] = yd.to_bytes(2, 'big')
open(dst, 'wb').write(bytes(d))
