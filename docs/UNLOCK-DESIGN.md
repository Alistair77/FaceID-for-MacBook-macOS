# Unlock experience: design brief

The goal: unlocking this Mac with your face should feel like unlocking an iPhone with Face ID.

## What Face ID does

| Moment | Apple's behaviour | Source |
|---|---|---|
| Lock screen, waiting | A closed padlock. No words | Apple patent US 11,765,163 |
| Checking (apps, payments) | Thin blue rings turning around a sphere | Same patent, and macOS's own Face ID animation |
| Matched (apps, payments) | Rings blur away and a green tick comes into focus | macOS's own Face ID animation |
| Unlocked | The shackle lifts, then swings open: about 0.25 s | macOS's own padlock animation |
| Not matched | The padlock shakes, with a tap you can feel | Patent, and macOS's padlock animation |
| Around the camera | Small content either side of the sensor, even margins, as narrow as possible | WWDC23, *Design dynamic Live Activities* |
| All feedback | "Brief and precise"; never the only signal; motion optional | Human Interface Guidelines, *Motion* |

The motion values below were read from the animation files macOS ships in `LocalAuthenticationCoreUI`, not estimated by eye.
No published study of Face ID's animation was found. University studies cover older face unlock and Touch ID.

## How the brief got here

**Draft 1.** Keep the black panel that drops from the notch; swap the face symbol for Apple's rings, a tick and a caption.
*Rejected:* iPhones show no caption while unlocking, the panel covers the wallpaper, and reading takes longer than the unlock.

**Draft 2.** No words. The notch widens like the Dynamic Island: padlock on the left, rings on the right. On a match, the tick appears and the padlock opens.
*Rejected:* the padlock would open before the Mac does. macOS needs up to a second more to accept the password, and it can refuse. An open padlock on a locked Mac is a lie.

**Final.** Draft 2, with each signal tied to a real event:

## Final brief

1. **Wake.** The notch widens by one notch-height each side. Left: closed padlock. Right: rings. Nothing drops down, no words.
2. **Checking.** Three rings turn around a sphere for as long as the camera is really looking.
3. **Face recognised.** Rings blur out, green tick comes into focus. Only when the match rule passes.
4. **Mac unlocked.** The padlock springs open. Only when macOS reports the session unlocked. It stays while the desktop appears, then the notch closes.
5. **Not recognised.** The padlock shakes, the rings go, two taps on the trackpad. Touch ID and the password field are already on screen.
6. **Nobody there.** The notch closes quietly. No shake.

| Motion | Value |
|---|---|
| Padlock appears | 0.25 s, from 75% size |
| Rings appear | spring: mass 2, stiffness 300, damping 30, speed 1.2; blur 14 → 1.9, fade starts at 0.07 s |
| Rings turn | 2.3 s and 2.7 s sweeps, out of step |
| Rings → tick | spring: mass 2, stiffness 300, damping 50; blur 12.5 → 0 |
| Padlock opens | lift done by 0.15 s, swing 0.08–0.25 s |
| Padlock shakes | spring: mass 3, stiffness 2200, damping 40, speed 1.4 |
| Colours | rings `#70C4E8`, tick `#30D158`, padlock white |

**Rules**
- Unlocking never waits for an animation.
- Reduce Motion: fades only. No turning, scaling or shaking.
- VoiceOver gets a label for each state.
- The artwork is drawn by FaceLock. Apple's Face ID symbol and files are copyrighted and Apple doesn't allow them to be customised, so none are copied.

**Pass marks**
- Padlock curve within 5% of Apple's at every 1/60 s.
- Rings-to-tick shows the same stages as Apple's at the same times.
- Closed notch is invisible: no black outside the real notch.
- Real use on the lock screen: checked by a person.

## Check against the pass marks (27 Dec 2026)

Both animations were rendered with the same renderer at the same timestamps.

| Mark | Result |
|---|---|
| Padlock curve | Within 2.3% of Apple's |
| Padlock shake | Same swings at the same times; peak 19 units against Apple's 18 |
| Rings to tick | Same stages at the same times, after a second pass on ring glow and tick size |
| Reduce Motion | Fades only |
| Real window | First version failed: AppKit undid the layer's flip, so every symbol was upside down. Fixed, captured again and covered by the self-test |
| Closed notch, real use | Needs a person at the lock screen |

**Speed.** Reviewers timed an iPhone X at about 0.65 s to recognise a face, and 1.2 to 1.8 s to open fully. FaceLock's median over 30 unlocks is 1.4 s from touch to match, then up to a second for macOS to accept the password.

**What motion can't copy.** Face ID measures depth with infrared; this Mac's camera can't. A photo or video can still unlock FaceLock.

## Second style: Centre

**Why.** The notch style copies the Dynamic Island's size, but a Mac sits about twice as far away as a phone. In use it was easy to miss.

**Where.** The middle of the screen: the clock is above it and the password field below. A large panel from the notch would cover the clock.

| Moment | What happens |
|---|---|
| Wake | A 224 pt black disc springs in; the character comes into focus, glances round and blinks |
| Checking, after 0.65 s | The character's head becomes the turning rings |
| Face recognised | Rings blur into a green tick that writes itself, with a ripple |
| Mac unlocked | The character pops back, hops and wiggles, then everything shrinks away within 1.3 s |
| Not recognised | The face returns with a flat mouth and shakes its head (Apple's patent describes this gesture) |

**Rejected on the way**
- Dimming the whole screen: the screen helps light your face in a dark room.
- Keeping the smile on a failure: the wrong tone.

**Blurred Background.** The same style without the disc, on a shadow that fades into the wallpaper. It suits darker wallpapers best.

**Characters.** Twenty original drawings, in the order the picker shows them. Every head is the same circle, so any of them can become the rings. Each has its own movement: ears wiggle, antennae sway, the dragon breathes a small flame, and the knight's visor lifts only when the Mac unlocks. Smiley and the people can wear glasses and a beard. Eyelashes were tried on the Woman and Queen and dropped: at this size they looked like angry eyebrows.

**Choosing.** Menus of 20 names were slow and showed nothing, so there is one window: a live preview beside a 5 × 4 grid, with no scrolling, categories or Save button. Hovering makes a character move, a click saves it and plays its unlock, and the arrow keys flip through. Clicking a character while Notch is selected switches to Disc, because the notch has no character.

## Setup panel

One step per screen: a picture, a line saying what to do, one main button. Before, everything was on one screen: the camera, three equal buttons, emoji and debug numbers.

| Screen | What it shows |
|---|---|
| Welcome | Your character, what FaceLock does, and that a photo could also unlock the Mac |
| Confirm it's you | The camera warms up behind the Touch ID prompt |
| Registering | The camera in a ring of four sides. The side to turn to glows and has an arrow; it goes green when done |
| Done | The character celebrates for two seconds, then the next step appears |
| Password, Accessibility | Only if they're still needed |
| Home | Test Unlock, Add This Lighting, Choose Your Look, Register Again, Turn Off |

The camera is only on for registering, testing and adding a lighting. Replacing or deleting your face asks first. Each new instruction is announced to VoiceOver, so you can follow the head turns without looking. Reduce Motion turns the movement into fades.
