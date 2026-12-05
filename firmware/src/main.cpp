// Score67 LED panel: Wi-Fi → register at score67.de → live feed over WSS →
// the scoreboard (render.cpp). Buttons: DOWN short = show the connection
// code for 10 s during a game; UP held 5 s = Wi-Fi setup hotspot; UP + DOWN
// held 10 s = factory reset (new display, new code).
// Arcade: a Bluetooth pad (BLE Joystick Pro, or /static/breakout.html) opens
// the game menu; its "SCORE67" entry shows the scoreboard again with the pad
// still connected, and any pad button brings the menu back.
// Serial (115200): ? status, c code, w portal, r factory reset, games / board (arcade menu / scoreboard), panel32/panel64/panel128/panel2x2 (4 x 64x32)/panel2x2-64 (4 x 64x64),
// tiles TL,TR,BL,BR (2x2 chain order, * = upside down), power <mA per panel> (2x2 only, 0 = off), depth <1..6>, fps, t1..t9 (t0 off; t9 = chain order).
#include <Arduino.h>
#include <Adafruit_Protomatter.h>
#include <Preferences.h>
#include <esp_ota_ops.h>
#include "config.h"
#include "feed.h"
#include "net.h"
#include "intro.h"
#include "ble_test.h"
#include "breakout.h"
#include "shooter.h"
#include "render.h"
#include "tables.h"
#include "logos_big.h"

uint8_t rgbPins[] = {PIN_R1, PIN_G1, PIN_B1, PIN_R2, PIN_G2, PIN_B2};
uint8_t addrPins[] = {PIN_A, PIN_B, PIN_C, PIN_D, PIN_E};
int panelWidth = PANEL_W, panelHeight = PANEL_H;
Adafruit_Protomatter *panel = nullptr;

