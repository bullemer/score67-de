#pragma once
// The compact display feed (docs/DISPLAY-API.md, backend/score67/display_feed.py)
// as the panel keeps it: one complete state, replaced by every message.
#include <stdint.h>

struct FeedTeam {
  char shortName[8] = "";
  uint32_t color = 0xffffff;
  int score = 0;
  int fouls = -1;        // -1: not shown
  int redCards = 0;
};

struct FeedClock {
  bool visible = false, running = false, down = false;
  long ms = 0;           // value at server_now; the panel counts on locally
};

// A table message (standings, schedule): sizes as the server caps them
// (backend/score67/led_messages.py TABLE_*). Kept outside Feed in one static
// buffer (feedTable()), so copies of Feed stay small on the stack.
constexpr int TABLE_COLS = 8, TABLE_SECTIONS = 6, TABLE_ROWS = 48, TABLE_CELL = 7;

struct FeedTableCol {
  char label[6] = "";
  int w = 1;                // characters
  bool right = false;
  int prio = 0;             // lower = more important (kept on narrow panels)
  uint8_t color = 0;        // index into the table colours (render.cpp)
};

struct FeedTableSection {
  char title[13] = "";
  int first = 0, count = 0; // rows in FeedTable::cells
  int start = 0;            // row to begin with (schedule: the next game)
};

struct FeedTable {
  int colCount = 0, sectionCount = 0, rowCount = 0;
  long pageMs = 5000;
  FeedTableCol cols[TABLE_COLS];
  FeedTableSection sections[TABLE_SECTIONS];
  char cells[TABLE_ROWS][TABLE_COLS][TABLE_CELL + 1];
  uint8_t cellColor[TABLE_ROWS][TABLE_COLS];   // 0 = the column's colour, else colour index + 1
};

// The table of the last parsed feed (valid while that feed's msg.kind is "table").
const FeedTable &feedTable();

struct FeedMessage {
  bool present = false;
  char kind[10] = "text";   // text | periods | lead | table
  char text[64] = "";
  char icon[12] = "";
  char effect[10] = "static";
  uint32_t color = 0xffa31a;
  long ms = 0;              // time left at server_now
  int periodCount = 0;
  int periods[8][2] = {};
  int leadCount = 0;
  int lead[64] = {};
  FeedTeam home, guest;
};

struct FeedFirmware {
  bool present = false;
  char version[20] = "";
  char url[64] = "";
  char sha256[65] = "";
  long size = 0;
};

struct Feed {
  bool valid = false;
  int64_t seq = 0, serverNow = 0;   // milliseconds since 1970: does not fit a 32-bit long
  char mode[10] = "idle";   // pairing | idle | game
  char name[32] = "";
  char code[8] = "";
  char lang[4] = "de";
  int brightness = 60;
  bool identify = false;
  char sport[12] = "";
  char phase[18] = "";
  char period[8] = "";
  char possession[6] = "";
  FeedTeam home, guest;
  FeedClock clock;
  FeedClock shot;        // basketball shot clock (counts down, stops at 0)
  FeedMessage msg;
  FeedFirmware firmware;
};

// Parses one feed message; false (and feed.valid = false) on bad JSON.
bool parseFeed(const char *json, Feed &feed);
