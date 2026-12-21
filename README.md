<div align="center">

<img src="Icon/AppIcon.png" width="168" alt="FaceLock icon: a smiling face with a keyhole nose inside scan brackets" />

# FaceLock

**Face unlock for the MacBook lock screen, using the built-in camera.**<br>
Wake your Mac, look at it, and it unlocks. Touch ID and your password keep working exactly as before.

[![macOS](https://img.shields.io/badge/macOS-14%2B-161b22?style=for-the-badge&labelColor=0d1117&logo=apple&logoColor=e6edf3)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-6-161b22?style=for-the-badge&labelColor=0d1117&logo=swift&logoColor=F05138)](Package.swift)
[![On-device](https://img.shields.io/badge/Face%20data-on%20device-161b22?style=for-the-badge&labelColor=0d1117&logo=icloud&logoColor=2FD996)](#security)
[![License](https://img.shields.io/badge/License-MIT-161b22?style=for-the-badge&labelColor=0d1117)](LICENSE)

</div>

---

## What it does

- **Unlocks the real macOS lock screen.** Lock with Control-Command-Q, or close the lid. Then press any key or open the lid, look at the screen, and you're in, in about two seconds.
- **Face first, then Touch ID, then password.** FaceLock only adds a step on top. If your face isn't recognised, nothing changes and the usual login works as it always has.
- **Quiet and fast.** A clear match unlocks after 3 camera frames, and the password is checked while the camera is still looking. Nothing is drawn on the lock screen (macOS 27 draws it above every app window), so the feedback is the camera light, a soft trackpad tap and the unlock itself.
- **Works in dim light.** In a dark room FaceLock keeps looking for up to 10 seconds while the camera adjusts, then unlocks on a match. In pitch dark the camera can't see you, so use Touch ID. The screen can't light your face, because no app window shows above the lock screen.
- **Registers your face from a notch panel.** It gives a live camera preview and a ring that fills as you look straight ahead, then turn left, right, up and down.

## Screenshots

<div align="center">
<table>
<tr>
<td align="center"><img src="docs/panel-register.png" width="250" alt="Registration: the ring fills green as you turn, with the next direction in yellow" /></td>
<td align="center"><img src="docs/panel-password.png" width="250" alt="After registering: a field to save your Mac password once" /></td>
<td align="center"><img src="docs/panel-ready.png" width="250" alt="Ready: test unlock succeeded and lock screen face unlock is on" /></td>
</tr>
<tr>
<td align="center"><sub><b>Register</b>: follow the ring as it fills</sub></td>
<td align="center"><sub><b>Save password</b>: once, encrypted on the Mac</sub></td>
<td align="center"><sub><b>Ready</b>: face unlock is on</sub></td>
</tr>
</table>
<sub>The panel drops from the notch. In these images the live camera feed is replaced by a silhouette; they're rendered from the real view with <code>facelock screenshots docs</code>.</sub>
</div>

## How it works

```
key press / lid open ──► camera (built-in only) ──► Vision: face, pose, landmarks ──► SFace identity
                                                          │
                                    median of 6 reads ≥ 0.60 ──► unlock (any light; dim light takes longer)
unlock = verify the saved password with OpenDirectory, then type it into Apple's own lock screen
```

| Piece | File |
|---|---|
| Scoring, registration and unlock decisions (pure, tested) | [`Logic.swift`](Sources/facelock/Logic.swift) |
| Camera, Vision landmarks, face alignment and SFace | [`FaceCapture.swift`](Sources/facelock/FaceCapture.swift) |
| Face-recognition model (Core ML) and its converter | [`Model/`](Model) |
| Lock-screen watcher, notch indicator, password typing | [`Agent.swift`](Sources/facelock/Agent.swift) |
| Secure Enclave encryption for face data and password | [`Vault.swift`](Sources/facelock/Vault.swift) |
| Menu-bar app and registration panel (SwiftUI) | [`App.swift`](Sources/facelock/App.swift) |
| Commands and self-test | [`main.swift`](Sources/facelock/main.swift) |

macOS doesn't let apps add a new unlock method to the lock screen. FaceLock is a background app that does what you would do: it types your password, but only after your face matches. Why this route was chosen over authorization plugins, and how real Face ID works, is in [docs/RESEARCH.md](docs/RESEARCH.md).

## Requirements

- A Mac with a built-in camera, running macOS 14 or later (built and tested on a MacBook Air).
- The Swift toolchain. Command Line Tools are enough; Xcode isn't needed.

## Install

```bash
git clone https://github.com/Alistair77/FaceID-for-MacBook-macOS.git
cd FaceID-for-MacBook-macOS
./make-app.sh            # builds, signs and installs /Applications/FaceLock.app
/Applications/FaceLock.app/Contents/MacOS/facelock login-item on   # start at login
```

Then, in the panel that drops from the notch:

1. **Register your face.** Look straight ahead, then follow the ring as it asks you to turn your head.
2. **Save your Mac password.** It's checked against your account, then encrypted with a Secure Enclave key.
3. **Allow Accessibility** when macOS asks, so FaceLock can type into the lock screen. Then quit and reopen FaceLock, because macOS only applies the permission after a restart.

**Signing:** `make-app.sh` signs with a certificate named `FaceLock Local Signing` if your keychain has one. That keeps the Camera and Accessibility permissions across rebuilds. Without it the app is signed ad hoc, and macOS asks for the permissions again after every build.

Run the tests with:

```bash
swift build && .build/debug/facelock selftest
```

## Face recognition

Each frame, Vision finds the eyes, nose tip and mouth corners. FaceLock rotates and scales the face onto the same 112 × 112 template the model was trained on, and **SFace** turns it into 128 numbers that describe who you are. A match is the cosine similarity between those numbers and your registered face.

The model is OpenCV Zoo's SFace, converted to Core ML by [`Model/convert-sface.py`](Model/convert-sface.py). The converted model gives the same output as the original ONNX network (cosine 0.99999). It's included in the repo, so no download or Python is needed to build. It's licensed Apache-2.0, see [`Model/LICENSE-SFace`](Model/LICENSE-SFace).

## Security

Be honest with yourself about what this is. **It is not as secure as Face ID.** Face ID uses an infrared dot projector and a depth camera. A MacBook only has a colour camera.

| | FaceLock | Face ID |
|---|---|---|
| Sensors | Colour webcam | IR dot projector, IR camera, flood illuminator |
| Photo or video of you | **Can unlock** (no liveness check) | Rejected |
| Recognition model | [SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface) (MobileFaceNet, 99.4% on LFW), on the Neural Engine | Neural network in the Secure Enclave |
| Where face data lives | On the Mac, encrypted with a Secure Enclave key | Secure Enclave |

What protects you:

- Face data and the saved password never leave the Mac. They're encrypted with AES-GCM under a key created in the Secure Enclave.
- Only the built-in camera is used, so a virtual or USB camera can't feed it a video.
- FaceLock stops after 5 failed face attempts, after 2 failed typing attempts, and if you haven't unlocked with Touch ID or your password in 48 hours. It starts again after the next normal unlock.
- The password is checked with OpenDirectory before it's typed, and FaceLock re-checks that the screen is still locked before every key press.
- After a restart, FileVault needs your password once, as it does for Touch ID.

Known limits:

- Any program running under your user account could ask the Secure Enclave key to decrypt the saved password, the same exposure as a login-keychain item.
- There is no liveness check, so a good photo or video of you can unlock the Mac. A colour-flash check was built and dropped: it needs the screen to light your face, and macOS 27 draws the lock screen above every app window, even at the highest window level.
- In dim light FaceLock also reads lower-quality frames (Vision quality 0.1 and up instead of 0.2). The 0.60 cut-off still applies to the median of 6 reads.
- The match cut-off (0.60) was set from the owner's own scores (0.94 at the lock screen) and hasn't yet been tested against other people's faces on this camera.

Use it where that trade-off is fine for you, not on a Mac that guards something critical.

## Uninstall

```bash
/Applications/FaceLock.app/Contents/MacOS/facelock login-item off
pkill -f FaceLock.app; rm -rf /Applications/FaceLock.app "$HOME/Library/Application Support/facelock"
```

Then remove FaceLock from **System Settings → Privacy & Security → Accessibility** and **Camera**.

## Roadmap

- A liveness check that works within macOS's lock-screen limits.
- Face unlock for `sudo` (PAM).

---

<div align="center">
<sub>Built by <a href="https://github.com/Alistair77">Alistair77</a>. Not affiliated with Apple. Face ID, MacBook and macOS are trademarks of Apple Inc.</sub>
</div>