// Four panels (64x32 or 64x64) chained OUT -> IN and hung as a 2x2 square. The
// driver sees one 256-wide chain; everything else draws on a 128x64 or 128x128 screen. The tile spec
// names where each chained panel hangs, in chain order: TL, TR, BL, BR, with
// "*" for a panel mounted upside down, e.g. "TL,TR,BL,BR" or "TL,TR,BR*,BL*".
constexpr const char *DEFAULT_TILES = "TL,TR,BL,BR";
struct QuadMatrix : Adafruit_Protomatter {
  int8_t chainAt[2][2] = {{0, 1}, {2, 3}};
  bool flipAt[2][2] = {};
  bool raw = false;
  const int tileH;
  // Colour depth (bit planes): fewer planes = faster refresh. A 256x64 chain
  // refreshes at 77 Hz with 4 planes (visible flicker), 152 Hz with 3 and
  // 203 Hz with 2 (no flicker, verified 2026-11-30 on 4 x 64x64).
  explicit QuadMatrix(int tileHeight, int depth)
      : Adafruit_Protomatter(256, depth, 1, rgbPins, tileHeight == 64 ? 5 : 4, addrPins, PIN_CLK, PIN_LAT, PIN_OE, true),
        tileH(tileHeight) { logical(); }
  void logical() { raw = false; _width = 128; _height = 2 * tileH; }
  void physical() { raw = true; _width = 256; _height = tileH; }
  // Returns false (and keeps the old mapping) unless all four tiles appear once.
  bool parse(const char *spec) {
    int8_t at[2][2] = {{-1, -1}, {-1, -1}};
    bool flip[2][2] = {};
    int index = 0;
    for (const char *p = spec; *p && index < 4;) {
      while (*p == ' ' || *p == ',') p++;
      if (!p[0] || !p[1]) return false;
      int ty = p[0] == 'T' ? 0 : p[0] == 'B' ? 1 : -1, tx = p[1] == 'L' ? 0 : p[1] == 'R' ? 1 : -1;
      if (ty < 0 || tx < 0 || at[ty][tx] >= 0) return false;
      at[ty][tx] = index++;
      p += 2;
      if (*p == '*') { flip[ty][tx] = true; p++; }
      while (*p == ' ') p++;
      if (*p && *p != ',') return false;
    }
    if (index != 4) return false;
    memcpy(chainAt, at, sizeof at);
    memcpy(flipAt, flip, sizeof flip);
    return true;
  }
  void drawPixel(int16_t x, int16_t y, uint16_t color) override {
    if (raw) { Adafruit_Protomatter::drawPixel(x, y, color); return; }
    if (x < 0 || y < 0 || x >= 128 || y >= 2 * tileH) return;
    int tx = x >> 6, ty = y / tileH, lx = x & 63, ly = y % tileH;
    if (flipAt[ty][tx]) { lx = 63 - lx; ly = tileH - 1 - ly; }
    getBuffer()[ly * 256 + chainAt[ty][tx] * 64 + lx] = color;
  }
  // Power limit: a 64x64 panel draws about 4 A at full white, but small
  // supplies share 4 A between two panels. Before each frame goes out the
  // current of every panel is estimated and, if one is over its budget, the
  // whole frame is dimmed evenly. 0 = no limit.
  int limitMilliAmps = 1500;
  void limitPower() {
    if (limitMilliAmps <= 0) return;
    const int pixels = 64 * tileH;
    // Estimated full white = 4000 mA for a 64x64 panel (2000 for 64x32), split over 3 channels.
    const float perUnit = (tileH == 64 ? 4000.0f : 2000.0f) / (pixels * 3.0f);
    uint16_t *buf = getBuffer();
    float worst = 0;
    for (int panelIndex = 0; panelIndex < 4; panelIndex++) {
      float sum = 0;
      for (int y = 0; y < tileH; y++) {
        const uint16_t *row = buf + y * 256 + panelIndex * 64;
        for (int x = 0; x < 64; x++) {
          uint16_t c = row[x];
          sum += (c >> 11) / 31.0f + ((c >> 5) & 63) / 63.0f + (c & 31) / 31.0f;
        }
      }
      if (sum * perUnit > worst) worst = sum * perUnit;
    }
    if (worst <= limitMilliAmps) return;
    const uint32_t scale = (uint32_t)(256.0f * limitMilliAmps / worst);
    for (int i = 0; i < 256 * tileH; i++) {
      uint16_t c = buf[i];
      if (!c) continue;
      buf[i] = ((((c >> 11) * scale) >> 8) << 11) | (((((c >> 5) & 63) * scale) >> 8) << 5) | (((c & 31) * scale) >> 8);
    }
  }
  void drawFastHLine(int16_t x, int16_t y, int16_t w, uint16_t color) override {
    if (raw) { Adafruit_Protomatter::drawFastHLine(x, y, w, color); return; }
    for (int i = 0; i < w; i++) drawPixel(x + i, y, color);
  }
  void drawFastVLine(int16_t x, int16_t y, int16_t h, uint16_t color) override {
    if (raw) { Adafruit_Protomatter::drawFastVLine(x, y, h, color); return; }
    for (int i = 0; i < h; i++) drawPixel(x, y + i, color);
  }
};
QuadMatrix *quad = nullptr;

// Every frame goes out through here so the 2x2 power limit always applies.
void present() {
  if (quad) quad->limitPower();
  panel->show();
}

// Draws into the Protomatter canvas; the feed's brightness scales every colour.
// scale 2 = a 2x2 board of 64x64 panels: every screen is designed for 64x64
// (panelWidth/panelHeight) and drawn at double size on the 128x128 pixels.
struct PanelCanvas : Canvas {
  int brightness = 60;
  int scale = 1;
  int width() const override { return panelWidth; }
  int height() const override { return panelHeight; }
  void set(int x, int y, uint32_t rgb) override {
    uint8_t r = (rgb >> 16) * brightness / 100, g = ((rgb >> 8) & 255) * brightness / 100, b = (rgb & 255) * brightness / 100;
    if (scale == 1) { panel->drawPixel(x, y, panel->color565(r, g, b)); return; }
    panel->fillRect(x * scale, y * scale, scale, scale, panel->color565(r, g, b));
  }
} canvas;

