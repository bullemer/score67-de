#include "net.h"

#include <Arduino.h>
#include <ArduinoJson.h>
#include <DNSServer.h>
#include <HTTPClient.h>
#include <WebServer.h>
#include <Preferences.h>
#include <WebSocketsClient.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <Update.h>
#include <esp_ota_ops.h>
#include <mbedtls/sha256.h>
#include "certs.h"
#include "config.h"
#include "intro.h"
#include "secrets.h"

Net net;

namespace {
Preferences prefs;
WebSocketsClient socket;
DNSServer dns;
WebServer *portal = nullptr;
char portalMessage[96] = "";
// Reason of the last station disconnect (set from the Wi-Fi event task).
volatile uint8_t lastReason = 0;

// A wrong password shows up as one of these (some routers time out the handshake instead of refusing).
bool authReason(uint8_t reason) {
  return reason == WIFI_REASON_AUTH_FAIL || reason == WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT ||
         reason == WIFI_REASON_HANDSHAKE_TIMEOUT || reason == WIFI_REASON_AUTH_EXPIRE;
}

struct Network { String ssid, pass; };
Network networks[WIFI_SLOTS];

int storedNetworks() {
  int n = 0;
  for (auto &w : networks) if (w.ssid.length()) n++;
  return n;
}

void loadNetworks() {
  for (int i = 0; i < WIFI_SLOTS; i++) {
    networks[i].ssid = prefs.getString((String("wifi") + i + "_ssid").c_str(), "");
    networks[i].pass = prefs.getString((String("wifi") + i + "_pass").c_str(), "");
  }
}

int saveNetwork(const String &ssid, const String &pass) {
  int target = -1;
  for (int i = 0; i < WIFI_SLOTS; i++) if (networks[i].ssid == ssid) target = i;          // update
  for (int i = 0; target < 0 && i < WIFI_SLOTS; i++) if (!networks[i].ssid.length()) target = i;   // free slot
  if (target < 0) target = WIFI_SLOTS - 1;                                                // replace the last one
  networks[target] = {ssid, pass};
  prefs.putString((String("wifi") + target + "_ssid").c_str(), ssid);
  prefs.putString((String("wifi") + target + "_pass").c_str(), pass);
  return target;
}

// Slot -1 is the development network from secrets.h (empty in the field).
const char *slotSsid(int slot) { return slot >= 0 ? networks[slot].ssid.c_str() : DEV_WIFI_SSID; }
const char *slotPass(int slot) { return slot >= 0 ? networks[slot].pass.c_str() : DEV_WIFI_PASSWORD; }

const char *resultText(WifiResult r) {
  switch (r) {
    case WifiResult::OK: return " <small>(verbunden)</small>";
    case WifiResult::WRONG_PASSWORD: return " <small>(Passwort falsch?)</small>";
    case WifiResult::NOT_FOUND: return " <small>(nicht gefunden)</small>";
    case WifiResult::NO_ANSWER: return " <small>(keine Verbindung)</small>";
    default: return "";
  }
}

void deleteNetwork(int i) {
  if (i < 0 || i >= WIFI_SLOTS) return;
  networks[i] = {"", ""};
  prefs.remove((String("wifi") + i + "_ssid").c_str());
  prefs.remove((String("wifi") + i + "_pass").c_str());
}

String htmlEscape(const String &s) {
  String out;
  for (char c : s) {
    if (c == '&') out += "&amp;"; else if (c == '<') out += "&lt;"; else if (c == '"') out += "&quot;";
    else if (c == '\'') out += "&#39;"; else out += c;
  }
  return out;
}

// The setup page: nearby networks to tap, the form, the stored networks.
void portalPage() {
  String page = F("<!doctype html><html lang=de><head><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'>"
                  "<title>Score67 LED-Tafel</title><style>body{font-family:system-ui,sans-serif;margin:16px;max-width:420px}"
                  "button,input{font-size:18px;padding:10px;margin:4px 0;width:100%;box-sizing:border-box}"
                  ".n{text-align:left;background:#eef;border:1px solid #99c;border-radius:6px}.m{background:#dfd;padding:8px;border-radius:6px}.e{background:#fdd;padding:8px;border-radius:6px}"
                  "small{color:#666}</style><script>function fill(b){document.getElementById('s').value=b.dataset.s}</script>"
                  "</head><body><h2>Score67 LED-Tafel</h2>");
  if (portalMessage[0]) page += String("<p class=") + (net.status().wifiFailed ? "e>" : "m>") + htmlEscape(portalMessage) + "</p>";
  page += F("<p>Choose Score67 below. Games will be added in a future update.</p><details><summary>Intro administrator</summary>");
  if (!Intro::hasPassword()) page += F("<p>Set an admin password over USB first.</p>");
  else page += F("<form method=post action=/intro><input name=password type=password placeholder='Admin password' required maxlength=80><input name=text placeholder='INTRO TEXT (A-Z, 0-9)' required maxlength=40><label>Colour <input name=color type=color value=#00ffff></label><button>Save intro</button></form>");
  page += F("</details><h3>Score67 scoreboard</h3>");
  page += F("<p>WLAN wählen (nur 2,4 GHz; iPhone-Hotspot: „Maximale Kompatibilität“ einschalten) und Passwort eingeben.<br>"
            "<small>Choose a 2.4 GHz network and enter its password.</small></p><form method=post action=/save>");
  int found = WiFi.scanComplete();
  for (int i = 0; i < found; i++) {
    String ssid = WiFi.SSID(i);
    if (!ssid.length()) continue;
    page += "<button type=button class=n onclick='fill(this)' data-s='" + htmlEscape(ssid) + "'>" +
            htmlEscape(ssid) + " <small>" + WiFi.RSSI(i) + " dBm" + (WiFi.encryptionType(i) == WIFI_AUTH_OPEN ? ", offen" : "") + "</small></button>";
  }
  page += F("<input id=s name=ssid placeholder='WLAN-Name' required maxlength=32><input name=pass type=text placeholder='WLAN-Passwort / Wi-Fi password' maxlength=63 autocapitalize=none autocorrect=off spellcheck=false>"
            "<button type=submit>Speichern und verbinden</button></form><form method=post action=/scan><button type=submit>Erneut suchen</button></form>");
  if (storedNetworks()) {
    page += F("<h3>Gespeicherte WLANs</h3>");
    for (int i = 0; i < WIFI_SLOTS; i++)
      if (networks[i].ssid.length())
        page += "<form method=post action=/delete><input type=hidden name=i value=" + String(i) + "><button type=submit>" + htmlEscape(networks[i].ssid) + " – löschen" + resultText(net.result(i)) + "</button></form>";
    page += F("<form method=post action=/done><button type=submit>Fertig (Tafel verbindet sich)</button></form>");
  }
  Preferences displayPrefs;
  int height = PANEL_H, width = PANEL_W;
  bool quad = false;
  if (displayPrefs.begin("s67-display", true)) {
    height = displayPrefs.getInt("height", PANEL_H);
    width = displayPrefs.getInt("width", PANEL_W);
    quad = displayPrefs.getBool("quad", false);
    displayPrefs.end();
  }
  page += F("<h3>LED-Panel / LED panel</h3><form method=post action=/display><label for=height>Panelgröße / Panel size</label><select id=height name=panel>");
  page += String("<option value=64x32") + (width == 64 && height == 32 ? " selected" : "") + ">64 × 32 (1/16 scan)</option>";
  page += String("<option value=64x64") + (width == 64 && height == 64 ? " selected" : "") + ">64 × 64 (1/32 scan, E)</option>";
  page += String("<option value=128x64") + (width == 128 && height == 64 && !quad ? " selected" : "") + ">128 × 64 (2 × 64 × 64, 1/32 scan)</option>";
  page += String("<option value=2x2") + (quad && height == 64 ? " selected" : "") + ">128 × 64 (4 × 64 × 32, 2 × 2)</option>";
  page += String("<option value=2x2x64") + (quad && height == 128 ? " selected" : "") + ">128 × 128 (4 × 64 × 64, 2 × 2)</option>";
  page += F("</select><button type=submit>Speichern und neu starten / Save and reboot</button></form>");
  page += F("<p><small>Die Tafel merkt sich bis zu 3 WLANs und probiert sie der Reihe nach.</small></p></body></html>");
  portal->send(200, "text/html; charset=utf-8", page);
}

void portalRedirect() {
  portal->sendHeader("Location", "http://192.168.4.1/", true);
  portal->send(302, "text/plain", "");
}
char deviceKey[48] = "", token[64] = "";
bool socketOpen = false;
int socketFailures = 0;   // connections in a row that brought no feed: the reconnect wait grows
char otaStatus[60] = "";
char lastFeed[8192];   // the newest message, parsed in loop() (the callback must stay short; tables need room)
volatile bool feedPending = false;

void randomKey(char *out, int length) {
  static const char alphabet[] = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
  for (int i = 0; i < length; i++) out[i] = alphabet[esp_random() % (sizeof(alphabet) - 1)];
  out[length] = 0;
}

void socketEvent(WStype_t type, uint8_t *payload, size_t length) {
  NetStatus &st = const_cast<NetStatus &>(net.status());
  switch (type) {
    case WStype_CONNECTED:
      socketOpen = true;
      st.state = NetState::ONLINE;
      st.connectedAt = millis();
      Serial.println("[net] socket connected");
      net.sendStatus();
      break;
    case WStype_DISCONNECTED:
      if (socketOpen) Serial.println("[net] socket closed");
      socketOpen = false;
      // Only a refused handshake (HTTP 401/403/404: token unknown, panel
      // removed in the app) counts towards registering again. A lost or
      // half-open connection (bad Wi-Fi, server restart) does not: registering
      // is limited per IP, and the token is still good.
      if (length >= 6 && !memcmp(payload, "HTTP 4", 6)) st.failures++;
      if (st.lastMessageAt < st.connectedAt || st.state == NetState::CONNECTING) socketFailures++;
      if (st.state != NetState::PORTAL && st.state != NetState::WIFI_CONNECTING) st.state = NetState::OFFLINE;
      break;
    case WStype_TEXT:
      if (length < sizeof lastFeed) {
        memcpy(lastFeed, payload, length);
        lastFeed[length] = 0;
        feedPending = true;
      }
      break;
    default:
      break;
  }
}
}  // namespace

