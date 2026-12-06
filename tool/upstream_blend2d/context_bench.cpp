// Throughput of upstream's synchronous rendering context with the static
// (reference) pipeline (BL_CONTEXT_CREATE_FLAG_DISABLE_JIT) for the
// workloads of tool/bench_blend2d_context.dart: render calls per second
// into a 512x512 PRGB32 image. Built by tool/upstream_blend2d/build.sh like
// the dump programs; run from the repository root (the text workload loads
// test/data/fonts/ABeeZee-Regular.ttf).
//
//   context_bench [jit] [threads=N] [size=S]
//
// `jit`: JIT pipelines; `threads=N`: `thread_count` (asynchronous
// rendering); `size=S`: the size of the shapes (32 by default).

#include <blend2d/blend2d.h>

#include <chrono>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>

static double now() {
  return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

struct Lcg {
  uint32_t s;
  explicit Lcg(uint32_t seed) : s(seed) {}
  uint32_t next() { s = s * 1664525u + 1013904223u; return s; }
  double unit() { return double(next() >> 8) / 16777216.0; }
};

static const int W = 512;
static const int H = 512;

enum Shape {
  kFillRectA, kFillRectU, kFillRectRot, kFillRoundRect, kFillTriangle,
  kFillPolygon, kFillCircle, kStrokeRect, kStrokeCircle, kFillText,
  kBlitA, kBlitU, kBlitScaled, kShapeCount
};

static const char* const kShapeNames[] = {
  "FillRectA", "FillRectU", "FillRectRot", "FillRoundRect", "FillTriangle",
  "FillPolygon", "FillCircle", "StrokeRect", "StrokeCircle", "FillText",
  "BlitA", "BlitU", "BlitScaled"
};

enum StyleKind { kSolid, kLinear, kRadial, kPattern, kStyleCount };
static const char* const kStyleNames[] = { "solid", "linear", "radial", "pattern" };

int main(int argc, char** argv) {
  bool jit = false;
  uint32_t threads = 0;
  double size = 32.0;
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "jit") == 0) jit = true;
    if (strncmp(argv[i], "threads=", 8) == 0) threads = uint32_t(atoi(argv[i] + 8));
    if (strncmp(argv[i], "size=", 5) == 0) size = atof(argv[i] + 5);
  }

  BLFontFace face;
  if (face.create_from_file("test/data/fonts/ABeeZee-Regular.ttf") != BL_SUCCESS) {
    fprintf(stderr, "run from the repository root\n");
    return 1;
  }
  BLFont font;
  font.create_from_face(face, 20.0f);

  BLImage sprite(32, 32, BL_FORMAT_PRGB32);
  {
    BLImageData d;
    sprite.make_mutable(&d);
    Lcg r(7);
    for (int y = 0; y < 32; y++)
      for (int x = 0; x < 32; x++)
        static_cast<uint32_t*>(d.pixel_data)[y * (d.stride / 4) + x] = r.next() | 0xFF000000u;
  }

  BLImage img(W, H, BL_FORMAT_PRGB32);
  BLContextCreateInfo cci {};
  cci.flags = jit ? 0u : BL_CONTEXT_CREATE_FLAG_DISABLE_JIT;
  cci.thread_count = threads;

  const int kCount = 20000;

  for (int style = 0; style < kStyleCount; style++) {
    for (int shape = 0; shape < kShapeCount; shape++) {
      bool blit = shape >= kBlitA;
      if (blit && style != kSolid) continue;

      BLContext ctx(img, cci);
      ctx.clear_all();
      ctx.set_stroke_width(2.0);

      BLGradient lin(BLLinearGradientValues(0, 0, W, H));
      lin.add_stop(0.0, BLRgba32(0xFF0000FFu));
      lin.add_stop(0.5, BLRgba32(0x80FF0000u));
      lin.add_stop(1.0, BLRgba32(0xFF00FF00u));
      BLGradient rad(BLRadialGradientValues(W / 2, H / 2, W / 3, H / 3, W / 2));
      rad.add_stop(0.0, BLRgba32(0xFFFFFFFFu));
      rad.add_stop(1.0, BLRgba32(0x80000000u));
      BLPattern pat(sprite, BL_EXTEND_MODE_REPEAT);

      if (style == kLinear) { ctx.set_fill_style(lin); ctx.set_stroke_style(lin); }
      if (style == kRadial) { ctx.set_fill_style(rad); ctx.set_stroke_style(rad); }
      if (style == kPattern) { ctx.set_fill_style(pat); ctx.set_stroke_style(pat); }

      int count = shape == kFillText ? kCount / 10 : kCount;
      Lcg r(1234);
      double t0 = now();
      for (int i = 0; i < count; i++) {
        double x = r.unit() * (W - size);
        double y = r.unit() * (H - size);
        if (style == kSolid) {
          uint32_t c = r.next() | 0x80000000u;
          ctx.set_fill_style(BLRgba32(c));
          ctx.set_stroke_style(BLRgba32(c));
        }
        switch (shape) {
          case kFillRectA: ctx.fill_rect(BLRectI(int(x), int(y), int(size), int(size))); break;
          case kFillRectU: ctx.fill_rect(BLRect(x, y, size, size)); break;
          case kFillRectRot: {
            ctx.save();
            ctx.rotate(0.3, x + size / 2, y + size / 2);
            ctx.fill_rect(BLRect(x, y, size, size));
            ctx.restore();
            break;
          }
          case kFillRoundRect: ctx.fill_round_rect(BLRoundRect(x, y, size, size, 6.0)); break;
          case kFillTriangle: ctx.fill_triangle(x, y + size, x + size / 2, y, x + size, y + size); break;
          case kFillPolygon: {
            BLPoint p[8];
            for (int k = 0; k < 8; k++)
              p[k] = BLPoint(x + r.unit() * size, y + r.unit() * size);
            ctx.fill_polygon(p, 8);
            break;
          }
          case kFillCircle: ctx.fill_circle(x + size / 2, y + size / 2, size / 2); break;
          case kStrokeRect: ctx.stroke_rect(BLRect(x, y, size, size)); break;
          case kStrokeCircle: ctx.stroke_circle(x + size / 2, y + size / 2, size / 2); break;
          case kFillText: ctx.fill_utf8_text(BLPoint(x, y + size), font, "Hello World!"); break;
          case kBlitA: ctx.blit_image(BLPointI(int(x), int(y)), sprite); break;
          case kBlitU: ctx.blit_image(BLPoint(x, y), sprite); break;
          case kBlitScaled: ctx.blit_image(BLRect(x, y, size * 1.5, size * 1.5), sprite); break;
        }
      }
      ctx.end();
      double t = now() - t0;
      printf("%-14s %-8s %10.0f ops/s\n", kShapeNames[shape], kStyleNames[style], count / t);
    }
  }
  return 0;
}
