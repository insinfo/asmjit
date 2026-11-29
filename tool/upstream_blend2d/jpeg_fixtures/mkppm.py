import math


def gen(w, h, gray, path, seed=1):
    s = seed
    out = bytearray()
    for y in range(h):
        for x in range(w):
            s = (s * 1664525 + 1013904223) & 0xFFFFFFFF
            n = s >> 28
            r = int(128 + 100 * math.sin(x * 0.3 + y * 0.1)) + n
            g = (x * 255 // max(1, w - 1)) ^ (y * 7 & 0xFF)
            b = 255 if ((x // 4 + y // 4) & 1) else 30 + n
            if (x - w / 2) ** 2 + (y - h / 2) ** 2 < (min(w, h) / 3) ** 2:
                r, g, b = 250, 40, 60
            r = max(0, min(255, r))
            g &= 0xFF
            if gray:
                out.append((r * 3 + g * 5 + b * 2) // 10)
            else:
                out += bytes((r, g, b))
    hdr = (b'P5' if gray else b'P6') + b'\n%d %d\n255\n' % (w, h)
    open(path, 'wb').write(hdr + bytes(out))


for (w, h) in [(1, 1), (7, 5), (17, 9), (33, 31), (64, 48), (40, 40)]:
    gen(w, h, False, 'c%dx%d.ppm' % (w, h))
    gen(w, h, True, 'g%dx%d.pgm' % (w, h))
