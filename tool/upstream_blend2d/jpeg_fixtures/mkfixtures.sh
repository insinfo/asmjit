#!/bin/sh
# Generates the JPEG fixtures of test/data/blend2d_codec/ (jpeg_*.jpg) with
# libjpeg's cjpeg/jpegtran and ImageMagick. Run from this directory.
set -e
OUT="$1"
mkdir -p "$OUT"
python3 -I mkppm.py

# Baseline, sampling variants.
cjpeg -quality 85 -sample 1x1 c33x31.ppm > "$OUT/jpeg_b444_33x31.jpg"
cjpeg -quality 85 -sample 2x2 c33x31.ppm > "$OUT/jpeg_b420_33x31.jpg"
cjpeg -quality 75 -sample 2x2 c64x48.ppm > "$OUT/jpeg_b420_64x48.jpg"
cjpeg -quality 85 -sample 2x1 c33x31.ppm > "$OUT/jpeg_b422_33x31.jpg"
cjpeg -quality 85 -sample 1x2 c33x31.ppm > "$OUT/jpeg_b440_33x31.jpg"
cjpeg -quality 85 -sample 4x1 c33x31.ppm > "$OUT/jpeg_b411_33x31.jpg"
cjpeg -quality 85 -sample 3x1 c17x9.ppm > "$OUT/jpeg_b311_17x9.jpg"
cjpeg -quality 85 -sample 4x2 c40x40.ppm > "$OUT/jpeg_b421_40x40.jpg"
cjpeg -quality 95 -sample 2x2 c17x9.ppm > "$OUT/jpeg_b420_17x9.jpg"
cjpeg -quality 95 -sample 2x2 c7x5.ppm > "$OUT/jpeg_b420_7x5.jpg"
cjpeg -quality 95 -sample 1x1 c1x1.ppm > "$OUT/jpeg_b444_1x1.jpg"
cjpeg -quality 95 -sample 2x2 c1x1.ppm > "$OUT/jpeg_b420_1x1.jpg"
cjpeg -quality 30 -optimize -sample 2x2 c64x48.ppm > "$OUT/jpeg_b420opt_64x48.jpg"
cjpeg -quality 100 -sample 1x1 c17x9.ppm > "$OUT/jpeg_b444q100_17x9.jpg"

# Grayscale.
cjpeg -quality 85 -grayscale g33x31.pgm > "$OUT/jpeg_gray_33x31.jpg"
cjpeg -quality 85 -grayscale g7x5.pgm > "$OUT/jpeg_gray_7x5.jpg"
cjpeg -quality 85 -grayscale g1x1.pgm > "$OUT/jpeg_gray_1x1.jpg"
# A 3-component file with only luminance meaningful is not grayscale; keep a
# real one-component progressive too.
cjpeg -quality 85 -grayscale -progressive g40x40.pgm > "$OUT/jpeg_pgray_40x40.jpg"

# Progressive.
cjpeg -quality 85 -progressive -sample 2x2 c33x31.ppm > "$OUT/jpeg_p420_33x31.jpg"
cjpeg -quality 85 -progressive -sample 1x1 c33x31.ppm > "$OUT/jpeg_p444_33x31.jpg"
cjpeg -quality 85 -progressive -sample 2x1 c17x9.ppm > "$OUT/jpeg_p422_17x9.jpg"
cjpeg -quality 60 -progressive -sample 2x2 c64x48.ppm > "$OUT/jpeg_p420_64x48.jpg"
cjpeg -quality 95 -progressive -sample 2x2 c7x5.ppm > "$OUT/jpeg_p420_7x5.jpg"

# Restart intervals.
cjpeg -quality 85 -restart 1 -sample 2x2 c64x48.ppm > "$OUT/jpeg_b420rst1_64x48.jpg"
cjpeg -quality 85 -restart 2B -sample 1x1 c33x31.ppm > "$OUT/jpeg_b444rst2b_33x31.jpg"
cjpeg -quality 85 -restart 1B -grayscale g17x9.pgm > "$OUT/jpeg_grayrst1b_17x9.jpg"
cjpeg -quality 85 -progressive -restart 1 -sample 2x2 c64x48.ppm > "$OUT/jpeg_p420rst1_64x48.jpg"
cjpeg -quality 85 -progressive -restart 3B -sample 1x1 c33x31.ppm > "$OUT/jpeg_p444rst3b_33x31.jpg"

# Non-interleaved baseline scans (one scan per component).
printf '0;\n1;\n2;\n' > scans_nonint.txt
cjpeg -quality 85 -sample 2x2 -scans scans_nonint.txt c33x31.ppm > "$OUT/jpeg_b420nonint_33x31.jpg"
cjpeg -quality 85 -sample 1x1 -scans scans_nonint.txt c17x9.ppm > "$OUT/jpeg_b444nonint_17x9.jpg"

# 16-bit quantization tables.
printf '%s\n' "300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300 300" > q16.txt
cjpeg -qtables q16.txt -qslots 0 -sample 1x1 c17x9.ppm > "$OUT/jpeg_q16_17x9.jpg"

# Unsupported: arithmetic coding, CMYK.
cjpeg -quality 85 -arithmetic c17x9.ppm > "$OUT/jpeg_arith_17x9.jpg"
magick c17x9.ppm -colorspace CMYK -quality 85 "$OUT/jpeg_cmyk_17x9.jpg"

# macOS ImageIO (EXIF/TIFF APP1, other tables).
magick c33x31.ppm c33x31.png
sips -s format jpeg -s formatOptions 70 c33x31.png --out "$OUT/jpeg_sips_33x31.jpg" > /dev/null

ls -l "$OUT"
