# Brown Town

An Alexa skill that plays brown noise on a seamless loop. No ads, no upsells, no subscriptions. Just noise.

> "I refuse to join any club that would have me as a member." — Groucho Marx

Especially one that charges a monthly fee for *brown noise*.

## Why this exists

I discovered brown noise out of necessity. I was living in a noisy neighborhood in NYC, and my neighbor had a habit of blasting their TV at 5am every single day. White noise wasn't cutting it — you could still hear the bass thumping through the wall. Brown noise, with its deeper, richer frequencies, turned out to be excellent at masking low-end bass sounds. It was a revelation. I've been hooked ever since.

For years I used one of the popular noise apps. Then, gradually, it got [enshittified](https://en.wikipedia.org/wiki/Enshittification). First came the banner ads. Then full-screen interstitials. Then "premium" tiers. Eventually, *brown noise* — the most basic, algorithmically generated sound imaginable — was locked behind a subscription paywall. A membership. For noise.

So I built my own.

## What it does

Say **"Alexa, open Brown Town"** and it starts playing deep, warm brown noise. It loops seamlessly all night. No timers, no interruptions — it plays until you say stop.

Some things it will say to you on the way in:

- *"All aboard the sleepy train to Brown Town."*
- *"Passport to Brown Town: approved. Consciousness: revoked."*
- *"This is your captain speaking. We are beginning our descent into Brown Town."*

## How it works

- An **Alexa custom skill** backed by an **AWS Lambda** function
- Streams a brown noise MP3 from **S3** via the Alexa AudioPlayer interface
- When playback nears the end, it enqueues the same track again for a gapless loop
- Deployed across NA, EU, and FE regions

## iPhone and iPad app

The `ios/` folder holds a native app for travelling. It makes the noise on the device, so it needs no network, no Alexa and no audio file, and it never loops.

- Keeps playing with the screen locked, with controls on the lock screen
- Say "Hey Siri, take me to Brown Town" or "Hey Siri, stop Brown Town"
- Starts again after a phone call, and stops if your headphones come out
- **Match the room**: uses the microphone to play louder when the room gets louder. It takes about a second to rise, holds for 20 seconds, then eases down over about a minute. Nothing is recorded or sent
- A tone slider: deeper for headphones, brighter for small built-in speakers. It shifts the colours too, from dark chocolate to honey
- The stars turn into static drawn from the noise as it plays, and the town goes to bed
- Opens dim in a dark room. iOS doesn't let apps read the light sensor, so it goes by the screen's brightness, and it's always dim from 9pm to 6am. Leave auto-brightness on for this to work
- Dims itself after 15 seconds without a touch. The next touch only wakes it
- Needs iOS or iPadOS 17 or later

Match the room starts at a lower level, so it has room to rise. Turn it on, press play, then set your volume so it sounds right. It never plays louder than the normal mode does at the same volume.

To stop it reacting to itself, the app cuts three narrow gaps in the noise and listens only there. See `RoomFollowing.swift`.

To install it you need a Mac with Xcode 16 or later:

1. Open `ios/BrownTown.xcodeproj`
2. Select the BrownTown target, then **Signing & Capabilities**, and choose your team. If Xcode says the bundle identifier is taken, change it to one of your own
3. Plug in your iPhone or iPad, choose it at the top of the window, and press Run
4. If iOS asks, turn on Developer Mode (Settings > Privacy & Security) and trust your certificate (Settings > General > VPN & Device Management)

With a free Apple ID the app stops opening after 7 days and has to be installed again. With a paid Apple Developer account it lasts up to a year.

`ios/project.yml` is the source for the Xcode project. After changing it, run `xcodegen` in `ios/`. To test the noise generator on a Mac or Linux, run `swift test --package-path ios/BrownTownCore`.

## Android app

The `android/` folder holds the same app for Android 10 and later: brown noise made on the phone, Match the room, the tone slider and lock screen controls. It has no internet permission.

Build it on Linux or a Mac with the Android SDK:

```
cd android
./gradlew testDebugUnitTest assembleRelease
```

Then copy `app/build/outputs/apk/release/app-release.apk` to your phone and open it. It is signed with your local debug key, which is fine for installing it yourself but not for the Play Store.

## Project structure

```
├── skill.json.example                  # Alexa skill manifest (template)
├── android/                            # Android app
├── ios/                                # iPhone and iPad app
├── interactionModels/custom/en-US.json # Voice interaction model
└── lambda/
    ├── index.js                        # Lambda handler (skill logic)
    ├── util.js                         # S3 utility
    └── package.json                    # Dependencies (ask-sdk-core)
```

## Usage

```
"Alexa, open Brown Town"
"Alexa, take me to Brown Town"
"Alexa, stop"
```

## Deploying your own

1. Create an Alexa skill in the [Alexa Developer Console](https://developer.amazon.com/alexa/console/ask)
2. Copy `skill.json.example` to `skill.json` and fill in your Lambda ARNs
3. Set up an AWS Lambda function with the code in `lambda/`
4. Host your own brown noise MP3 in S3 (or wherever) and set the `AUDIO_URL` environment variable on your Lambda
5. Connect the Lambda ARN to your skill endpoint
6. Never pay for noise again