void Net::loadIdentity() {
  prefs.begin("score67", false);
  String key = prefs.getString("device_key", "");
  if (key.length() < 32) {
    randomKey(deviceKey, 40);
    prefs.putString("device_key", deviceKey);
    Serial.println("[net] new device key");
  } else {
    strncpy(deviceKey, key.c_str(), sizeof deviceKey - 1);
  }
  String t = prefs.getString("token", "");
  strncpy(token, t.c_str(), sizeof token - 1);
  String id = prefs.getString("display_id", "");
  strncpy(st.displayId, id.c_str(), sizeof st.displayId - 1);
  st.haveToken = token[0] != 0;
  // Setup hotspot password: 8 digits per panel, shown on the LEDs while the
  // hotspot is open (someone standing next to the panel can read it, a
  // neighbour cannot change the Wi-Fi). New after a factory reset.
  String pass = prefs.getString("ap_pass", "");
  if (pass.length() != 8) {
    char digits[9];
    for (int i = 0; i < 8; i++) digits[i] = '0' + esp_random() % 10;
    digits[8] = 0;
    prefs.putString("ap_pass", digits);
    pass = digits;
  }
  strncpy(st.apPass, pass.c_str(), sizeof st.apPass - 1);
}

void Net::startPortal() {
  if (st.state == NetState::PORTAL) return;
  socket.disconnect();
  socketOpen = false;
  WiFi.disconnect();   // no station attempt hopping channels under the hotspot
  connecting = false;
  uint8_t mac[6];
  WiFi.macAddress(mac);
  snprintf(st.apName, sizeof st.apName, "score67-%02X%02X", mac[4], mac[5]);
  WiFi.mode(WIFI_AP_STA);
  if (!WiFi.softAP(st.apName, st.apPass)) { Serial.println("[net] hotspot start failed"); st.state = NetState::OFFLINE; return; }
  strncpy(st.apIp, WiFi.softAPIP().toString().c_str(), sizeof st.apIp - 1);
  dns.start(53, "*", WiFi.softAPIP());
  WiFi.scanNetworks(true);   // async; the page shows what is there by the time it is opened
  if (!portal) {
    portal = new WebServer(80);
    portal->on("/", HTTP_GET, portalPage);
    portal->on("/intro", HTTP_POST, [] {
      String value = portal->arg("text"); value.toUpperCase();
      String color = portal->arg("color");
      if (color.length() != 7 || color[0] != '#') { portal->send(400, "text/plain", "Invalid color"); return; }
      for (int i=1; i<7; ++i) if (!isxdigit(color[i])) { portal->send(400, "text/plain", "Invalid color"); return; }
      if (!Intro::save(portal->arg("password"), value, strtoul(color.c_str()+1, nullptr, 16))) { portal->send(403, "text/plain", "Invalid password or intro text"); return; }
      snprintf(portalMessage, sizeof portalMessage, "Intro saved."); portalRedirect();
    });
    portal->on("/display", HTTP_POST, [] {
      String value = portal->arg("panel");
      if (value != "64x32" && value != "64x64" && value != "128x64" && value != "2x2" && value != "2x2x64") { portal->send(400, "text/plain", "Invalid panel size"); return; }
      const bool quadMode = value.startsWith("2x2");
      Preferences displayPrefs;
      if (!displayPrefs.begin("s67-display", false) || !displayPrefs.putInt("width", value == "128x64" || quadMode ? 128 : 64) ||
          !displayPrefs.putInt("height", value == "64x32" ? 32 : value == "2x2x64" ? 128 : 64) || !displayPrefs.putBool("quad", quadMode)) {
        portal->send(500, "text/plain", "Could not save panel size"); return;
      }
      displayPrefs.end();
      portal->send(200, "text/plain; charset=utf-8", "Saved. Restarting / Gespeichert. Neustart.");
      delay(500);
      ESP.restart();
    });
    portal->on("/scan", HTTP_POST, [] { WiFi.scanNetworks(true); delay(2500); portalRedirect(); });
    portal->on("/save", HTTP_POST, [] {
      String ssid = portal->arg("ssid"), pass = portal->arg("pass");
      ssid.trim();
      if (!ssid.length()) { portalRedirect(); return; }
      int target = saveNetwork(ssid, pass);
      snprintf(portalMessage, sizeof portalMessage, "Gespeichert: %.32s. Die Tafel verbindet sich jetzt.", ssid.c_str());
      portalRedirect();
      net.stopPortal(target);
    });
    portal->on("/delete", HTTP_POST, [] { deleteNetwork(portal->arg("i").toInt()); portalMessage[0] = 0; portalRedirect(); });
    portal->on("/done", HTTP_POST, [] { portalRedirect(); net.stopPortal(); });
    portal->onNotFound(portalRedirect);   // captive-portal probes (generate_204, hotspot-detect ...) land on the page
    portal->begin();
  }
  portalMessage[0] = 0;
  portalIdle = millis();
  st.state = NetState::PORTAL;
  Serial.printf("[net] portal: hotspot %s password %s at %s\n", st.apName, st.apPass, st.apIp);
}

