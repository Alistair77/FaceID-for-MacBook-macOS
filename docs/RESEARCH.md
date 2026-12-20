# Face ID for macOS: revised prompt and research brief

*Written 21 Dec 2026*

---

## Part 1: Revised prompt

> **Goal:** Build face unlock for my Mac that feels like Face ID on iPhone: I open the lid or wake the Mac, look at it, and it unlocks within about a second, with no typing.
>
> **Hard requirement:** It must be as secure as possible. Measure it against Face ID (false match rate of 1 in 1,000,000, resistant to photos, videos and masks), and don't call it "Face ID-grade" unless it actually is.
>
> **What I have:** A MacBook with its built-in FaceTime camera (colour only: no infrared, no depth sensor) and Touch ID. I also have an iPhone with real Face ID.
>
> **What I want from you:**
> 1. Explain how Apple's Face ID works: the sensors, the Secure Enclave, liveness and attention checks, and the error rates.
> 2. List which of those parts a Mac has and which it lacks, and what software can and cannot make up for.
> 3. Compare the realistic ways to build this, ranked by security and by how smooth it feels:
>    (a) using the iPhone's real Face ID to unlock the Mac,
>    (b) software-only face recognition with the Mac's webcam, plus liveness checks,
>    (c) an external infrared or depth camera.
> 4. Explain where it can plug into macOS: the lock screen, the login window, `sudo`, Keychain, and FileVault. Say plainly what Apple does not let third parties do.
> 5. Recommend one approach and lay out a phased build plan with a minimal first version, the threat model, a fallback so I never get locked out, and how to test it against photos, screen replays and fake (virtual) cameras.
>
> **Constraints:** Native Swift. Face data stays on the device, encrypted, and is never sent to a server. A password fallback always works. Don't weaken any macOS security settings (SIP, Gatekeeper).

---

## Part 2: Research findings

### Summary

