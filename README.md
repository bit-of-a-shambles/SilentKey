# SilentKey

[![Apple build and portable tests](https://github.com/bit-of-a-shambles/SilentKey/actions/workflows/apple.yml/badge.svg?branch=master)](https://github.com/bit-of-a-shambles/SilentKey/actions/workflows/apple.yml)

Camera-only silent dictation for Apple silicon Macs and iPhones. Mouth a short sentence, review the reading and copy the result. SilentKey has no microphone path, account or transcription server.

**Experimental source release 0.2.0.** The shared tests pass on Linux and macOS. [Both apps built successfully](https://github.com/bit-of-a-shambles/SilentKey/actions/runs/50323437129) in unsigned Release mode with Xcode 16.4. Live camera recognition, signing and system integration still need device testing. On 20 pre-cropped benchmark clips the original reading had a 36.4% word error rate. In an exploratory follow-up, Qwen with limited edits made one fewer error (35.6%). The app leaves suggestions for you to choose. Camera performance and silent articulation may differ significantly. See [the test report](VALIDATION.md).

## Choose a mode

| Mode | What it recognises | First use |
| --- | --- | --- |
| Dictation | Short English sentences, up to 10 seconds per take | Optional 203 MB Auto-AVSR download, limited to non-commercial research by the model publisher |
| My phrases | A small set of phrases you personally demonstrate, up to 8 seconds per example | Teach a few visually distinct phrases. No model download or external training data needed |

The original code is [MIT licensed](LICENSE). The English weights have [separate terms](NOTICE.md) and are absent from the archive. For a commercial version of free-form dictation you would need appropriate rights to a compatible model. The personal phrase feature uses its own matcher.

## Run it

Use **Xcode 16.2 or later** on an Apple silicon Mac. The project includes shared schemes, application icons, a camera purpose string and a privacy manifest. No package manager is required.

Clone the project, restore its verified dependencies and run the portable suite. If you already have a copy open in Codex, run the last line from its root folder. The first run needs an internet connection, Python 3 and the Xcode command line tools. This step does not fetch any model weights.

```sh
git clone https://github.com/bit-of-a-shambles/SilentKey.git
cd SilentKey
bash Tools/test.sh && open SilentKey.xcodeproj
```

1. The suite restores Microsoft ONNX Runtime and llama.cpp under `Vendor/`. If you only need to restore these files, run `bash Tools/bootstrap.sh && bash Tools/bootstrap_llama.sh`.
2. **Mac**. Choose **SilentKey-Mac** and **My Mac**, then press **Command + R**. The target uses local signing and requires macOS 14 or later. Use the Release configuration for performance measurements.
3. **iPhone**. Select the **SilentKey-iOS** target. In Signing & Capabilities, select your development team and use a unique bundle identifier. Choose a connected iPhone with iOS 17 or later, then press **Command + R**. Use a physical device in portrait orientation for the front camera. The simulator can check layout.
4. For a first test without any model download, choose **My phrases**, select **Teach a phrase**, enter a short phrase and record an example. Look into the camera and wait for the prompt before mouthing it. Start and end at rest. Repeat via **Manage phrases**. Two or three examples each of several visually distinct phrases are a good starting point.
5. For eligible research use, choose **Dictation** and open **Set up English dictation**. Review the linked terms. The optional installer fetches two files from Hugging Face and verifies them locally. The first reading also loads the model, which can take longer than subsequent readings.

## Local suggestions

Once English dictation is installed, open Settings and find **Local suggestions**. The optional 1.12 GB Qwen2.5 1.5B model runs locally. Choose **Download Qwen** and switch on **Check wording on this device**. Model files are verified before use. Smaller phones may load the two models in turn, which can increase latency. Native speed and memory use still need testing.

The app gives Qwen the primary reading and up to two alternatives. It asks for the whole sentence and rejects a suggestion if it changes more than one third of the words, rounded down with a minimum allowance of one word. The original remains in your draft. If the model prefers a different reading, choose **Qwen suggestion** under Other readings to apply it. You can switch back to **Original lip reading**. If the model is slow or unavailable, keeping the original skips the check. The app never sends your words to an inference service. Unrestricted rewriting and automatic ranking are confined to the test suite.

A separate switch optionally includes the final 160 characters of your draft. Both switches default to off. A Mac shortcut skips draft context and blocks its reuse until you clear the mixed draft. While suggestions are enabled for dictation, results stay in the draft for review even when direct insertion is selected.

## Daily controls

* **In the app** choose Start camera, wait until your face is tracked, mouth the words, then choose Finish. Clear frontal light helps. The camera stops when you finish, cancel or reach the time limit. A stalled session times out.
* **Mac** keeps a menu bar control while running. Hold **Option + Space** in another app. Wait for the menu bar icon to change from a viewfinder to a filled record symbol, mouth a short sentence, then release. The result goes into the draft. If the shortcut is already in use, you can use the window controls.
* **Direct insertion on Mac** is optional and off by default. Enable it under Settings and grant Accessibility only if you want it. It writes the top reading immediately, before review. SilentKey checks the original app, text control and empty selection position again, and blocks detected secure inputs. Apps with custom text controls may not support it. There is no simulated Return or automatic send. Review inserted text before acting on it.
* **iPhone** can launch capture via **Start silent dictation** in Shortcuts, including from the Action button on supported devices. Check the draft, tap Copy and paste in your other app. Apple's [extension restrictions](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionOverview.html) prevent camera capture in a custom keyboard. There is no keyboard extension.
* **Draft** accumulates successive takes. Choose another reading to replace the most recent segment, or edit the text directly. These edits only change the local draft. If you selected direct insertion, they do not update an external field. Clear removes the whole draft after confirmation.

## Privacy and limits

Camera frames are held temporarily in memory. The app never requests audio. The model download and user-opened model link contact external hosts. Recognition itself stays on the device. Copy deliberately writes the draft to the system clipboard. On iPhone the copy is marked local only. Avoid copying sensitive text to a shared clipboard.

Personal phrases save their text labels and relative lip width and opening measurements. Treat these as sensitive. The app stores up to 20 phrases with up to four examples each in Application Support/SilentKey, excluded from normal backups. Delete individual phrases in Manage phrases. Remove either model separately in Settings. The app does not save draft history. Closing the Mac window may leave the menu bar app running. Quit the app to discard its in-memory draft.

Some sounds look identical on the lips. Names, numbers, omitted words and fluent-looking mistakes need particular care. There is no voice fallback, automatic punctuation service, live word streaming or claim of reliable recognition. The personalised matcher can also mistake an unknown phrase for a known one. Use this with your own face and review the output.

## Development

| Path | Purpose |
| --- | --- |
| `Core/` | Portable Swift frame preparation, alignment, phrase matching, CTC decoding, edit limits and native inference bridges |
| `App/` | Camera, Vision landmarks, interface, local storage and iOS Shortcuts |
| `Mac/` | Global hotkey and optional Accessibility insertion |
| `Tests/` | Deterministic tests and optional benchmark runner |
| `Tools/` | Runtime restore, test commands, scoring and Xcode project generation |

Run `bash Tools/test.sh` on an Apple silicon Mac or x86_64 Linux with Swift 6 and Clang. See [VALIDATION.md](VALIDATION.md) for the benchmark and device checklist. The included workflow can run both unsigned Xcode builds on a Mac runner. To regenerate the project after adding source files, run `python3 Tools/project.py`. This replaces project settings, so edit the generator first if you want to keep a custom configuration.

For contributions, keep the runtime, model assets, recordings and personal examples out of version control. Document the device and lighting for camera issues without attaching identifiable footage. Run the shared tests and check both schemes before opening a pull request.