void Net::stopPortal(int prefer) {
  if (st.state != NetState::PORTAL) return;
  delay(300);   // let the redirect reach the phone
  dns.stop();
  WiFi.softAPdisconnect(true);
  WiFi.mode(WIFI_STA);
  st.networks = storedNetworks();
  st.wifiFailed = false;
  everConnected = false;
  preferSlot = justSaved = prefer;
  if (prefer > -2) { fails[prefer + 1] = 0; results[prefer + 1] = WifiResult::NONE; }
  startTrying();
  Serial.println("[net] portal closed");
}

// Tries the stored networks from now on; see attemptFailed() for when the hotspot comes back.
void Net::startTrying() {
  st.state = NetState::WIFI_CONNECTING;
  connecting = false;
  slot = -2;
  tryingSince = millis();
  for (auto &f : fails) f = 0;
}

void Net::portalLoop() {
  dns.processNextRequest();
  portal->handleClient();
  // A panel that knows a network goes back to trying it when nobody uses the hotspot for
  // 2 minutes (power cut: the club router often boots slower than the panel).
  if (portal->client() || WiFi.softAPgetStationNum() > 0) portalIdle = millis();
  if ((storedNetworks() || DEV_WIFI_SSID[0]) && millis() - portalIdle > 120000) {
    Serial.println("[net] hotspot unused for 2 min, trying the stored networks again");
    stopPortal();
  }
}

