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
- **Quiet and fast.** A clear match unlocks after 3 camera frames, and the password is checked while the camera is still looking. The notch widens on the lock screen: a padlock on the left, turning rings on the right while it checks. A match turns the rings into a green tick, and the padlock springs open when the Mac really unlocks. If it isn't you, the padlock shakes. You also feel it if your finger is on the trackpad. The design is explained in [docs/UNLOCK-DESIGN.md](docs/UNLOCK-DESIGN.md).
- **Works in dim light.** In a dark room FaceLock keeps looking for up to 10 seconds (or 40 reads of your face) while the camera adjusts, then unlocks on a match. In pitch dark the camera can't see you, so use Touch ID.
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
                                    at least 4 of 6 reads ≥ 0.60 ──► unlock (any light; stops after 40 reads)
unlock = verify the saved password with OpenDirectory, then type it into Apple's own lock screen
```

| Piece | File |
|---|---|
| Scoring, registration and unlock decisions (pure, tested) | [`Logic.swift`](Sources/facelock/Logic.swift) |
| Camera, Vision landmarks, face alignment and SFace | [`FaceCapture.swift`](Sources/facelock/FaceCapture.swift) |
| Face-recognition model (Core ML) and its converter | [`Model/`](Model) |
| Lock-screen watcher and password typing | [`Agent.swift`](Sources/facelock/Agent.swift) |
| Showing the notch status on the lock screen | [`LockIsland.swift`](Sources/facelock/LockIsland.swift) |
| Padlock, rings and tick | [`IslandView.swift`](Sources/facelock/IslandView.swift) |
| Secure Enclave encryption and the saved face and password | [`Vault.swift`](Sources/facelock/Vault.swift) |
| Menu-bar app and registration panel (SwiftUI) | [`App.swift`](Sources/facelock/App.swift) |
| Testing other people's faces | [`FaceTest.swift`](Sources/facelock/FaceTest.swift) |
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

1. **Register your face.** Approve with Touch ID or your password, look straight ahead, then follow the ring as it asks you to turn your head.
2. **Save your Mac password.** It's checked against your account, then encrypted together with your face under a Secure Enclave key.
3. **Add your usual lighting.** In a dark room, or anywhere unlocking is slow, open the panel and choose **Add this lighting**. One registration in good light scores poorly in the dark: the owner went from about 0.60 to 0.82–0.89 with the dark room added, measured in one sitting, so expect a little less day to day. Turn off Edge Light first: macOS doesn't show it on the lock screen. (**Register again** is different: it erases your face and every lighting, and asks before it does.)
4. **Allow Accessibility** when macOS asks, so FaceLock can type into the lock screen. Then quit and reopen FaceLock, because macOS only applies the permission after a restart.

Each time FaceLock starts, usually once per login, it asks for Touch ID or your password before it turns face unlock on. If you cancel, open the panel and choose **Turn on face unlock**.

**Signing:** `make-app.sh` signs with a certificate named `FaceLock Local Signing` if your keychain has one. That keeps the Camera and Accessibility permissions across rebuilds. Without it the app is signed ad hoc, and macOS asks for the permissions again after every build.

Run the tests with:

```bash
swift build && .build/debug/facelock selftest
```

## Test other people's faces

Right-click the FaceLock icon in the menu bar and choose **Test Other Faces…**. Ask someone first, then have them look at the camera for a few seconds. FaceLock runs the lock screen's own rule on them and shows their best score and whether they would have got in. You can also test a photo or video of yourself. Only the nickname and scores are saved, in `~/Library/Application Support/facelock/face-tests.json`, never pictures or face data.

Close relatives are the hardest test. A handful of people can reveal a problem, but can't prove a low false-match rate: with 10 people kept out, the true rate could still be up to 26%. Test again after registering again or adding a lighting.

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

- Face data and the saved password never leave the Mac. They're encrypted with AES-GCM under a key created in the Secure Enclave, which only works after Touch ID or your password.
- Registering a face also needs Touch ID or your password, so someone at your unlocked Mac can't add theirs.
- The face and password are sealed in one file. A swapped-in face can't unlock anything without your password.
- The app runs with macOS's hardened runtime, which stops other programs injecting code into it or reading its memory.
- A match needs more than half of the recent reads, and a scan stops after 40 reads, so a stranger gets fewer chances.
- Only the built-in camera is used, so a virtual or USB camera can't feed it a video.
- FaceLock stops after 5 failed face attempts, after 2 failed typing attempts, and if you haven't unlocked with Touch ID or your password in 48 hours. It starts again after the next normal unlock.
- The password is checked with OpenDirectory before it's typed, and FaceLock re-checks that the screen is still locked before every key press.
- After a restart, FileVault needs your password once, as it does for Touch ID.

Known limits:

- While FaceLock is running, your password stays in its memory so it can type it at the lock screen. Other apps can't read it, but an administrator (root) who has turned off macOS's protections could.
- There is no liveness check, so a good photo or video of you can unlock the Mac. A colour-flash check was built and dropped because its light was hidden behind the lock screen.
- The status on the lock screen uses a private macOS layer (SkyLight), as in [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow). Tested on macOS 27.3. A macOS update could stop it showing; unlocking doesn't depend on it.
- In dim light FaceLock also reads lower-quality frames (Vision quality 0.1 and up instead of 0.2). The 0.60 cut-off still applies to the median of 6 reads.
- The match cut-off (0.60) was set from the owner's own scores: 0.94 right after registering, then 0.60 to 0.84 over the following days. It hasn't been tested against other people's faces on this camera, so the false-match rate is unknown.
- People who look like you are more likely to match, especially twins, siblings and children. Apple gives the same warning for Face ID.
- OpenCV hasn't published what SFace was trained on ([issue 323](https://github.com/opencv/opencv_zoo/issues/323)), so how well it works for different groups of people isn't known.

Use it where that trade-off is fine for you, not on a Mac that guards something critical.

## Uninstall

```bash
/Applications/FaceLock.app/Contents/MacOS/facelock login-item off
pkill -f FaceLock.app; rm -rf /Applications/FaceLock.app "$HOME/Library/Application Support/facelock"
```

Then remove FaceLock from **System Settings → Privacy & Security → Accessibility** and **Camera**.

## Roadmap

- A check that tells a real face from a photo or video.
- Face unlock for `sudo` (PAM).

---

<div align="center">
<sub>Built by <a href="https://github.com/Alistair77">Alistair77</a>. Not affiliated with Apple. Face ID, MacBook and macOS are trademarks of Apple Inc.</sub>
</div>