Breakout breakout;
Shooter shooter;
enum class ArcadeScreen { MENU, GAME };
ArcadeScreen arcadeScreen = ArcadeScreen::MENU;
int arcadeSelection = 0;
int arcadeGame = 0;
// "SCORE67" in the arcade menu: the scoreboard comes back, the pads stay
// connected, and any pad button (or Back) opens the game menu again.
bool arcadeParked = false;
uint32_t arcadeHintUntil = 0;
Feed feed;
uint32_t received = 0;        // millis() when the current feed arrived (clock, scrolling)
uint32_t showCodeUntil = 0;   // DOWN pressed during a game: the code instead of the score
uint32_t bothSince = 0;
int testPattern = 0;          // serial t1..t8: panel test instead of the feed (t0 = back)
bool otaTrial = false;

// The release that was just tried did not start: remember it, so the server's
// offer of the same version is skipped (net.cpp checkUpdate) instead of looping.
void otaReject(Preferences &p) {
  String version = p.getString("version", "");
  if (!version.length()) return;
  Preferences bad;
  if (bad.begin("s67-ota-bad", false)) { bad.putString("version", version); bad.end(); }
  Serial.printf("[ota] %s rolled back, not offered again\n", version.c_str());
}

void otaBootCheck() {
  Preferences p;
  if (!p.begin("s67-ota", false)) return;
  uint32_t target = p.getUInt("target", 0), previous = p.getUInt("previous", 0);
  const esp_partition_t *running = esp_ota_get_running_partition();
  if (target && running && running->address == target) {
    unsigned boots = p.getUInt("boots", 0) + 1;
    p.putUInt("boots", boots);
    if (boots >= 3) {
      const esp_partition_t *old = nullptr;
      esp_partition_iterator_t it = esp_partition_find(ESP_PARTITION_TYPE_APP, ESP_PARTITION_SUBTYPE_ANY, nullptr);
      while (it) { const esp_partition_t *candidate = esp_partition_get(it); if (candidate->address == previous) { old = candidate; esp_partition_iterator_release(it); break; } it = esp_partition_next(it); }
      if (old && esp_ota_set_boot_partition(old) == ESP_OK) { otaReject(p); p.clear(); p.end(); ESP.restart(); }
    }
    otaTrial = true;
  } else if (target) {
    // Installed, but the old image is running (the bootloader rolled back).
    otaReject(p);
    p.clear();
  }
  p.end();
}

// Full-brightness test patterns to tell panel faults from controller faults:
// a pixel dark in t1-t4 is a dead LED (or channel), lit in t5 is stuck on.
void drawTest(uint32_t now) {
  static const uint16_t solid[] = {0xffff, 0xf800, 0x07e0, 0x001f, 0x0000};
  if (testPattern <= 5) { panel->fillScreen(solid[testPattern - 1]); return; }
  if (testPattern == 6) {   // checkerboard, swaps every second
    int phase = (now / 1000) & 1;
    for (int y = 0; y < panel->height(); y++)
      for (int x = 0; x < panel->width(); x++) panel->drawPixel(x, y, ((x + y + phase) & 1) ? 0xffff : 0);
    return;
  }
  if (testPattern == 7) {   // one white pixel walking row by row, position on serial
    static int i = -1;
    static uint32_t last = 0;
    if (now - last >= 150) { i = (i + 1) % (panel->width() * panel->height()); last = now; Serial.printf("[test] x %d y %d\n", i % panel->width(), i / panel->width()); }
    panel->drawPixel(i % panel->width(), i / panel->width(), 0xffff);
    return;
  }
  if (testPattern == 9) {   // t9: chain order — each chained panel shows its number, white square top left
    static const uint16_t colors[] = {0xf800, 0x07e0, 0x001f, 0xffe0};
    if (quad) quad->physical();
    int chained = quad ? 4 : 1;
    for (int i = 0; i < chained; i++) {
      const int h = quad ? quad->tileH : panel->height();
      panel->drawRect(i * 64, 0, 64, h, colors[i]);
      panel->fillRect(i * 64 + 2, 2, 6, 6, 0xffff);
      panel->setTextSize(3);
      panel->setTextColor(colors[i]);
      panel->setCursor(i * 64 + 24, h / 2 - 11);
      panel->print(i + 1);
    }
    if (quad) quad->logical();
    return;
  }
  // t8: grid lines every 8 pixels, labelled corners
  for (int x = 0; x < panel->width(); x += 8) panel->drawFastVLine(x, 0, panel->height(), 0x07e0);
  for (int y = 0; y < panel->height(); y += 8) panel->drawFastHLine(0, y, panel->width(), 0x07e0);
  panel->drawFastVLine(panel->width() - 1, 0, panel->height(), 0x07e0);
  panel->drawFastHLine(0, panel->height() - 1, panel->width(), 0x07e0);
  panel->drawPixel(0, 0, 0xf800);
  panel->drawPixel(panel->width() - 1, panel->height() - 1, 0x001f);
}