bool Net::allFailed() const {
  bool any = false;
  for (int j = -1; j < WIFI_SLOTS; j++) {
    if (!slotSsid(j)[0]) continue;
    any = true;
    if (fails[j + 1] < 2 && results[j + 1] != WifiResult::WRONG_PASSWORD) return false;
  }
  return any;
}

// The attempt on `slot` ended without a connection. Until a network has worked
// since boot (or since the last save) the setup hotspot comes back: at once when
// the network just saved refuses the password, otherwise once every stored network
// failed for a minute, or after 2 minutes. A panel that was online keeps trying
// (Wi-Fi lost during a game: the last score stays up; UP held 5 s opens the hotspot).
void Net::attemptFailed() {
  connecting = false;
  uint8_t reason = lastReason;
  WifiResult r = authReason(reason) ? WifiResult::WRONG_PASSWORD
               : reason == WIFI_REASON_NO_AP_FOUND ? WifiResult::NOT_FOUND : WifiResult::NO_ANSWER;
  results[slot + 1] = r;
  if (fails[slot + 1] < 255) fails[slot + 1]++;
  Serial.printf("[net] wifi %s failed (reason %u)\n", st.ssid, reason);
  if (everConnected) return;
  uint32_t trying = millis() - tryingSince;
  bool savedWrong = slot == justSaved && r == WifiResult::WRONG_PASSWORD;
  if (!savedWrong && !(allFailed() && trying > 60000) && trying < 120000) return;
  startPortal();
  st.wifiFailed = true;
  snprintf(portalMessage, sizeof portalMessage, r == WifiResult::WRONG_PASSWORD
           ? "Keine Verbindung mit %.32s: Passwort falsch? Bitte neu eingeben."
           : "Keine Verbindung mit %.32s. WLAN an? Nur 2,4 GHz.", st.ssid);
  Serial.println("[net] no stored network works: setup hotspot");
}

