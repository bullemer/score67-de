#pragma once
// Wi-Fi, registration at score67 and the live feed over WebSocket.
#include <stdint.h>
#include "feed.h"

enum class NetState { WIFI_CONNECTING, REGISTERING, CONNECTING, ONLINE, OFFLINE, PORTAL };

constexpr int WIFI_SLOTS = 3;   // networks the panel remembers (club Wi-Fi, phone hotspot, ...)

struct NetStatus {
  NetState state = NetState::WIFI_CONNECTING;
  char ssid[33] = "";          // the network being tried or in use
  int rssi = 0;
  char apName[20] = "";        // setup hotspot (PORTAL)
  char apIp[16] = "";
  char apPass[9] = "";         // setup hotspot password (8 digits, shown on the panel)
  int networks = 0;            // stored networks
  char displayId[16] = "";
  bool haveToken = false;
  uint32_t lastMessageAt = 0;   // millis() of the last feed message
  uint32_t connectedAt = 0;
  int failures = 0;             // socket failures in a row
  bool wifiFailed = false;      // the hotspot opened because no stored network worked
};

// Result of the last attempt per stored network (shown on the setup page).
enum class WifiResult : uint8_t { NONE, OK, WRONG_PASSWORD, NOT_FOUND, NO_ANSWER };

class Net {
 public:
  // Called when a feed message arrived (already parsed).
  void (*onFeed)(const Feed &) = nullptr;
  void begin();
  void loop();
  const NetStatus &status() const { return st; }
  // Status line to the server ({"fw", "rssi", "uptime", "panel"}), also sent every 30 s.
  void sendStatus();
  void checkUpdate(const FeedFirmware &offer);
  // Forgets the device key: the panel becomes a new, unclaimed display (factory reset).
  void forgetDevice();
  // Opens the setup hotspot with the captive portal (UP held 5 s, no network
  // known, or none of the stored networks worked since boot / the last save).
  void startPortal();
  // Leaves the hotspot and connects; preferSlot is tried first (just saved).
  void stopPortal(int preferSlot = -2);
  WifiResult result(int slot) const { return slot >= -1 && slot < WIFI_SLOTS ? results[slot + 1] : WifiResult::NONE; }

 private:
  NetStatus st;
  uint32_t nextAttempt = 0, lastStatus = 0;
  int backoff = 1;
  int slot = -1;               // network being tried: 0..WIFI_SLOTS-1, -1 = development fallback
  uint32_t attemptSince = 0, portalIdle = 0, tryingSince = 0;
  bool connecting = false;
  bool everConnected = false;  // a stored network worked since boot / the last save
  int preferSlot = -2;         // network to try first (just saved in the portal)
  int justSaved = -2;          // that network until it worked: a wrong password reopens the hotspot at once
  // Per network (index slot + 1): failed attempts since the last success, last result.
  uint8_t fails[WIFI_SLOTS + 1] = {};
  WifiResult results[WIFI_SLOTS + 1] = {};
  void startTrying();
  void attemptFailed();
  bool allFailed() const;
  void loadIdentity();
  bool registerDevice();
  void openSocket();
  bool nextNetwork();
  void portalLoop();
};

extern Net net;
