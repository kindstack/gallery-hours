# TV Settings Guide for FrameArt

Recommended picture mode settings when running FrameArt on Apple TV connected via HDMI to consumer televisions. Modes are ranked **best to worst** for this app's ambient dimming and color temperature pipeline.

> **How FrameArt dims the display:** The app layers a semi-transparent black overlay and applies a `CIExposureAdjust` + `CITemperatureAndTint` Core Image pipeline to the artwork pixels. There is no API on tvOS to control the TV's hardware backlight. TV-side post-processing that adjusts brightness, color, or contrast will **fight** the app's own adaptation and should be minimized.

---

## Apple TV Settings (All Brands)

Apply these **before** tuning the TV:

| Setting | Recommended Value | Why |
|---|---|---|
| **Match Dynamic Range** | ON | Prevents the OS from tone-mapping your already-processed image |
| **Match Frame Rate** | ON | Avoids unnecessary judder on static/slow content |
| **Chroma** | 4:4:4 (if supported) | Preserves sharp matte borders and text |
| **HDMI Output / Range** | Automatic or Limited | Must match the TV's HDMI Black Level — mismatch crushes shadows |
| **Screen Saver** | Off or very long | The app manages its own eco-mode dimming |

---

## 1. Samsung (QLED / Neo QLED)

US market share ~33%. LCD panel with quantum-dot backlight and zone-based local dimming.

| Rank | Mode | Backlight | Local Dimming | Post-Processing | Color Accuracy | **FrameArt Verdict** |
|---|---|---|---|---|---|---|
| ✅ 1st | **Filmmaker** | User-set, stable | Accurate | All off | Best — neutral, warm | **Best pick.** No sharpening, no motion smoothing. Your CIFilter pipeline has full control. |
| ✅ 2nd | **Movie** | Low–Med | Gentle | Minimal | Accurate, warm | Good alternative. May add slight motion smoothing — disable "Auto Motion Plus" manually. |
| ⚠️ 3rd | **Natural** | Med–High | Adaptive | Moderate | Balanced | OK but the TV's adaptive processing may fight your color temperature shifts. |
| ⚠️ 4th | **Standard** | Med–High | Moderate | Heavy | Boosted saturation | TV's color boost clashes with `CITemperatureAndTint`. Sharpening adds halos around matte borders. |
| ⚠️ 5th | **Game** | High | Fast / aggressive | Minimal | Reduced | Low lag is pointless here. Aggressive local dimming causes blooming around white/cream mattes. |
| ❌ 6th | **Dynamic** | Max | Max | Max | Over-saturated | Worst — blows out your dimming overlay, backlight always maxed, colors garish. |
| ❌ N/A | **Art Mode** | Adaptive | Minimal | Soft | Soft | Not usable — only activates for Samsung's built-in art store, not HDMI inputs. |