// Starts the next connection attempt. The network just saved goes first. Else
// a scan: of the stored networks in range the one with the fewest failed
// attempts wins, then the strongest (a neighbour network with an old password
// must not block the club Wi-Fi). With none in range the stored networks are
// tried in turn anyway, since a hotspot is often switched on only later. False
// when nothing is configured at all.
bool Net::nextNetwork() {
  int choice = -2;
  if (preferSlot > -2 && slotSsid(preferSlot)[0]) choice = preferSlot;
  preferSlot = -2;
  bool scanned = false;
  if (choice == -2) {
    scanned = true;
    int rssi[WIFI_SLOTS + 1];
    for (auto &v : rssi) v = -1000;
    int found = WiFi.scanNetworks(false, false, false, 200);
    for (int i = 0; i < found; i++) {
      String seen = WiFi.SSID(i);
      for (int j = -1; j < WIFI_SLOTS; j++)
        if (slotSsid(j)[0] && seen == slotSsid(j) && WiFi.RSSI(i) > rssi[j + 1]) rssi[j + 1] = WiFi.RSSI(i);
    }
    WiFi.scanDelete();
    for (int j = -1; j < WIFI_SLOTS; j++) {
      if (rssi[j + 1] == -1000) continue;
      if (choice == -2 || fails[j + 1] < fails[choice + 1] ||
          (fails[j + 1] == fails[choice + 1] && rssi[j + 1] > rssi[choice + 1])) choice = j;
    }
  }
  if (choice == -2) {
    bool any = false;
    for (int tries = 0; tries < WIFI_SLOTS + 1 && !any; tries++) {
      slot = slot + 1 > WIFI_SLOTS - 1 ? -1 : slot + 1;
      any = slotSsid(slot)[0] != 0;
    }
    if (!any) return false;
    choice = slot;
  }
  slot = choice;
  strncpy(st.ssid, slotSsid(slot), sizeof st.ssid - 1);
  st.ssid[sizeof st.ssid - 1] = 0;
  WiFi.disconnect();
  lastReason = 0;
  WiFi.begin(slotSsid(slot), slotPass(slot));
  attemptSince = millis();
  connecting = true;
  Serial.printf("[net] wifi %s%s ...\n", st.ssid, scanned ? "" : " (just saved)");
  return true;
}

