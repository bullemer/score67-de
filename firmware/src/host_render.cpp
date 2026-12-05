// Host-side check (platform native): renders a feed JSON file like the panel
// would and prints the pixels as JSON, for tools/compare.mjs to diff against
// the browser preview. Usage: host_render <feed.json> <sinceMs> [width height]
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "feed.h"
#include "render.h"
#include "tables.h"

// Up to 128 x 64 (tables on larger panels); 64 x 32 by default.
struct Buffer : Canvas {
  int w, h;
  uint32_t px[128 * 64];
  bool lit[128 * 64];
  Buffer(int width, int height) : w(width), h(height) { memset(lit, 0, sizeof lit); }
  int width() const override { return w; }
  int height() const override { return h; }
  void set(int x, int y, uint32_t rgb) override {
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    px[y * w + x] = rgb;
    lit[y * w + x] = true;
  }
};

int main(int argc, char **argv) {
  if (argc < 3) { fprintf(stderr, "usage: host_render feed.json sinceMs [width height]\n"); return 2; }
  FILE *f = fopen(argv[1], "rb");
  if (!f) { perror(argv[1]); return 2; }
  static char json[16384];
  size_t n = fread(json, 1, sizeof json - 1, f);
  json[n] = 0;
  fclose(f);
  Feed feed;
  if (!parseFeed(json, feed)) { fprintf(stderr, "bad json\n"); return 1; }
  int width = argc >= 5 ? atoi(argv[3]) : LED_W, height = argc >= 5 ? atoi(argv[4]) : LED_H;
  if (width < 1 || width > 128 || height < 1 || height > 64) { fprintf(stderr, "size\n"); return 2; }
  static Buffer b(width, height);
  renderFeed(b, feed, atol(argv[2]));
  printf("[");
  for (int i = 0; i < width * height; i++) {
    if (i) printf(",");
    if (b.lit[i]) printf("\"#%06x\"", b.px[i]); else printf("null");
  }
  printf("]\n");
  return 0;
}
