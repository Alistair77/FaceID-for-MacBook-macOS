<div align="center">

<img src="Icon/AppIcon.png" width="148" alt="FaceLock icon: a smiling face with a keyhole nose inside scan brackets" />

# FaceLock

### Look at your Mac. It unlocks.

Face unlock for the MacBook lock screen, with the camera it already has,<br>
and a little character who's pleased to see you.

[![Download for Mac](https://img.shields.io/badge/Download_for_Mac-FaceLock.dmg-2FD996?style=for-the-badge&logo=apple&logoColor=0d1117&labelColor=9EE0FA)](https://github.com/Alistair77/FaceID-for-MacBook-macOS/releases/latest/download/FaceLock.dmg)

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-161b22?style=for-the-badge&labelColor=0d1117&logo=apple&logoColor=e6edf3)](#get-started)
[![Swift 6](https://img.shields.io/badge/Swift-6-161b22?style=for-the-badge&labelColor=0d1117&logo=swift&logoColor=F05138)](Package.swift)
[![Face data stays on your Mac](https://img.shields.io/badge/Face%20data-stays%20on%20your%20Mac-161b22?style=for-the-badge&labelColor=0d1117&logo=lock&logoColor=2FD996)](#is-it-safe)
[![MIT License](https://img.shields.io/badge/License-MIT-161b22?style=for-the-badge&labelColor=0d1117)](LICENSE)

<img src="docs/unlock.gif" width="900" alt="Three unlocks side by side: a smiley, a dragon and a knight each look at you, turn into spinning rings, become a green tick, then come back to celebrate. The dragon breathes a small flame and the knight lifts his visor." />

[Get started](#get-started) · [Choose your look](#choose-your-look) · [Is it safe?](#is-it-safe) · [How it works](#how-it-works) · [Questions](#questions)

</div>

---

| | |
|---|---|
| **Fast** | Typically 1.4 seconds from touching a key to a match (middle of 30 unlocks on one MacBook Air) |
| **Yours** | 20 characters, 3 styles, glasses and beards, all in one window |
| **Private** | Your face and password are encrypted on your Mac and never leave it. The camera is only on while it's needed |
| **Never in the way** | Touch ID and your password work exactly as before |
| **Made for MacBooks** | Apple silicon and Intel, MacBook Air and MacBook Pro from 2018 on |
| **Works in dim light** | Teach it your dark room once, and it knows you there too |

> [!IMPORTANT]
> **FaceLock is a convenience, not a replacement for Face ID.** A MacBook has no depth camera, so a good photo or video of you can unlock it. [What that means for you](#is-it-safe).

## Get started

1. **[Download FaceLock](https://github.com/Alistair77/FaceID-for-MacBook-macOS/releases/latest/download/FaceLock.dmg)** and open it.
2. **Drag FaceLock onto Applications**, then open it from there.
3. **Follow the steps on screen**: show it your face, enter your Mac password once, and turn on one switch in System Settings.

> [!NOTE]
> **The first time, your Mac will say it can't check FaceLock.** That's because it isn't registered with Apple yet. Click **Done**, open **System Settings → Privacy & Security**, scroll down to "FaceLock was blocked" and click **Open Anyway**. You only do this once.

<div align="center">
<table>
<tr>
<td align="center"><img src="docs/panel-welcome.png" width="200" alt="Welcome: your character and a Get Started button" /></td>
<td align="center"><img src="docs/panel-register.png" width="200" alt="Registering: the left side of the ring is green and the right side glows, with the words Now turn right" /></td>
<td align="center"><img src="docs/panel-password.png" width="200" alt="One last thing: a field for your Mac password" /></td>
<td align="center"><img src="docs/panel-ready.png" width="200" alt="Face Unlock is on, with rows to test it, add a lighting, choose your look or register again" /></td>
</tr>
<tr>
<td align="center"><sub><b>1. Say hello</b></sub></td>
<td align="center"><sub><b>2. Show it your face</b></sub></td>
<td align="center"><sub><b>3. Save your password, once</b></sub></td>
<td align="center"><sub><b>4. Lock your Mac and look</b></sub></td>
</tr>
</table>
<sub>The camera picture is replaced by a silhouette in these images.</sub>
</div>

Lock with Control-Command-Q or close the lid. Then press any key, or open the lid, and look at the screen.

<details>
<summary><b>Every setup step, explained</b></summary>

1. **Register your face.** Approve with Touch ID or your password, look straight ahead, then follow the ring as it asks you to turn your head.
2. **Save your Mac password.** It's checked against your account, then encrypted together with your face under a Secure Enclave key.
3. **Add your usual lighting.** In a dark room, or anywhere unlocking is slow, open the panel and choose **Add This Lighting**. One registration in good light scores poorly in the dark: the owner went from about 0.60 to 0.82–0.89 with the dark room added, measured in one sitting, so expect a little less day to day. Turn off Edge Light first: macOS doesn't show it on the lock screen. (**Register Again** is different: it erases your face and every lighting, and asks before it does.)
4. **Allow Accessibility**, so FaceLock can type into the lock screen. The panel opens the right page in System Settings; turn on the FaceLock switch there. FaceLock then reopens by itself, because macOS only applies the permission to a fresh start.
5. **Lock your Mac and look at it.** You can turn **Open at Login** on or off in the panel at any time.

Each time FaceLock starts, usually once per login, it asks for Touch ID or your password before it turns face unlock on. If you cancel, open the panel and choose **Turn On**.

</details>

### Which MacBooks work?

| | |
|---|---|
| **MacBook Air** | 2018 and later |
| **MacBook Pro** | 2018 and later |
| **macOS** | 14 Sonoma or later |
| **Chips** | Apple silicon and Intel, in the same download |
| **Not supported** | MacBooks from before 2018, because they can't run macOS 14, and Macs without a built-in camera |

It's been tested on one MacBook Air with Apple silicon and macOS 27.3. The Intel version hasn't been run on an Intel Mac yet. If it behaves differently on yours, please [open an issue](https://github.com/Alistair77/FaceID-for-MacBook-macOS/issues).

<details>
<summary><b>Build it yourself instead</b></summary>

You need Apple's free Command Line Tools (`xcode-select --install`), not Xcode.

```bash
git clone https://github.com/Alistair77/FaceID-for-MacBook-macOS.git
cd FaceID-for-MacBook-macOS
./make-app.sh
```

That builds and installs it for your Mac. `./make-app.sh dmg` makes the download for every MacBook.

**Signing:** `make-app.sh` signs with a certificate named `FaceLock Local Signing` if your keychain has one. That keeps the Camera and Accessibility permissions across rebuilds. Without it the app is signed ad hoc, and macOS asks for the permissions again after every build.

</details>

## Choose your look

Everything is in one window. Point at a character and it moves. Click it and it's yours: the unlock plays beside the grid, and there's nothing to save. The arrow keys work too.

<div align="center">
<img src="docs/picker.png" width="800" alt="The Choose Your Look window: a live preview with Disc, Blur and Notch below it, glasses and beard checkboxes, and a grid of 20 characters with Dragon selected" />
</div>

Each one has its own way of moving. Ears flop, antennae sway, the dragon breathes a small flame, and the knight only lifts his visor once your Mac is really unlocked. If it isn't you, they shake their heads.

**Three places to put it**

<div align="center">
<img src="docs/styles.png" width="800" alt="The three styles: Disc, a cat on a black circle; Blur, the cat on a soft shadow; Notch, an open padlock and a green tick either side of the notch" />
</div>

| Disc | Blur | Notch |
|---|---|---|
| Bold, in the middle of the screen | The same, on a soft shadow that melts into your wallpaper | Small and quiet, with a padlock that springs open |

Open it by right-clicking the FaceLock icon in the menu bar and choosing **Choose Your Look…**, or from the button in the FaceLock panel. If you use Reduce Motion, everything fades instead of moving.

## Is it safe?

It's safe enough for a Mac at home or at your desk. It isn't right for one that guards something critical, because **it is not as secure as Face ID**:

| | FaceLock | Face ID |
|---|---|---|
| Sensors | Colour webcam | IR dot projector, IR camera, flood illuminator |
| Photo or video of you | **Can unlock** (no liveness check) | Rejected |
| Recognition model | [SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface) (MobileFaceNet, 99.4% on LFW), on the Neural Engine | Neural network in the Secure Enclave |
| Where face data lives | On the Mac, encrypted with a Secure Enclave key | Secure Enclave |

**What protects you**

- Face data and the saved password never leave the Mac. They're encrypted with AES-GCM under a key created in the Secure Enclave, which only works after Touch ID or your password.
- Registering a face also needs Touch ID or your password, so someone at your unlocked Mac can't add theirs.
- The face and password are sealed in one file. A swapped-in face can't unlock anything without your password.
- The app runs with macOS's hardened runtime, which stops other programs injecting code into it or reading its memory.
- A match needs more than half of the recent reads, and a scan stops after 40 reads, so a stranger gets fewer chances.
- Only the built-in camera is used, so a virtual or USB camera can't feed it a video.
- FaceLock stops after 5 failed face attempts, after 2 failed typing attempts, and if you haven't unlocked with Touch ID or your password in 48 hours. It starts again after the next normal unlock.
- The password is checked with OpenDirectory before it's typed, and FaceLock re-checks that the screen is still locked before every key press.
- After a restart, FileVault needs your password once, as it does for Touch ID.

<details>
<summary><b>Known limits, in full</b></summary>

- While FaceLock is running, your password stays in its memory so it can type it at the lock screen. Other apps can't read it, but an administrator (root) who has turned off macOS's protections could.
- There is no liveness check, so a good photo or video of you can unlock the Mac. A colour-flash check was built and dropped because its light was hidden behind the lock screen.
- The status on the lock screen uses a private macOS layer (SkyLight), as in [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow). Tested on macOS 27.3. A macOS update could stop it showing; unlocking doesn't depend on it.
- In dim light FaceLock also reads lower-quality frames (Vision quality 0.1 and up instead of 0.2). The 0.60 cut-off still applies to the median of 6 reads.
- The match cut-off (0.60) was set from the owner's own scores: 0.94 right after registering, then 0.60 to 0.84 over the following days. It hasn't been tested against other people's faces on this camera, so the false-match rate is unknown.
- People who look like you are more likely to match, especially twins, siblings and children. Apple gives the same warning for Face ID.
- OpenCV hasn't published what SFace was trained on ([issue 323](https://github.com/opencv/opencv_zoo/issues/323)), so how well it works for different groups of people isn't known.

</details>

## How it works

```mermaid
flowchart LR
    A[Key press or lid open] --> B[Built-in camera]
    B --> C[Find the face]
    C --> D[Compare with yours]
    D -->|Match| E[Check the saved password]
    E --> F[Type it into the lock screen]
    D -->|No match| G[Touch ID or password]
```

macOS doesn't let apps add a new way to unlock. So FaceLock does what you would do: it types your password, but only after your face matches. Why this route was chosen, and how the real Face ID works, is in [docs/RESEARCH.md](docs/RESEARCH.md).

<details>
<summary><b>Face recognition</b></summary>

Each frame, Vision finds the eyes, nose tip and mouth corners. FaceLock rotates and scales the face onto the same 112 × 112 template the model was trained on, and **SFace** turns it into 128 numbers that describe who you are. A match is the cosine similarity between those numbers and your registered face.

The model is OpenCV Zoo's SFace, converted to Core ML by [`Model/convert-sface.py`](Model/convert-sface.py). The converted model gives the same output as the original ONNX network (cosine 0.99999). It's included in the repo, so no download or Python is needed to build. It's licensed Apache-2.0, see [`Model/LICENSE-SFace`](Model/LICENSE-SFace).

</details>

<details>
<summary><b>Where everything lives in the code</b></summary>

| Piece | File |
|---|---|
| Scoring, registration and unlock decisions (pure, tested) | [`Logic.swift`](Sources/facelock/Logic.swift) |
| Camera, Vision landmarks, face alignment and SFace | [`FaceCapture.swift`](Sources/facelock/FaceCapture.swift) |
| Face-recognition model (Core ML) and its converter | [`Model/`](Model) |
| Lock-screen watcher and password typing | [`Agent.swift`](Sources/facelock/Agent.swift) |
| Secure Enclave encryption, saved face and password | [`Vault.swift`](Sources/facelock/Vault.swift) |
| Drawing above the lock screen | [`LockIsland.swift`](Sources/facelock/LockIsland.swift) |
| The characters and how they move | [`FaceLayers.swift`](Sources/facelock/FaceLayers.swift) |
| Disc and Blur, Notch, and what they share | [`CentreView.swift`](Sources/facelock/CentreView.swift), [`IslandView.swift`](Sources/facelock/IslandView.swift), [`UnlockView.swift`](Sources/facelock/UnlockView.swift) |
| The Choose Your Look window | [`Picker.swift`](Sources/facelock/Picker.swift) |
| The setup panel | [`Panel.swift`](Sources/facelock/Panel.swift) |
| Menu-bar app, and what the panel does | [`App.swift`](Sources/facelock/App.swift) |
| Testing other people's faces | [`FaceTest.swift`](Sources/facelock/FaceTest.swift) |
| Commands and self-test | [`main.swift`](Sources/facelock/main.swift) |

Run the tests with `swift build && .build/debug/facelock selftest`. The thinking behind the animation is in [docs/UNLOCK-DESIGN.md](docs/UNLOCK-DESIGN.md).

</details>

## Questions

<details>
<summary><b>Does my password still work?</b></summary>

Always, and so does Touch ID. FaceLock only adds a step in front of them. If it doesn't recognise you, or you quit it, your Mac behaves as it always has.
</details>

<details>
<summary><b>What about the dark?</b></summary>

FaceLock keeps looking for up to 10 seconds (or 40 reads of your face) while the camera adjusts. If unlocking is slow somewhere, open the panel there and choose <b>Add This Lighting</b>. In pitch dark the camera can't see you, so use Touch ID.
</details>

<details>
<summary><b>Will it unlock for someone else?</b></summary>

Right-click the FaceLock icon in the menu bar and choose **Test Other Faces…**. Ask someone first, then have them look at the camera for a few seconds. FaceLock runs the lock screen's own rule on them and shows their best score and whether they would have got in. You can also test a photo or video of yourself. Only the nickname and scores are saved, in `~/Library/Application Support/facelock/face-tests.json`, never pictures or face data.

Close relatives are the hardest test. A handful of people can reveal a problem, but can't prove a low false-match rate: with 10 people kept out, the true rate could still be up to 26%. Test again after registering again or adding a lighting.

</details>

<details>
<summary><b>How do I remove it?</b></summary>

```bash
/Applications/FaceLock.app/Contents/MacOS/facelock login-item off
pkill -f FaceLock.app; rm -rf /Applications/FaceLock.app "$HOME/Library/Application Support/facelock"
```

Then remove FaceLock from **System Settings → Privacy & Security → Accessibility** and **Camera**.

</details>

## Status

One person's project, built and tested on one MacBook Air with macOS 27.3. Other Macs, external displays and other people's faces haven't been tested much. Next on the list:

- Telling a real face from a photo or video.
- Face unlock for `sudo`.

---

<div align="center">
<sub>Built by <a href="https://github.com/Alistair77">Alistair77</a> · <a href="LICENSE">MIT License</a> · All characters are original drawings.<br>
Not affiliated with Apple. Face ID, Touch ID, MacBook and macOS are trademarks of Apple Inc.</sub>
</div>
