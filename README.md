# Assistent

A very simple voice assistant for a person with Alzheimer's, running on iPad, iPhone and Mac.
Everything she sees and hears is in Danish, and everything runs on her device.

## How it works

One screen with one large button. She taps it and speaks. The app transcribes her speech,
decides what to answer, shows the answer in large type and says it aloud.

    microphone -> speech recognition -> ConversationEngine -> speech output
                                             |
                                    profile.da.json (facts, schedule, abilities)

- Questions about the day, date, time and today's plan are answered by code, not by a model,
  so they are always right and always worded the same way.
- Everything else goes to an on-device language model that is only allowed to use the facts
  in the profile, and that says it does not know when the answer is not there.
- Every exchange is appended to a local log file for the future caregiver dashboard.

## Tuning behaviour

Edit `App/Resources/profile.da.json`. No code changes are needed.

| Field | What it does |
|---|---|
| `abilities.orientation` | Computed answers for day, date, time and today's plan |
| `abilities.personalFacts` | Answers about her life from `facts` |
| `abilities.conversation` | Friendly small talk and questions back |
| `abilities.memoryHelp` | Gentle cues from `facts` when she tries to remember something |
| `persona` | Tone of voice, in Danish |
| `facts` | The only things the assistant knows about her life |
| `dailySchedule` | Daily plan, optionally limited to ISO weekdays (1 = Monday) |
| `phrases` | Fixed sentences for "did not hear" and "do not know" |
| `speech.rate` | Speaking speed, 1.0 is normal |

A profile placed in the app's Application Support folder (`Assistent/profile.da.json`)
overrides the bundled one and is picked up at the next button press.

## Caregiver backend

`backend/` is a small service with a dashboard for reading the timeline of what she asked
and for editing the profile. See [backend/README.md](backend/README.md).

Sync is off by default. It turns on when a file `Assistent/sync.json` exists in the app's
Application Support folder:

    {"serverURL": "https://your-server.example", "deviceToken": "the DEVICE_TOKEN"}

Then the app fetches profile changes and uploads the conversation log as text at launch and
after each exchange. Audio never leaves the device. Without a connection nothing changes for
her, and the next sync catches up.

## Layout

- `Packages/AssistantCore` holds all logic with no Apple-only dependencies. Tested on Linux in CI.
- `backend` holds the caregiver service (Python, FastAPI, SQLite).
- `App` holds the SwiftUI screen and the device services (Apple speech recognition,
  Apple's on-device language model, the Danish system voice). Each service sits behind a
  protocol so it can be swapped for another model.

## Running

Requires Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

    xcodegen
    open Assistent.xcodeproj

On the device: set the Apple Intelligence language to Danish, and download the enhanced
Danish voice under Settings > Accessibility > Spoken Content > Voices for better speech.

Tests:

    cd Packages/AssistantCore && swift test
    cd backend && pytest