void onFeed(const Feed &f) {
  bool first = !feed.valid;
  feed = f;
  received = millis();
  if (otaTrial) { Preferences p; if (p.begin("s67-ota", false)) { p.clear(); p.end(); otaTrial = false; } }
  if (first || f.identify) Serial.printf("[feed] mode %s seq %lld\n", f.mode, (long long)f.seq);
}

// 3x5 text centred on a row (status screens).
void centred(const char *s, int y, uint32_t color, uint32_t now = 0) {
  int n = strlen(s), w = n ? n * 4 - 1 : 0;
  int x = w > panelWidth ? panelWidth - (now / 80) % (w + panelWidth) : (panelWidth - w) / 2;
  for (const char *p = s; *p; p++, x += 4) {
    char ch = *p >= 'a' && *p <= 'z' ? *p - 32 : *p;
    const uint8_t *g = FONT_SMALL[(ch >= 32 && ch <= 90) ? ch - 32 : 0];
    for (int row = 0; row < 5; row++)
      for (int col = 0; col < 3; col++)
        if (g[row] & (4 >> col)) canvas.set(x + col, y + row, color);
  }
}

void statusScreen(const NetStatus &st, uint32_t now) {
  centred("SCORE67", 3, COLOR_DIM);
  char dots[4] = "";
  for (int i = 0; i < (int)((now / 500) % 4); i++) strcat(dots, ".");
  char line[20];
  if (st.state == NetState::PORTAL) {
    // Setup: connect the phone to this hotspot; the page opens by itself.
    centred(st.wifiFailed ? "WLAN FEHLER" : "HOTSPOT", 10, st.wifiFailed ? COLOR_RED : COLOR_TEXT);
    centred(st.apName, 18, COLOR_DIM);
    char pass[16];
    snprintf(pass, sizeof pass, "PW %s", st.apPass);
    centred(pass, 26, COLOR_SCORE);
  } else if (st.state == NetState::WIFI_CONNECTING) {
    snprintf(line, sizeof line, "WLAN%s", dots);
    centred(line, 13, COLOR_TEXT);
    char ssid[16];
    snprintf(ssid, sizeof ssid, "%.15s", st.ssid[0] ? st.ssid : "(KEIN WLAN)");
    centred(ssid, 23, COLOR_DIM);
  } else {
    snprintf(line, sizeof line, "VERBINDE%s", dots);
    centred(line, 13, COLOR_TEXT);
    centred(st.state == NetState::REGISTERING ? "ANMELDUNG" : "SERVER", 23, COLOR_DIM);
  }
}

void codeScreen() {
  Feed pairing = feed;
  strcpy(pairing.mode, "pairing");
  renderFeed(canvas, pairing, 0);
}