void Net::forgetDevice() {
  prefs.clear();
  token[0] = deviceKey[0] = st.displayId[0] = 0;
  st.haveToken = false;
  socket.disconnect();
  loadIdentity();
  st.state = NetState::REGISTERING;
  nextAttempt = 0;
}

void Net::begin() {
  loadIdentity();
  loadNetworks();
  st.networks = storedNetworks();
  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(false);   // we rotate through the stored networks ourselves
  WiFi.persistent(false);
  WiFi.onEvent([](WiFiEvent_t event, WiFiEventInfo_t info) {
    if (event == ARDUINO_EVENT_WIFI_STA_DISCONNECTED) lastReason = info.wifi_sta_disconnected.reason;
  });
  // Networks saved by the setup portal come first; the development network
  // from secrets.h is the fallback (empty in the field). Nothing at all: portal.
  // A known network is tried straight away (power cut during a game), the
  // hotspot only comes up when none works (attemptFailed) or with UP held 5 s.
  if (storedNetworks() || DEV_WIFI_SSID[0]) startTrying();
  else startPortal();
  socket.onEvent(socketEvent);
  socket.setReconnectInterval(5000);
  socket.enableHeartbeat(15000, 5000, 2);
}

bool Net::registerDevice() {
  WiFiClientSecure secure;
  WiFiClient plain;
  secure.setCACert(ISRG_ROOTS);
  HTTPClient http;
  String url = String(SCORE67_TLS ? "https://" : "http://") + SCORE67_HOST + ":" + SCORE67_PORT + "/api/display/register";
  if (!(SCORE67_TLS ? http.begin(secure, url) : http.begin(plain, url))) return false;
  http.addHeader("Content-Type", "application/json");
  JsonDocument body;
  body["device_key"] = deviceKey;
  body["fw"] = FW_VERSION;
  String json;
  serializeJson(body, json);
  int code = http.POST(json);
  if (code != 200) {
    Serial.printf("[net] register failed: %d\n", code);
    http.end();
    return false;
  }
  JsonDocument doc;
  if (deserializeJson(doc, http.getString())) { http.end(); return false; }
  http.end();
  strncpy(token, doc["token"] | "", sizeof token - 1);
  strncpy(st.displayId, doc["display_id"] | "", sizeof st.displayId - 1);
  prefs.putString("token", token);
  prefs.putString("display_id", st.displayId);
  st.haveToken = token[0] != 0;
  const char *pairing = doc["code"] | "";
  Serial.printf("[net] registered as %s%s%s\n", st.displayId, pairing[0] ? ", code " : "", pairing);
  return st.haveToken;
}

void Net::openSocket() {
  String path = String("/ws/display?format=compact&token=") + token;
  if (SCORE67_TLS) socket.beginSslWithCA(SCORE67_HOST, SCORE67_PORT, path.c_str(), ISRG_ROOTS);
  else socket.begin(SCORE67_HOST, SCORE67_PORT, path.c_str());
  st.state = NetState::CONNECTING;
}

