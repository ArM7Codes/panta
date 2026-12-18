/* Panta sensor box (ESP32)
   - Reads soil moisture, air temperature/humidity, and (optional) soil N, P, K over RS485
   - Every 30 s sends the reading to Panta cloud and receives any valve command from the app
   - Runs the drip valve (relay) with a safety time limit
   - If the internet is down for 10 minutes, waters by itself when the soil is very dry

   Works in the free Wokwi simulator (wokwi.com) with the diagram.json in this folder.
   Libraries: "DHT sensor library" (Adafruit), "Adafruit Unified Sensor", "ArduinoJson" */

#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <ArduinoJson.h>
#include "DHT.h"

// ======== Fill these in ========
const char* WIFI_SSID    = "Wokwi-GUEST";   // your Wi-Fi name (Wokwi-GUEST in the simulator)
const char* WIFI_PASS    = "";
const char* SUPABASE_URL = "https://jfszchqkuydsurubveuu.supabase.co";
const char* ANON_KEY     = "sb_publishable_c5VN4qzt_rYihUhEnXIB9w_QTRW_bYq";   // public key, same as config.js
const char* DEVICE_TOKEN = "PASTE-DEVICE-CODE-FROM-APP";  // Panta app > Settings > My sensor boxes
// ===============================

#define MOIST_PIN 34        // capacitive soil moisture sensor (analog)
#define DHT_PIN   15        // DHT22 data
#define RELAY_PIN 26        // relay for the 12V solenoid valve / pump
#define USE_NPK   0         // set to 1 when the RS485 NPK sensor is connected
#define RS485_RX  16
#define RS485_TX  17
#define RS485_DE  4         // MAX485 DE and RE tied together

const int DRY_RAW = 3300;   // analog value in dry air   (calibrate with your sensor)
const int WET_RAW = 1300;   // analog value in water     (calibrate with your sensor)
const unsigned long SYNC_MS = 30000;
const int MAX_RUN_MIN = 90;          // never water longer than this in one go
const float OFFLINE_DRY = 28.0;      // offline fallback: water below this moisture %

DHT dht(DHT_PIN, DHT22);
bool valveOpen = false;
unsigned long valveOffAt = 0, lastSync = 0, lastOk = 0;

void setValve(bool open, int minutes) {
  minutes = constrain(minutes, 1, MAX_RUN_MIN);
  valveOpen = open;
  digitalWrite(RELAY_PIN, open ? HIGH : LOW);
  valveOffAt = open ? millis() + (unsigned long)minutes * 60000UL : 0;
  Serial.printf("Valve %s %s\n", open ? "OPEN for" : "CLOSED", open ? String(minutes).c_str() : "");
}

float readMoisture() {
  long sum = 0; for (int i = 0; i < 10; i++) { sum += analogRead(MOIST_PIN); delay(5); }
  float raw = sum / 10.0;
  return constrain((DRY_RAW - raw) * 100.0 / (DRY_RAW - WET_RAW), 0, 100);
}

#if USE_NPK
// Common JXBS-3001 style NPK sensor frames (address 1). Check your sensor's manual.
const byte Q_N[] = {0x01,0x03,0x00,0x1E,0x00,0x01,0xE4,0x0C};
const byte Q_P[] = {0x01,0x03,0x00,0x1F,0x00,0x01,0xB5,0xCC};
const byte Q_K[] = {0x01,0x03,0x00,0x20,0x00,0x01,0x85,0xC0};
int modbusRead(const byte* q) {
  while (Serial2.available()) Serial2.read();
  digitalWrite(RS485_DE, HIGH); Serial2.write(q, 8); Serial2.flush(); digitalWrite(RS485_DE, LOW);
  byte b[7]; unsigned long t = millis(); int n = 0;
  while (n < 7 && millis() - t < 300) if (Serial2.available()) b[n++] = Serial2.read();
  return n == 7 ? (b[3] << 8) | b[4] : -1;
}
#endif

void connectWifi() {
  if (WiFi.status() == WL_CONNECTED) return;
  WiFi.begin(WIFI_SSID, WIFI_PASS);
  for (int i = 0; i < 40 && WiFi.status() != WL_CONNECTED; i++) delay(250);
  Serial.println(WiFi.status() == WL_CONNECTED ? "Wi-Fi connected" : "Wi-Fi not connected");
}

void syncCloud(float m, float t, float h, int n, int p, int k) {
  connectWifi();
  if (WiFi.status() != WL_CONNECTED) return;
  WiFiClientSecure client; client.setInsecure();   // simple for a prototype; pin the certificate for production
  HTTPClient http;
  String url = String(SUPABASE_URL) + "/rest/v1/rpc/device_sync";
  http.begin(client, url);
  http.addHeader("Content-Type", "application/json");
  http.addHeader("apikey", ANON_KEY);
  if (String(ANON_KEY).startsWith("eyJ")) http.addHeader("Authorization", String("Bearer ") + ANON_KEY);  // older JWT-style keys only
  JsonDocument doc;
  doc["p_token"] = DEVICE_TOKEN;
  JsonObject r = doc["r"].to<JsonObject>();
  r["m"] = round(m * 10) / 10.0;
  if (!isnan(t)) r["t"] = round(t * 10) / 10.0;
  if (!isnan(h)) r["h"] = round(h * 10) / 10.0;
  if (n >= 0) r["n"] = n;
  if (p >= 0) r["p"] = p;
  if (k >= 0) r["k"] = k;
  String body; serializeJson(doc, body);
  int code = http.POST(body);
  String resp = http.getString();
  http.end();
  Serial.printf("Cloud %d %s\n", code, resp.c_str());
  if (code != 200) return;
  lastOk = millis();
  JsonDocument res;
  if (deserializeJson(res, resp)) return;
  if (res["cmd"] | false) setValve(res["open"] | false, res["minutes"] | 20);
}

void setup() {
  Serial.begin(115200);
  pinMode(RELAY_PIN, OUTPUT); digitalWrite(RELAY_PIN, LOW);
  analogReadResolution(12);
  dht.begin();
#if USE_NPK
  pinMode(RS485_DE, OUTPUT); digitalWrite(RS485_DE, LOW);
  Serial2.begin(4800, SERIAL_8N1, RS485_RX, RS485_TX);
#endif
  connectWifi();
  lastOk = millis();
}

void loop() {
  if (valveOpen && (long)(millis() - valveOffAt) >= 0) setValve(false, 0);
  if (millis() - lastSync >= SYNC_MS || lastSync == 0) {
    lastSync = millis();
    float m = readMoisture(), t = dht.readTemperature(), h = dht.readHumidity();
    int n = -1, p = -1, k = -1;
#if USE_NPK
    n = modbusRead(Q_N); p = modbusRead(Q_P); k = modbusRead(Q_K);
#endif
    Serial.printf("Moisture %.0f%%  Temp %.1fC  Hum %.0f%%  N %d P %d K %d\n", m, t, h, n, p, k);
    syncCloud(m, t, h, n, p, k);
    // Offline safety: no cloud for 10 minutes and the soil is very dry -> water for 10 minutes
    if (millis() - lastOk > 600000UL && !valveOpen && m < OFFLINE_DRY) setValve(true, 10);
  }
  delay(200);
}