// 2x2 board of 64x64 panels: club logos at the board's own 120x120 instead of
// the 60x60 bitmap doubled (its thin anti-aliased lines vanish at depth 2).
bool drawBigLogo(bool bram) {
  if (canvas.scale != 2) return false;
  const uint8_t *bits = bram ? BRAMFELDER_BIG : POLONIA_BIG;
  const uint32_t rgb = bram ? BRAMFELDER_BIG_COLOR : POLONIA_BIG_COLOR;
  const int b = canvas.brightness;
  const uint16_t color = panel->color565((rgb >> 16) * b / 100, ((rgb >> 8) & 255) * b / 100, (rgb & 255) * b / 100);
  const int offset = (128 - LOGO_BIG) / 2, rowBytes = LOGO_BIG / 8;
  for (int y = 0; y < LOGO_BIG; y++)
    for (int x = 0; x < LOGO_BIG; x++)
      if (bits[y * rowBytes + x / 8] & (0x80 >> (x % 8))) panel->drawPixel(offset + x, offset + y, color);
  return true;
}

// A logo message from the app's LED tab, while it lasts.
bool bigLogoMessage(long sinceMs) {
  if (!feed.valid || strcmp(feed.mode, "game") || !feed.msg.present || sinceMs >= feed.msg.ms) return false;
  const bool bram = !strcmp(feed.msg.kind, "bram");
  if (!bram && strcmp(feed.msg.kind, "polonia")) return false;
  return drawBigLogo(bram);
}

void logoScreen() {
  if (!drawBigLogo(false)) renderPolonia(canvas);
}

void buttons(uint32_t now) {
  static bool downWas = false, upWas = false, upUsed = false;
  static uint32_t downSince = 0, upSince = 0;
  bool up = digitalRead(PIN_BUTTON_UP) == LOW, down = digitalRead(PIN_BUTTON_DOWN) == LOW;
  // UP held 5 s: Wi-Fi setup hotspot (a short DOWN press in the portal leaves it again).
  if (up && !upWas) { upSince = now; upUsed = false; }
  if (up && !upUsed && now - upSince > 5000 && !down) { upUsed = true; net.startPortal(); feed = Feed(); }
  upWas = up;
  if (up && down) {
    if (!bothSince) bothSince = now;
    if (now - bothSince > 10000) {
      Serial.println("[btn] factory reset");
      net.forgetDevice();
      feed = Feed();
      bothSince = now + 60000;   // once
    }
    return;
  }
  bothSince = 0;
  if (down && !downWas) downSince = now;
  if (!down && downWas && now - downSince < 1000) {
    if (net.status().state == NetState::PORTAL && net.status().networks) net.stopPortal();
    else if (feed.code[0]) showCodeUntil = now + 10000;
  }
  downWas = down;
}

void setup() {
  Serial.begin(115200);
  otaBootCheck();
  pinMode(PIN_BUTTON_UP, INPUT_PULLUP);
  pinMode(PIN_BUTTON_DOWN, INPUT_PULLUP);
  Preferences displayPrefs;
  if (displayPrefs.begin("s67-display", true)) {
    int savedHeight = displayPrefs.getInt("height", PANEL_H);
    int savedWidth = displayPrefs.getInt("width", PANEL_W);
    if ((savedWidth == 64 && (savedHeight == 32 || savedHeight == 64)) || (savedWidth == 128 && savedHeight == 64)) panelWidth = savedWidth;
    if (savedHeight == 32 || savedHeight == 64) panelHeight = savedHeight;
    if (displayPrefs.getBool("quad", false)) {
      const int tileHeight = savedHeight == 128 ? 64 : 32;
      panelWidth = 128; panelHeight = 2 * tileHeight;
      int depth = displayPrefs.getInt("depth", tileHeight == 64 ? 2 : 4);
      if (depth < 1 || depth > 6) depth = 3;
      quad = new QuadMatrix(tileHeight, depth);
      String tiles = displayPrefs.getString("tiles", DEFAULT_TILES);
      if (!quad->parse(tiles.c_str())) quad->parse(DEFAULT_TILES);
      quad->limitMilliAmps = displayPrefs.getInt("power_ma", 1500);
      if (tileHeight == 64) { panelWidth = 64; panelHeight = 64; canvas.scale = 2; }
    }
    displayPrefs.end();
  }
  if (quad) panel = quad;
  else panel = new Adafruit_Protomatter(panelWidth, panelHeight == 64 ? 4 : 6, 1, rgbPins, panelHeight == 64 ? 5 : 4,
                                        addrPins, PIN_CLK, PIN_LAT, PIN_OE, true);
  ProtomatterStatus status = panel->begin();
  // Past the bootloader's double-tap window; the panel shows the version meanwhile.
  centred("SCORE67", 9, COLOR_SCORE);
  centred("V" FW_VERSION, 18, COLOR_DIM);
  present();
  for (int i = 0; i < 4; i++) { Serial.printf("score67 boot %d\n", i); delay(500); }
  Serial.printf("score67 panel fw %s, protomatter status %d (0 = ok), server %s:%d tls %d\n",
                FW_VERSION, (int)status, SCORE67_HOST, SCORE67_PORT, SCORE67_TLS);
  Intro::begin();
  net.onFeed = onFeed;
  net.begin();
  BleTest::start();
}