void Net::sendStatus() {
  if (!socketOpen) return;
  JsonDocument doc;
  doc["fw"] = FW_VERSION;
  doc["rssi"] = WiFi.RSSI();
  doc["uptime"] = (long)(millis() / 1000);
  doc["panel"] = "64x32";
  if (otaStatus[0]) doc["ota"] = otaStatus;
  String json;
  serializeJson(doc, json);
  socket.sendTXT(json);
  lastStatus = millis();
}

void Net::checkUpdate(const FeedFirmware &offer) {
  static uint32_t lastAttempt = 0;
  static bool attempted = false;
  if (!offer.present || !socketOpen || (attempted && millis() - lastAttempt < 300000)) return;
  {
    // A release that did not start (rolled back, see otaBootCheck) is never installed again.
    Preferences bad;
    if (bad.begin("s67-ota-bad", true)) {
      String rejected = bad.getString("version", "");
      bad.end();
      if (rejected.length() && rejected == offer.version) {
        if (strncmp(otaStatus, "skipped", 7)) { snprintf(otaStatus, sizeof otaStatus, "skipped %s: rolled back", offer.version); sendStatus(); }
        return;
      }
    }
  }
  attempted = true; lastAttempt = millis();
  // Only download an image from this server's fixed release endpoint.
  char expectedPath[64];
  snprintf(expectedPath, sizeof expectedPath, "/fw/%s.bin", offer.version);
  int a, b, c; char tail;
  if (sscanf(offer.version, "%d.%d.%d%c", &a, &b, &c, &tail) != 3 || a < 0 || b < 0 || c < 0 ||
      strcmp(offer.url, expectedPath) || strlen(offer.sha256) != 64 || offer.size <= 0) {
    strlcpy(otaStatus, "failed: invalid offer", sizeof otaStatus); sendStatus(); return;
  }
  const esp_partition_t *next = esp_ota_get_next_update_partition(nullptr);
  const esp_partition_t *running = esp_ota_get_running_partition();
  if (!next || !running || offer.size > (long)next->size) {
    strlcpy(otaStatus, "failed: partition size", sizeof otaStatus); sendStatus(); return;
  }
  snprintf(otaStatus, sizeof otaStatus, "downloading %s", offer.version); sendStatus();
  WiFiClientSecure secure; WiFiClient plain;
  secure.setCACert(ISRG_ROOTS);
  HTTPClient http;
  String url = String(SCORE67_TLS ? "https://" : "http://") + SCORE67_HOST + ":" + SCORE67_PORT + offer.url;
  if (!(SCORE67_TLS ? http.begin(secure, url) : http.begin(plain, url))) {
    strlcpy(otaStatus, "failed: http init", sizeof otaStatus); sendStatus(); return;
  }
  http.setTimeout(15000);
  http.addHeader("Authorization", String("Bearer ") + token);
  int code = http.GET();
  bool ok = code == 200 && http.getSize() == offer.size && Update.begin(offer.size);
  mbedtls_sha256_context hash; mbedtls_sha256_init(&hash); mbedtls_sha256_starts_ret(&hash, 0);
  uint8_t buffer[1024]; long total = 0; uint32_t progress = millis();
  WiFiClient *stream = http.getStreamPtr();
  while (ok && total < offer.size) {
    int available = stream->available();
    if (available > 0) {
      int count = stream->readBytes(buffer, min((long)sizeof buffer, min((long)available, offer.size - total)));
      if (count <= 0 || Update.write(buffer, count) != (size_t)count) { ok = false; break; }
      mbedtls_sha256_update_ret(&hash, buffer, count); total += count; progress = millis();
    } else if (!http.connected() || millis() - progress > 15000) ok = false;
    else delay(2);
  }
  unsigned char digest[32]; mbedtls_sha256_finish_ret(&hash, digest); mbedtls_sha256_free(&hash);
  char hex[65]; for (int i=0; i<32; ++i) snprintf(hex+i*2, 3, "%02x", digest[i]);
  if (ok && strcasecmp(hex, offer.sha256)) { ok = false; strlcpy(otaStatus, "failed: sha256", sizeof otaStatus); }
  if (ok) {
    Preferences rollback;
    ok = rollback.begin("s67-ota", false);
    if (ok) {
      ok = rollback.putUInt("previous", running->address) && rollback.putUInt("target", next->address) && rollback.putUInt("boots", 0) &&
           rollback.putString("version", offer.version);
      rollback.end();
    }
    if (ok) ok = Update.end();
  }
  if (!ok) {
    Update.abort();
    // Not installed: no trial boot pending (else the next boot would count this version as rolled back).
    Preferences rollback;
    if (rollback.begin("s67-ota", false)) { rollback.clear(); rollback.end(); }
    if (strncmp(otaStatus, "failed:", 7)) strlcpy(otaStatus, "failed: download", sizeof otaStatus);
    http.end(); sendStatus(); return;
  }
  http.end(); snprintf(otaStatus, sizeof otaStatus, "installed %s", offer.version); sendStatus();
  delay(300); ESP.restart();
}