**Key settings:**
- **Local Dimming** → Low or Medium (prevents blooming halos around `MatteOverlay`)
- **HDMI Black Level** → Low (Limited) to match Apple TV's default output
- **Eco Solution / Ambient Brightness** → OFF (prevents double-dimming with the app's own ambient engine)
- **Auto Motion Plus** → OFF

---

## 2. LG (OLED / QNED)

US market share ~17%. OLED models have per-pixel dimming — the best match for this app since dark pixels emit no light at all.

| Rank | Mode | OLED Light / Backlight | Local Dimming | Post-Processing | Color Accuracy | **FrameArt Verdict** |
|---|---|---|---|---|---|---|
| ✅ 1st | **ISF Expert (Dark Room)** | Low–Med | N/A (OLED) | All off | Reference-grade | **Best pick on any TV.** Per-pixel black means the app's black overlay produces true black, not gray. |
| ✅ 2nd | **Filmmaker** | User-set | N/A (OLED) | All off | Excellent | Nearly identical to ISF. Slightly less calibration flexibility but easier to find in menus. |
| ✅ 3rd | **Cinema / Cinema Home** | Low–Med | N/A (OLED) | Minimal | Accurate, warm | Great fallback. May apply mild dynamic tone mapping — disable it manually. |
| ⚠️ 4th | **Standard** | Medium | N/A (OLED) | Moderate | Boosted | TV color enhancement fights your pipeline. Acceptable if other modes unavailable. |
| ⚠️ 5th | **Game** | High | N/A (OLED) | Minimal | Reduced | Unnecessary low-lag mode. Higher OLED light increases risk of burn-in on static art. |
| ❌ 6th | **Eco / APS** | Forced low | N/A (OLED) | Varies | Varies | Unpredictably adjusts brightness — conflicts with the app's own ambient adaptation. |
| ❌ 7th | **Vivid** | Max | N/A (OLED) | Max | Over-saturated | Destroys color accuracy, maxes OLED light, worst burn-in risk for static content. |

**Key settings:**
- **OLED Light** → 50–70 (lower is safer for static art; the app handles dimming in software)
- **OLED Pixel Shift** → ON (essential — shifts the image a few pixels to prevent burn-in)
- **Screen Move** → ON
- **Logo Luminance Adjustment** → High (dims static bright regions to protect the panel)
- **HDMI Black Level** → Low (Limited)
- **Dynamic Tone Mapping** → OFF
- **TruMotion / Motion Smoothing** → OFF

> ⚠️ **OLED burn-in warning:** Static art displayed for hours is the highest-risk content for OLED panels. Enable all panel-care features. The app's artwork rotation and eco-mode help, but keep OLED Light conservative.

---

## 3. Sony (Bravia / Bravia XR)

US market share ~10%. Premium LED/Mini-LED and some OLED models. Sony's XR processor applies aggressive scene analysis — Filmmaker or Custom mode is critical to bypass it.

| Rank | Mode | Backlight | Local Dimming | Post-Processing | Color Accuracy | **FrameArt Verdict** |
|---|---|---|---|---|---|---|
| ✅ 1st | **Custom** | User-set | User-set | All adjustable | Calibratable | **Best pick.** Full control — disable all enhancement, set local dimming to Low/Med. |
| ✅ 2nd | **Cinema** | Low–Med | High | Minimal | Accurate, warm | Excellent default. Sony's Cinema mode is well-calibrated out of the box. |
| ⚠️ 3rd | **Standard** | Med–High | Medium | Moderate (XR processing) | Boosted | Sony's "Reality Creation" sharpening adds artifacts to matte borders. Disable it manually. |
| ⚠️ 4th | **Game** | High | Low–Standard | Minimal | Neutral | Low lag unnecessary. Reduced local dimming hurts black levels. |
| ❌ 5th | **Vivid** | Max | High | Max (XR processing) | Over-saturated | Sony's XR chip aggressively reshapes your image. Colors and brightness no longer match your pipeline. |

**Key settings:**
- **Local Dimming** → Medium (High can cause visible zone transitions behind the matte)
- **Reality Creation** → OFF (AI upscaling adds sharpening halos)
- **Motionflow / CineMotion** → OFF
- **Peak Brightness** → OFF or Low (prevents the TV from boosting highlights that your filter already controls)
- **HDMI Signal Format** → Enhanced (for 4K/HDR passthrough)
- **Auto Picture Mode** → OFF (prevents the TV switching modes on its own)

---

## 4. TCL (QLED / Mini-LED)

US market share ~6%. Strong value. Mini-LED models have many dimming zones but less refined zone control than premium brands — blooming is more visible.

| Rank | Mode | Backlight | Local Dimming | Post-Processing | Color Accuracy | **FrameArt Verdict** |
|---|---|---|---|---|---|---|
| ✅ 1st | **Movie** | Low–Med | Medium | Minimal | Accurate, warm | **Best pick.** Closest to a neutral baseline on TCL. Disable any remaining motion smoothing. |
| ⚠️ 2nd | **Standard** | Med–High | Medium | Moderate | Boosted | Acceptable but TV applies noticeable sharpening and color boost. |
| ⚠️ 3rd | **Game** | High | Low–Off | Minimal | Neutral | Reduces local dimming too aggressively — blacks look gray. |
| ❌ 4th | **Sports** | High | High | Heavy (motion boost) | Boosted | Motion processing and brightness boost fight the app's static art display. |
| ❌ 5th | **Dynamic** | Max | Max | Max | Over-saturated | Worst — max backlight, max processing, max color boost. |

**Key settings:**
- **Local Dimming** → Medium (TCL's zone control blooms more than Samsung/Sony — Low may be better for white mattes on black)
- **HDMI Mode** → Enhanced (required for 4K HDR)
- **LED Motion Clarity / Action Smoothing** → OFF
- **Natural Cinema** → OFF
- **Contrast Enhancement** → OFF
- **HDMI Black Level** → Low (Limited)

> ℹ️ TCL Roku TVs and Google TVs have slightly different menu names, but the underlying modes are the same.

---

## 5. Hisense (ULED / Mini-LED)

US market share ~5%. Similar panel tech to TCL but with "Hi-View Engine" processing. Filmmaker Mode is available on newer models and is the clear winner.

| Rank | Mode | Backlight | Local Dimming | Post-Processing | Color Accuracy | **FrameArt Verdict** |
|---|---|---|---|---|---|---|
| ✅ 1st | **Filmmaker** | User-set | Accurate | All off | Best | **Best pick.** Disables Hi-View Engine processing entirely. Your pipeline has full control. |
| ✅ 2nd | **Theater / Cinema** | Low–Med | Medium–High | Minimal | Accurate, warm | Good alternative on models lacking Filmmaker Mode. |
| ⚠️ 3rd | **Standard** | Med–High | Medium | Moderate | Boosted | AI Picture enhancement may adjust brightness dynamically — conflicts with ambient engine. |
| ⚠️ 4th | **Game** | High | Low | Minimal | Neutral | Unnecessary. Reduced local dimming weakens blacks. |
| ❌ 5th | **Dynamic** | Max | Max | Heavy | Over-saturated | Same problems as every brand's Dynamic mode — everything maxed, colors garish. |
| ❌ 6th | **Vivid** | Max | Max | Max | Over-saturated | Worst — designed for showroom floors, not art display. |

**Key settings:**
- **Local Dimming** → Medium
- **AI Picture** → OFF (dynamic scene analysis conflicts with the app's ambient filter)
- **MEMC / Motion Enhancement** → OFF
- **HDMI Format** → Enhanced
- **Noise Reduction** → OFF (no noise to reduce in a rendered UI)
- **HDMI Black Level** → Low (Limited)

---

## Brand Ranking for FrameArt (Best to Worst)

| Rank | Brand | Panel Tech | Why |
|---|---|---|---|
| 🥇 | **LG OLED** | OLED (per-pixel) | True black from the app's black overlay. No backlight blooming. Best color accuracy in ISF/Filmmaker mode. |
| 🥈 | **Sony Bravia** | Mini-LED / OLED | Excellent calibration in Cinema/Custom mode. Premium local dimming. Some OLED models available. |
| 🥉 | **Samsung** | QLED / Neo QLED | Good Filmmaker Mode. Zone-based dimming is solid on Neo QLED but can bloom around matte borders. |
| 4th | **Hisense** | ULED Mini-LED | Filmmaker Mode works well. Zone control is decent for the price. |
| 5th | **TCL** | QLED / Mini-LED | Best value, but coarser local dimming causes more visible blooming. Movie mode is the safest bet. |

---

## Universal Anti-Patterns (All Brands)

These TV features **always conflict** with FrameArt and should be disabled:

| Feature | Why It Hurts |
|---|---|
| **Eco / Ambient Brightness Sensor** | Double-dims with the app's own `AmbientController` |
| **Dynamic Contrast** | Crushes the subtle brightness range (0.3–1.0) the app uses |
| **Motion Smoothing** | Adds artifacts on crossfade transitions between artwork |
| **AI Sharpening / Reality Creation** | Adds halos around `MatteOverlay` borders |
| **Dynamic Tone Mapping (HDR)** | Reshapes the brightness curve the `CIExposureAdjust` filter produces |
| **Auto Picture Mode** | May switch modes unexpectedly based on content detection |
| **Energy Saving / Eco Mode** | Reduces backlight unpredictably, conflicting with the app's software dimming |

---

## Debugging the Aqara FP2 Sensor in the Simulator

The Aqara FP2 is a mmWave sensor that provides lux (ambient light) and presence (occupancy) data via HomeKit. Since the tvOS Simulator has no HomeKit runtime, sensor data must be injected through the app's built-in debug overrides.

### Data Flow

```
Aqara FP2 → HomeKit → HomeKitBridge → SensorAmbientEngine → AmbientController → AppState → UI
                              ↑                                       ↑
                     .currentLux()                          .debugLuxOverride
                     .isOccupied()                          .debugPresenceOverride
```

`SensorAmbientEngine` reads lux via `HomeKitBridge.currentLux()` and presence via `HomeKitBridge.isOccupied()`. When `debugLuxOverride` or `debugPresenceOverride` is set on `AppState`, `AmbientController` pushes the value into the engine, which uses it in place of the live HomeKit reading. Because the presence override is applied *inside* the engine, it drives the absence timer and the eco-mode decision exactly as a real vacancy would.

**Sensor reads are scoped to a room.** `HomeKitBridge` only queries accessories in its `selectedRoomName`, so a room must be chosen in **Settings → Sensor Setup → Sensor Room** before lux or occupancy return anything. `AmbientController` copies `AppState.selectedRoomName` into the bridge on start, on entering sensor mode, and whenever the selection changes. With no room selected the bridge finds no accessories, lux and occupancy both read `nil`, and sensor mode falls back to the time-of-day curve with presence pinned on.

**Only sensor-bearing rooms are listed.** `discoverSensorRooms()` walks every accessory looking for `HMCharacteristicTypeCurrentLightLevel` and `HMCharacteristicTypeOccupancyDetected`, and the picker offers only rooms exposing at least one. Rooms containing nothing but lightbulbs are hidden, since selecting one would silently leave sensor mode inert. Each row states what the room can supply, because a partial setup degrades in a specific way:

| Room sensors | Behaviour |
|---|---|
| Ambient light + presence | Full sensor mode |
| Ambient light only | Brightness tracks lux; with no occupancy reading the room counts as permanently occupied, so eco mode never triggers |
| Presence only | Eco mode works, but brightness follows the time-of-day curve |

A room that is currently selected but no longer reports a sensor stays visible in the list so the stale selection can be seen and cleared.

**Lux is polled, presence is pushed.** Ambient light changes gradually, so lux is sampled on a 30-second poll. Presence is a binary event, so instead of polling, `AmbientController` registers for HomeKit change notifications via `HomeKitBridge.startOccupancyMonitoring(onChange:)` (which calls `HMCharacteristic.enableNotification(true)` on the selected room's occupancy sensors and listens through `HMAccessoryDelegate`). The display reacts the instant someone enters or leaves — no polling latency. The 30-second poll remains as a fallback. Once the room is reported vacant, the **5-minute** presence timeout (`presenceTimeout = 300s`) must elapse before eco mode activates — unless the room is also dark (below `darkRoomLuxThreshold = 5` lux), which skips the wait.

**Presence outranks darkness.** Both eco triggers require a *confirmed vacancy*. A dark room with someone in it is a person watching the frame with the lights off, so the display stays lit at the configured floor instead of blanking on them.

### Eco Mode

Eco mode is the environmental *trigger*; the **Settings → Eco Mode** switch decides whether the frame acts on it. The engines never blank the display themselves — they report `shouldEcoMode` alongside the untouched ambient brightness, and `AmbientController.applyEco` resolves the user's `ecoModeEnabled` preference:

| Switch | Display in an empty room | Apple TV |
|---|---|---|
| **Off** (default) | Artwork stays up, holding the configured **Dimmest** brightness | Kept awake |
| **On** | Fades to black | Allowed to sleep |

> ⚠️ **Eco Mode on powers most TVs off.** Releasing the idle timer lets tvOS suspend the app; the Apple TV then drops the HDMI signal and consumer sets follow by powering down. The app is suspended at that point, so the presence sensor can no longer wake it — the frame stays off until someone picks up the remote. With the switch off, `isIdleTimerDisabled` stays `true` so presence brings the artwork straight back.

To stop the frame going dark, leave **Eco Mode** off. Ambient brightness and colour temperature keep working; only the blanking is disabled.

### Using Debug Overrides in the Simulator

1. **Enable Debug Mode** — In Settings, toggle the "Debug Mode" switch at the bottom. This activates the `DebugOverlayView` in the top-right corner of the gallery.

2. **Set Ambient Mode to Sensor** — In Settings, change the Ambient Mode picker to "Sensor". This activates `SensorAmbientEngine` via `AmbientController.switchMode(to: .sensor)`.

3. **Adjust Lux** — Use the ± buttons in the debug overlay to set `debugLuxOverride`. The engine maps lux to a normalized ramp fraction, then rescales it into the **Brightness Range** configured in Settings (default floor 15%, ceiling 100%). With the default range:

   | Lux | Brightness | Scene |
   |-----|------------|-------|
   | 0 (occupied) | 0.15 (floor) | Very dark room |
   | 50 | 0.36 | Dim room |
   | 200 | 0.63 | Normal indoor |
   | 600 | 0.88 | Well-lit room |
   | 1000+ | 1.00 (ceiling) | Bright / daylight |

   Change the **Dimmest** / **Brightest** pickers in Settings → Brightness Range to reshape the floor and ceiling. The display never drops below the floor; only **Eco Mode** goes lower, and only when it is switched on.

4. **Toggle Presence** — Tap "Simulate No Presence" in the debug overlay to set `debugPresenceOverride = false`. After the 5-minute presence timeout (`presenceTimeout = 300s`), the eco trigger fires; the screen only blanks if **Eco Mode** is on. Tap "Simulate Presence" to restore.

5. **Dark Room Eco Trigger** — With presence simulated *off*, set lux below 5 (`darkRoomLuxThreshold`) to trigger eco mode immediately, simulating lights-off in an empty room. Lux alone will not do it: presence must be absent first.

6. **Reset** — Tap "Reset Overrides" to clear both `debugLuxOverride` and `debugPresenceOverride`, returning to live sensor data (which will be `nil` in the Simulator, falling back to time-of-day curves).

### Simulator Limitations

- **No HomeKit runtime** — `HomeKitBridge.currentLux()` and `.isOccupied()` return `nil`. The engine falls back to time-of-day brightness unless debug overrides are set.
- **No HomeKit Accessory Simulator** — Apple deprecated the standalone HomeKit Accessory Simulator. There is no way to simulate real HomeKit accessories in the tvOS Simulator.
- **Presence timeout is real-time** — The 5-minute absence timeout runs on wall-clock time. For faster testing, simulate no presence *and* set lux below 5 to trigger eco mode instantly via the dark-room path instead of waiting for the presence timeout.