- **Face ID's security comes from its hardware, not from clever software.** It uses an infrared dot projector, an infrared camera and the Secure Enclave. A MacBook's webcam has none of these, so **software alone cannot match Face ID's security** with this camera. Microsoft reached the same conclusion: Windows Hello face login will not work with a plain colour webcam and needs an infrared camera.
- **You can still get real Face ID security on a Mac today, by using the Face ID on your iPhone.** The iPhone does the face check and then unlocks the Mac over Bluetooth, much like Apple Watch Unlock. An existing app called [Unlox](https://apps.apple.com/gb/app/unlox/id1313188193) already does this, and we could build our own.
- **A webcam-only face unlock is possible and can feel very smooth.** But it would be a convenience feature, roughly as strong as a short passcode against a determined attacker. It would not be Face ID.
- **No Mac has Face ID yet.** Reports say the newest MacBook Pro still uses Touch ID and has no TrueDepth camera ([Cult of Mac](https://www.cultofmac.com/news/macbook-pro-gets-dynamic-island-no-face-id), [Macworld](https://www.macworld.com/article/3287142/apple-please-bring-that-new-iphone-duo-feature-to-my-macbook.html)). A leak claims a future MacBook Pro will get Face ID ([Notebookcheck](https://www.notebookcheck.net/Leak-hints-at-Apple-MacBook-Pro-with-Face-ID-and-iPhone-Air-2-with-upgraded-camera.1212707.0.html)). This is unconfirmed.

### 1. How Face ID works

| Part | What it does | Why it matters for security |
|---|---|---|
| **Dot projector** | Projects more than 30,000 infrared dots onto your face | Builds a 3D depth map, so a flat photo or a screen fails straight away |
| **Flood illuminator** | Lights your face with infrared light | Works in the dark. Skin reflects infrared differently from paper, screens and most masks |
| **Infrared camera** | Captures the dot pattern and an infrared image | Phone screens don't give off infrared, so video replays can't fool it |
| **Neural Engine and Secure Enclave** | Turn the depth map and infrared image into a face template and compare it with the enrolled one | The face data never leaves the Secure Enclave. Apps only ever get "yes" or "no" |
| **Attention check** | Requires your eyes to be open and looking at the device | Someone can't unlock it while you're asleep |
| **Anti-spoofing networks** | Trained on lifelike masks | Detects 3D masks |
| **Adaptive updates** | Updates the face template as your appearance changes, with a passcode-protected fallback | Keeps working over time without becoming looser |

**Published error rates (Apple Platform Security Guide):**
- Face ID: about **1 in 1,000,000** chance that a random person unlocks your device (with one enrolled appearance).
- Touch ID: about **1 in 50,000**.
- Both are less reliable for twins, close siblings and children under 13.
- Your passcode is still required after a restart, after 5 failed attempts, and after 48 hours without unlocking.

### 2. What a Mac has, and what it lacks

| Face ID part | MacBook | Can software make up for it? |
|---|---|---|
| Depth (dot projector) | ❌ | **Partly.** Lighting tricks and challenges ("turn your head", flashing the screen) can estimate shape. This is much weaker than real depth sensing |
| Infrared camera and illuminator | ❌ | **No.** A colour camera cannot tell the reflective properties of skin from those of a good print or a screen |
| Secure Enclave | ✅ (Apple silicon and T2) | **Partly.** Third-party code can store encryption keys in the Secure Enclave, but the face matching itself runs as a normal app, outside it |
| Neural Engine | ✅ | **Yes.** It can run a face-recognition model fast |
| Attention detection | Partial | **Yes.** Apple's Vision framework detects face landmarks, eye openness and head pose |
| A trusted camera path | Partial | **Mostly.** We can use only the built-in camera and reject virtual cameras, but malware with root access could still inject fake frames |

### 3. The three approaches compared

#### (a) Use the iPhone's Face ID to unlock the Mac (recommended)

**How it works**
1. The Mac locks or wakes up and asks the paired iPhone over Bluetooth LE.
2. The iPhone runs real Face ID. You raise the phone, or tap the notification and look at it.
3. On success, the iPhone signs a one-time challenge from the Mac. It uses a key stored in its Secure Enclave that can only be used after a successful Face ID check, and the key stops working if anyone enrols a new face.
4. The Mac checks the signature, confirms the phone is physically close (signal strength, plus a time limit to block relay attacks), and unlocks.

**Security:** The face check is genuinely Face ID-grade. The weak point moves to the Mac side, which has to keep your password to unlock the session and Keychain. Apple Watch Unlock has the same weakness, but Apple solves it with private system access that third-party apps don't get.

**Feel:** Not quite "open the lid and it unlocks". You need the phone in your hand or nearby. With auto-approval while the phone is unlocked and close by, it gets close.

**Effort:** Moderate. It needs an iOS app, a macOS menu-bar app, and a macOS login plugin (see section 4). Or you can simply use [Unlox](https://apps.apple.com/gb/app/unlox/id1313188193), which already does this; App Store reviews mention occasional Bluetooth drop-outs.

#### (b) Webcam-only face recognition with liveness checks

**How it would be built**
- **Find the face and check image quality:** Apple's Vision framework (face detection, face landmarks, capture quality).
- **Recognise the face:** Apple offers no public API for this. We would convert an open model such as ArcFace or MobileFaceNet to Core ML. **Check the licence**, because many pretrained models (including InsightFace's) are for non-commercial use only.
- **Store the face template:** encrypted with a key held in the Secure Enclave (CryptoKit `SecureEnclave.P256`), and kept on the device only.
- **Liveness checks, layered:**
  1. **Screen-flash challenge:** the screen flashes a random sequence of colours, and the app checks that light reflects off a 3D face in the right pattern. This is the strongest check available with a colour camera.
  2. **Blink and small head movements**, with random timing.
  3. A texture classifier that looks for moiré patterns, print grain and screen edges.
  4. Optional: detect a pulse from tiny skin-colour changes in the video. This is slow and unreliable in poor light.
- **Defend against fake cameras:** accept frames only from the built-in camera, and reject virtual or continuity cameras.

**Security:** Good against a random stranger. A well-tuned model can plausibly reach about 1 in 10,000 to 1 in 100,000. The real risk is a **targeted attacker** holding a photo or video of you, or a 3D mask. Microsoft shipped colour-only face login and it was beaten with photos, which is why Windows Hello now requires an infrared camera ([Tom's Hardware](https://www.tomshardware.com/news/windows-hello-face-authentication-spoofed,36164.html), [CyberArk](https://www.cyberark.com/resources/threat-research/bypassing-windows-hello-without-masks-or-plastic-surgery)).

**Feel:** The best of the three: open the lid and you're in. But the green camera light comes on every time, it struggles in the dark, and the screen flash is visible.

**Effort:** High, mostly in making liveness reliable without rejecting the real you.

#### (c) External infrared or depth camera

Infrared webcams made for Windows Hello, or depth cameras such as RealSense, can come close to Face ID's sensing. On macOS, though, the infrared or depth stream often isn't exposed through standard camera drivers, so you may need vendor software or a custom driver. It is also an extra device on your desk, which defeats the point on a laptop. **Only worth it on a desktop Mac, if you really want Face ID-like security without a phone.**

### 4. Where it can plug into macOS

| Place | Possible? | How |
|---|---|---|
| **Lock screen after sleep or screensaver** | ✅ (difficult) | A login plugin (Authorization Plugin) running in macOS's SecurityAgent process, attached to the `system.login.screensaver` and `system.login.console` rules. This is how enterprise tools such as Jamf Connect and XCreds hook in. It must be signed, and a bug here **can lock you out of the Mac**. Test it in a virtual machine and keep SSH or a second admin account available |
| **Login window (after logout)** | ✅ (difficult) | Same login plugin |
| **`sudo` in Terminal** | ✅ (easy) | A PAM module added in `/etc/pam.d/sudo_local`. This is the same place Touch ID for sudo (`pam_tid.so`) is switched on. Good first milestone |
| **Unlocking the login Keychain** | ⚠️ | Needs your real password. The plugin has to store it, encrypted by the Secure Enclave, and pass it on. This is the most sensitive part of the design |
| **FileVault startup after a restart** | ❌ | This runs before macOS loads. Touch ID also requires the password here. Unavoidable, and acceptable |
| **Touch ID prompts in apps, App Store, Apple Pay, System Settings** | ❌ | Apple's LocalAuthentication framework has no way to add a third-party biometric. Those prompts will keep asking for Touch ID or a password |
| **Background camera on wake** | ✅ | Watch for the Mac waking up (`NSWorkspace.screensDidWakeNotification`) and start an `AVCaptureSession`. This needs camera permission, and the green light will show |

### 5. Recommendation

1. **If you want Face ID-level security:** go with **approach (a)**. Try Unlox first. If it isn't reliable enough, we build our own iPhone app, Mac menu-bar app and lock-screen plugin, using a Secure Enclave key that only works after Face ID and a check that the phone is nearby.
2. **If you want "open the lid and it unlocks" from the webcam:** build **approach (b)**, but present it honestly as a convenience feature. Limit it the same way Apple limits Touch ID: password required after a restart, after 5 failures, and after a fixed number of hours, plus always for System Settings and admin changes.
3. **Possible best of both:** webcam face match as the fast path, with the iPhone's Face ID as a second factor whenever the webcam's confidence or liveness score is borderline.

**Phased plan for approach (b)**, if you want to try it:
- **Phase 0:** A Swift command-line tool that enrols your face, then reports a match score and a liveness score live. Test it against printed photos, phone and laptop screens, and videos of you. **Measure the error rates before going further.**
- **Phase 1:** A PAM module for `sudo`. This has low risk, is easy to roll back, and is real-world use.
- **Phase 2:** A menu-bar app that watches for wake events and runs the face check, with the lockout limits above.
- **Phase 3:** A lock-screen plugin, developed in a macOS virtual machine first, with a password fallback that is always visible.

**Fallback order, always:** face → Touch ID → password, the same Touch ID and password unlock macOS has today. Face unlock only adds a faster first step and never replaces the others. FileVault after a restart still asks for the password.

**Threat model in one line:** This protects against casual access, such as a coworker or a thief who doesn't know you. With a colour camera it **cannot** reliably stop someone who has a good video or mask of you, or malware with root access on the Mac.

---

### Sources
- [Apple Platform Security Guide: Face ID and Touch ID security](https://support.apple.com/guide/security/face-id-and-touch-id-security-sec067eb0c9e/web)
- [Cult of Mac: new MacBook Pro gets Dynamic Island, no Face ID](https://www.cultofmac.com/news/macbook-pro-gets-dynamic-island-no-face-id)
- [Macworld: on the MacBook Pro and front-camera unlock](https://www.macworld.com/article/3287142/apple-please-bring-that-new-iphone-duo-feature-to-my-macbook.html)
- [Notebookcheck: leak of a MacBook Pro with Face ID](https://www.notebookcheck.net/Leak-hints-at-Apple-MacBook-Pro-with-Face-ID-and-iPhone-Air-2-with-upgraded-camera.1212707.0.html)
- [Unlox on the App Store](https://apps.apple.com/gb/app/unlox/id1313188193)
- [Tom's Hardware: Windows Hello fooled by a photo](https://www.tomshardware.com/news/windows-hello-face-authentication-spoofed,36164.html)
- [CyberArk: bypassing Windows Hello](https://www.cyberark.com/resources/threat-research/bypassing-windows-hello-without-masks-or-plastic-surgery)
- [USENIX Security 2025 paper on face-authentication attacks](https://www.usenix.org/system/files/usenixsecurity25-hu-bowen.pdf)