void Net::loop() {
  uint32_t now = millis();
  if (st.state == NetState::PORTAL) { portalLoop(); return; }
  st.rssi = WiFi.RSSI();
  if (WiFi.status() != WL_CONNECTED) {
    if (st.state != NetState::WIFI_CONNECTING) {
      Serial.println("[net] wifi lost");
      socket.disconnect();
      socketOpen = false;
      st.state = NetState::WIFI_CONNECTING;
      connecting = false;
    }
    // 15 s per network, then the next one; the hotspot may be switched on later.
    // A refused password or a network not found ends the attempt early.
    if (connecting) {
      uint8_t reason = lastReason;
      if (authReason(reason) || reason == WIFI_REASON_NO_AP_FOUND || now - attemptSince > 15000) attemptFailed();
    }
    if (st.state == NetState::PORTAL) return;
    if (!connecting && !nextNetwork()) startPortal();
    return;
  }
  if (st.state == NetState::WIFI_CONNECTING) {
    connecting = false;
    everConnected = true;
    justSaved = -2;
    st.wifiFailed = false;
    if (slot >= -1) results[slot + 1] = WifiResult::OK;
    for (auto &f : fails) f = 0;
    Serial.printf("[net] wifi connected to %s, %s\n", st.ssid, WiFi.localIP().toString().c_str());
    st.state = st.haveToken ? NetState::OFFLINE : NetState::REGISTERING;
    nextAttempt = 0;
  }
  if (st.failures >= 3) {   // the token no longer works: register again (same key keeps owner and game)
    Serial.println("[net] token refused, registering again");
    st.failures = 0;
    st.haveToken = false;
    socket.disconnect();
    st.state = NetState::REGISTERING;
    // The wait grows with every refusal and is only reset by a feed, so a
    // token that keeps being refused costs at most a few registrations per hour.
    nextAttempt = now + backoff * 1000;
    backoff = backoff < 300 ? backoff * 2 : 300;
  }
  // The library reconnects on its own; wait longer while connections bring no feed (5 s .. 60 s).
  int wait = 5000 << (socketFailures < 4 ? socketFailures : 4);
  socket.setReconnectInterval(wait < 60000 ? wait : 60000);
  if ((st.state == NetState::REGISTERING || st.state == NetState::OFFLINE) && now >= nextAttempt) {
    bool ok = st.haveToken || registerDevice();
    if (ok) {
      openSocket();
    } else {
      nextAttempt = now + backoff * 1000;
      backoff = backoff < 300 ? backoff * 2 : 300;
    }
  }
  socket.loop();
  if (feedPending) {
    feedPending = false;
    Feed feed;
    if (parseFeed(lastFeed, feed)) {
      st.lastMessageAt = now;
      st.failures = 0;
      socketFailures = 0;
      backoff = 1;
      if (onFeed) onFeed(feed);
    } else {
      Serial.println("[net] bad feed json");
    }
  }
  if (socketOpen && now - lastStatus > 30000) sendStatus();
}
