# Getting ready for the App Store

Nothing has been bought or submitted. This lists what is ready, what the owner has to decide, and the texts to paste.

## Ready in the project

| Item | Where |
|------|-------|
| App icon, launch screen, version 1.0 (1) | `Assets.xcassets`, `Info.plist` |
| Onboarding, use without an account, account deletion inside the app | `Account/` |
| A reason for every permission, asked only when the feature is used | Build settings, `INFOPLIST_KEY_NS…` |
| Privacy manifest | `PrivacyInfo.xcprivacy` |
| Privacy policy and terms in the app | `Legal/` (not reviewed by a lawyer) |
| Sandbox and hardened runtime on the Mac | Build settings |
| Large text, reduced motion, increased contrast, VoiceOver labels | Settings, Accessibility |
| Photo credits | Settings, Help & support, Credits |

## Needed from the owner

| Step | Cost | Without it |
|------|------|-----------|
| Apple Developer Program | US$99 a year (check the price in Canada) | No App Store, TestFlight, Sign in with Apple or passkeys |
| A hosted server with HTTPS, set as `AVENURE_SERVER` | Depends on the host | The app works on one device; accounts and sync say they aren't available |
| An email service for codes | Depends on the volume | No accounts |
| A support address, set as `AVENURE_SUPPORT`, and a web page for support | Free | Apple asks for a support link |
| The privacy policy on a public web page | Free | Apple asks for a link |
| A Google client, for Sign in with Google | Free | Leave the button out |
| Confirm the encryption answer: the app uses only Apple's encryption and HTTPS, so the project answers "exempt" | Free | |

If no server is ready for the first release, leave accounts out of it. App Review rejects buttons that lead nowhere.

## Privacy answers

From the code. With sync off, nothing in the first row is collected.

| Data | Collected | Linked to the person | Used for tracking |
|------|-----------|:---:|:---:|
| Name, email or phone, user ID, plans and notes, meals, workouts, spending entries | Only with an account and sync | Yes | No |
| Rounded location | Only with Weather on, sent to Open-Meteo | No | No |
| Apple Health, Calendar, photos, voice, chats | Stay on the device | – | – |

## Store text

**Name:** Avenure
**Subtitle:** Your day, focus and health
**Category:** Productivity

> Plan your day, keep your focus, train, cook and watch your spending in one app. Your entries are encrypted on your device, and
> you don't need an account.
>
> Say what you want to change. Avenure shows the change and waits for your yes. Speech and language run on your iPhone.
>
> Nutrition values are estimates and not medical advice. Cards in Wallet are pictures with four digits: Avenure can't pay and isn't
> connected to your bank.

**Notes for App Review:** No sign-in is needed. Choose "Continue on this device" on the first screen.

## Before submitting

1. Run every test, then `scripts/build.sh Release`.
2. Go through each screen on a real iPhone: light and dark, largest text, VoiceOver, no connection.
3. Take the screenshots again with `scripts/shots.sh` in the size App Store Connect asks for.
4. Archive in Xcode, validate, and test through TestFlight before asking for review.
