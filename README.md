# Silent-sos-offline-emergency-FYP-PROJECT-

> **Final Year Project (FYP)** | Bachelor of Science with Honours (Information Technology), Universiti Utara Malaysia (UUM)  


## Overview
**Silent SOS** is an offline-first personal safety Android application disguised as a fully functional standard calculator. Engineered with **Flutter** and **native Android Kotlin**, it operates with **zero mobile internet connectivity**—silently capturing GPS coordinates, recording ambient audio evidence, and broadcasting automated SMS alerts during high-risk situations.

---

## Core Features & Code Architecture

### 1. Calculator Camouflage & Secret PIN Triggers
Functions identically to a real arithmetic calculator (`+`, `-`, `x`, `/`) to avoid suspicion, while secretly executing emergency protocols when specific PIN sequences are entered followed by `=`:
- **`111=` / `222=` / `333=`**: Silently dispatches an SOS alert with live GPS coordinates to Contact #1, #2, or #3 individually.
- **`0=` (Panic Mode)**: Broadcasts an urgent `PANIC MODE!` alert simultaneously to all 3 emergency contacts.
- **`000=` (Duress Protocol)**: Executes the full emergency broadcast with **zero on-screen alerts or snackbars**, preventing detection if the user is forced to unlock their phone.
> **Code Responsible:** `lib/main.dart` — `_evaluateExpression()` (standard math via RegExp), `_onBtnPressed()` (PIN interception), and `_triggerSOSToSpecificContact()`.

---

### 2. Continuous 5-Cycle GPS Tracking & Multi-Tier Fallback
- **Automated Interval Tracking**: Once triggered, dispatches **5 consecutive SMS location updates** at **2-minute intervals** (`Loc 1/5` to `Loc 5/5`) so responders can track real-time movement.
- **3-Tier Location Fallback**: Prioritizes high-accuracy GPS (`LocationAccuracy.best` within 10s), falls back to medium cell/Wi-Fi accuracy (`LocationAccuracy.medium`) indoors, and retrieves the last known valid position (within 15 minutes) if satellite lock is obstructed.
> **Code Responsible:** `lib/main.dart` — `_startIntervalSOS()`, `_executeSOSSequence()`, and `_getAccUniformPosition()`.

---

### 3. Direct Offline GSM SMS Dispatch
- Bypasses internet messaging entirely by sending raw SMS alerts directly over the cellular network, utilizing multipart formatting so long GPS coordinates never split or fail.
> **Code Responsible:** `lib/main.dart` (`_executeSilentRawSMS()`) & `lib/sos_service.dart` (`SOSService.sendSilentSMS()` via `telephony` with `isMultipart: true`).

---

### 4. Remote SMS Tracking & Auto-Reply (Stealth Background Listener)
- Listens continuously at the Android OS level for incoming text messages—even when the app is completely closed.
- When an incoming SMS matches the user's custom secret keyword (default: `UPDATE REPORT 00`), the device silently extracts the sender's number, queries the freshest GPS/Network coordinates, and replies via SMS without waking the screen or triggering notifications.
> **Code Responsible:** `android/NativeSmsReceiver.kt` — `BroadcastReceiver` listening to `android.provider.Telephony.SMS_RECEIVED`, reading `flutter.remote_keyword` from `SharedPreferences`, fetching coordinates via `LocationManager`, and dispatching via `SmsManager`.

---

### 5. Invisible Home-Screen Stealth Widget
- Places a completely transparent widget (`widget_invisible.xml`) on the Android home screen. Tapping the empty space **3 times within 2 seconds** triggers an immediate silent Panic Mode SOS without opening the calculator.
> **Code Responsible:** `android/InvisibleWidgetProvider.kt` (`AppWidgetProvider` broadcasting `WIDGET_CLICK`), `android/MainActivity.kt` (`MethodChannel` bridge `'com.silentsos.app/widget'`), and `lib/main.dart` (`_initWidgetListener()`).

---

### 6. Dead-Man's Switch (Automated Safety Timers)
- Entering **`991=`**, **`992=`**, **`993=`** (specific contact) or **`999=`** (Panic Mode) starts a configurable safety countdown (1, 5, 10, or 30 minutes) while recording ambient AAC audio (`.m4a`).
- If the user does not cancel the timer with **`1234=`** before expiration, full SOS SMS broadcasting triggers automatically.
> **Code Responsible:** `lib/main.dart` — `_startDeadMansSwitch()` and `_stopDeadMansSwitch()`.

---

### 7. Anti-Tamper Fake Shutdown & Hidden Evidence Vaults
- **Fake Power-Off (`888=`)**: Triggers Panic Mode SOS while displaying a realistic *"Shutting down..."* spinner for 3 seconds before turning the screen completely black (restored only via a hidden long-press).
- **Hidden Vaults**:
  - **`+` then `=`**: Opens `RecordingsScreen` (genuine `.m4a` audio evidence vault).
  - **`-` then `=`**: Opens `GpsVaultScreen` (genuine offline SQLite coordinate log).
  - **`x` then `=`**: Opens `DecoyVaultScreen` (fake university PDF/DOCX document vault to misdirect anyone inspecting hidden menus).
  - **Long-press `C` / `"Calculator"` Title**: Launches `FakeCallScreen` (discreet social exit) or `SettingsScreen` (contact & keyword configuration).
> **Code Responsible:** `lib/main.dart` (`_isFakePowerOff`, `RecordingsScreen`, `GpsVaultScreen`, `DecoyVaultScreen`, `FakeCallScreen`, `SettingsScreen`).

---

### 8. Low-Battery Emergency Failsafe & Offline SQLite Logging
- **2% Battery Failsafe**: Continuously monitors battery state and fires a last-gasp Panic Mode location SMS when battery drops to $\le 2\%$.
- **Offline Evidence Storage**: Stores emergency contacts and timestamped SOS incident logs (`lat`, `lng`, `contact_name`, `trigger_type`) locally in SQLite.
> **Code Responsible:** `lib/main.dart` (`_initBatteryListener()` via `battery_plus`) & `lib/database_helper.dart` (`DatabaseHelper` managing `contacts` and `locations` tables in `silentsos_whatsapp_v2.db`).

---

## Validation
Evaluated through a **10-participant usability and reliability study**, confirming fast covert activation, reliable offline SMS delivery, and effective interface camouflage.