void loop() {
  uint32_t now = millis();
  net.loop();
  if (otaTrial && millis() > 120000) ESP.restart();
  BleTest::loop(now);
  buttons(now);
  static String line;
  while (Serial.available()) {
    char ch = Serial.read();
    if (ch == '\n' || ch == '\r') {
      const NetStatus &st = net.status();
      if (line == "?") Serial.printf("state %d wifi %s rssi %d id %s token %d feed %s code %s hotspot %s/%s heap %u\n", (int)st.state, st.ssid, st.rssi,
                                     st.displayId, st.haveToken, feed.valid ? feed.mode : "-", feed.code, st.apName, st.apPass, ESP.getFreeHeap());
      else if (line == "c") showCodeUntil = now + 10000;
      else if (line == "fps") {   // panel refresh rate (below ~200 Hz cameras and eyes see flicker)
        panel->getFrameCount();
        delay(1000);
        Serial.printf("[panel] refresh %u Hz\n", (unsigned)panel->getFrameCount());
      }
      else if (line == "ble" || line == "breakout") { breakout.reset(panelWidth, panelHeight, now); BleTest::start(); }
      else if (line == "ble0" && BleTest::active()) BleTest::stop();
      else if (line == "games") { arcadeParked = false; arcadeScreen = ArcadeScreen::MENU; }   // pads connected: game menu
      else if (line == "board") arcadeParked = true;                                         // pads connected: scoreboard
      else if (line == "w") { net.startPortal(); feed = Feed(); }
      else if (line.startsWith("depth ")) {
        // depth <1..6>: colour bit planes on the 2x2 board, applied after a restart
        int depth = line.substring(6).toInt();
        Preferences displayPrefs;
        if (depth < 1 || depth > 6) Serial.println("[panel] depth 1..6");
        else if (displayPrefs.begin("s67-display", false)) {
          displayPrefs.putInt("depth", depth); displayPrefs.end();
          Serial.printf("[panel] depth %d saved; restarting\n", depth);
          Serial.flush(); delay(300); ESP.restart();
        }
      }
      else if (line.startsWith("power ")) {
        // power <mA per panel>, e.g. power 1500; power 0 = no limit
        int mA = line.substring(6).toInt();
        if (!quad) Serial.println("[panel] power needs panel2x2 or panel2x2-64 first");
        else if (mA < 0 || mA > 8000) Serial.println("[panel] power 0..8000 (mA per panel, 0 = no limit)");
        else {
          quad->limitMilliAmps = mA;
          Preferences displayPrefs;
          if (displayPrefs.begin("s67-display", false)) { displayPrefs.putInt("power_ma", mA); displayPrefs.end(); }
          Serial.printf("[panel] power limit %d mA per panel saved\n", mA);
        }
      }
      else if (line.startsWith("tiles ")) {
        String spec = line.substring(6); spec.trim(); spec.toUpperCase();
        if (!quad) Serial.println("[panel] tiles needs panel2x2 first");
        else if (!quad->parse(spec.c_str())) Serial.println("[panel] Invalid tiles, e.g. tiles TL,TR,BL,BR (chain order, * = upside down)");
        else {
          Preferences displayPrefs;
          if (displayPrefs.begin("s67-display", false)) { displayPrefs.putString("tiles", spec); displayPrefs.end(); }
          Serial.printf("[panel] tiles %s saved\n", spec.c_str());
        }
      }
      else if (line == "panel64" || line == "panel32" || line == "panel128" || line == "panel2x2" || line == "panel2x2-64") {
        const bool quadMode = line.startsWith("panel2x2");
        const int width = line == "panel128" || quadMode ? 128 : 64;
        const int height = line == "panel32" ? 32 : line == "panel2x2-64" ? 128 : 64;
        Preferences displayPrefs;
        if (!displayPrefs.begin("s67-display", false)) {
          Serial.println("[panel] Could not open settings");
        } else {
          bool ok = displayPrefs.putInt("width", width) && displayPrefs.putInt("height", height) && displayPrefs.putBool("quad", quadMode);
          displayPrefs.end();
          if (ok) {
            Serial.printf("[panel] Saved %dx%d; restarting\n", width, height);
            Serial.flush(); delay(300); ESP.restart();
          } else Serial.println("[panel] Could not save settings");
        }
      }
      else if (line.startsWith("admin ")) {
        if (Intro::setPassword(line.substring(6))) Serial.println("[admin] Password saved");
        else Serial.println("[admin] Password must be 8 to 80 characters");
      }
      else if (line == "r") { net.forgetDevice(); feed = Feed(); }
      else if (line.length() == 2 && line[0] == 't' && line[1] >= '0' && line[1] <= '9') {
        testPattern = line[1] - '0';
        Serial.printf("[test] pattern %d\n", testPattern);
      }
      line = "";
    } else line += ch;
  }
  // 10 frames per second: tenths of a second, scrolling, blinking, dots.
  static uint32_t last = 0;
  if (now - last < (BleTest::active() ? 30u : 100u)) { delay(2); return; }
  last = now;
  const NetStatus &st = net.status();
  if (feed.valid && !strcmp(feed.mode, "idle") && !BleTest::connected()) net.checkUpdate(feed.firmware);
  canvas.brightness = feed.valid ? feed.brightness : 60;
  panel->fillScreen(0);
  if (testPattern) { drawTest(now); present(); return; }
  static bool gameWasConnected = false;
  bool gameConnected = BleTest::connected();
  // While a game is running (kick-off to final whistle) the scoreboard stays:
  // anyone near the panel can connect a pad or phone over BLE, and it must not
  // take the score off the screen. Before kick-off and after the end the pads work.
  const bool liveGame = feed.valid && !strcmp(feed.mode, "game") && strcmp(feed.phase, "pre_game") &&
                        strcmp(feed.phase, "finished") && strcmp(feed.phase, "no_match");
  if (gameConnected && !gameWasConnected) { arcadeScreen = ArcadeScreen::MENU; arcadeSelection = 0; arcadeParked = liveGame; }
  gameWasConnected = gameConnected;
  if (liveGame && gameConnected && !arcadeParked) { arcadeParked = true; arcadeHintUntil = 0; }
  if (gameConnected && arcadeParked) {
    // Scoreboard on, pads still connected: any pad button opens the games again (not during a game).
    char command = BleTest::takeCommand();
    if (command && !liveGame) { arcadeParked = false; arcadeScreen = ArcadeScreen::MENU; arcadeSelection = 0; arcadeHintUntil = 0; }
  }
  if (gameConnected && !arcadeParked) {
    char command = BleTest::takeCommand();
    if (arcadeScreen == ArcadeScreen::MENU) {
      if (command == 'A') arcadeSelection = (arcadeSelection + 2) % 3;
      if (command == 'C') arcadeSelection = (arcadeSelection + 1) % 3;
      if (command == 'E') {
        if (arcadeSelection == 2) {
          // Back to the scoreboard; a short hint says how to get the games back.
          arcadeParked = true; arcadeHintUntil = now + 4000;
        } else {
          arcadeGame = arcadeSelection;
          if (arcadeGame == 0) breakout.reset(panelWidth, panelHeight, now);
          else shooter.reset(panelWidth, panelHeight, now);
          arcadeScreen = ArcadeScreen::GAME;
        }
      }
      if (!arcadeParked && arcadeScreen == ArcadeScreen::MENU) {
        int top = (panelHeight - 32) / 2;   // the four lines in the middle of a 64-high board
        char countLine[24]; snprintf(countLine, sizeof countLine, "PADS %d P1", BleTest::controllers());
        centred(countLine, top + 1, COLOR_DIM);
        centred(arcadeSelection == 0 ? "> BREAKOUT" : "  BREAKOUT", top + 9, COLOR_TEXT);
        centred(arcadeSelection == 1 ? "> SHOOTER" : "  SHOOTER", top + 17, COLOR_TEXT);
        centred(arcadeSelection == 2 ? "> SCORE67" : "  SCORE67", top + 25, COLOR_TEXT);
        present(); return;
      }
    } else if (command == 'F') { arcadeScreen = ArcadeScreen::MENU; present(); return; }
    if (!arcadeParked) {
      if (arcadeGame == 0) {
        breakout.update(now, BleTest::position(), true); breakout.draw(canvas);
        if (!breakout.remaining()) centred("YOU WIN", panelHeight / 2, COLOR_TEXT);
        else if (!breakout.lives()) centred("GAME OVER", panelHeight / 2, COLOR_TEXT);
      } else {
        shooter.update(now, BleTest::position(), command == 'E' || command == 'e'); shooter.draw(canvas);
        if (!shooter.remaining()) centred("YOU WIN", panelHeight / 2, COLOR_TEXT);
        else if (!shooter.lives()) centred("GAME OVER", panelHeight / 2, COLOR_TEXT);
      }
      present(); return;
    }
  }
  if (gameConnected && now < arcadeHintUntil) {
    centred("ANY PAD", panelHeight / 2 - 9, COLOR_DIM);
    centred("BUTTON =", panelHeight / 2 - 1, COLOR_DIM);
    centred("GAMES", panelHeight / 2 + 7, COLOR_TEXT);
    present(); return;
  }
  if (st.state == NetState::PORTAL) {
    // Hotspot name and its password: the phone joins with what the panel shows.
    char pass[16];
    snprintf(pass, sizeof pass, "PW %s", st.apPass);
    const bool tall = panelHeight > 32;
    centred(Intro::text(), tall ? 15 : 1, Intro::color(), now);
    centred(st.wifiFailed ? "WLAN FEHLER" : "CONNECT WIFI", tall ? 30 : 9, st.wifiFailed ? COLOR_RED : COLOR_TEXT);
    centred(st.apName, tall ? 40 : 17, COLOR_DIM);
    centred(pass, tall ? 50 : 25, COLOR_SCORE);
  }
  else if (!feed.valid) statusScreen(st, now);
  else if (now < showCodeUntil) codeScreen();
  else if (strcmp(feed.mode, "game")) {
    // Alternate the welcome with the current server-issued takeover code.
    if (st.state == NetState::ONLINE && feed.code[0] && (now / 10000) % 2) codeScreen();
    else if ((now / 5000) % 2) logoScreen();
    else {
      centred(Intro::text(), panelHeight > 32 ? 22 : 8, Intro::color(), now);
      centred(st.state == NetState::ONLINE ? "SCORE67 ONLINE" : "SCORE67 OFFLINE", panelHeight > 32 ? 42 : 22, COLOR_DIM);
    }
  }
  else {
    // A game stays on screen when the connection drops (red dot below). The
    // clock stops at the moment the feed stopped: the scorer may have stopped
    // it, and a clock running on without the server would show a wrong time.
    static uint32_t offlineSince = 0;
    if (st.state == NetState::ONLINE) offlineSince = 0;
    else if (!offlineSince) offlineSince = now;
    const uint32_t shown = offlineSince ? offlineSince : now;
    const long since = shown > received ? (long)(shown - received) : 0;
    if (!bigLogoMessage(since)) renderFeed(canvas, feed, since);
  }
  // Red dot top right while the server connection is down (the last state stays).
  if (feed.valid && st.state != NetState::ONLINE) canvas.set(panelWidth - 1, 0, COLOR_RED);
  present();
}
