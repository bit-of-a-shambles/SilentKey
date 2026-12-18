# Validation

## What ran

With Swift 6.0.3 in Swift 5 mode, llama.cpp b6500, Qwen2.5 1.5B Instruct Q4_K_M and ONNX Runtime 1.24.2 on x86_64 Linux, the following checks passed.

* The shared C reader compiled with Clang warnings treated as errors. The shared Swift code compiled and linked to that reader.
* Tests exercised temporal resampling, head rotation and scale, moving frames, out-of-frame data, stillness rejection, blank predictions, repeated pieces, alternative readings and invalid inputs.
* The personal phrase tests used synthetic traces and checked timing changes, noise, ambiguity, saving and loading, limits and deletion.
* ONNX Runtime, the model and vocabulary passed fingerprint checks. The model ran through the same C interface and Swift decoder used by both apps.
* The ranking tests exercised ties, invalid scores, prompt sanitisation, bounded context, repeated calls and reordering candidates. The models were loaded locally and independently of the reference transcripts.
* Both Apple branches passed a Swift syntax parse. The project and privacy manifest passed property list checks.

A separate Linux simulation with mock camera, recogniser and clipboard services checked the draft, manual selection, cancellation and shortcut isolation. The [GitHub Actions run on the Mac runner](https://github.com/bit-of-a-shambles/SilentKey/actions/runs/50323437129) then restored both runtimes, passed the portable suite and built both `SilentKey-Mac` and `SilentKey-iOS` with Xcode 16.4. Both were Release builds with code signing disabled. The research models and clips were excluded from CI. Camera tracking, permissions, shortcuts, insertion and installed app behaviour still need hardware testing.

## Small English benchmark

The first 20 consecutive rows of the [LRS3 test mirror](https://huggingface.co/datasets/mattymchen/lrs3-test) contained 132 reference words across 1,018 frames. The first-choice word error rate was **36.4%** (48 word edits divided by 132 reference words). **4 of 20** sentences matched exactly. The model was not fine-tuned on these clips. This is a small engineering check. In particular, the source clips show people speaking aloud, with the audio unused. Real silent mouthing, lighting, tracking, accents, camera angles and viewing distance can change performance substantially.

For reproducibility the dataset revision was `9c28ed4b7c87b720f030b5996ef6e7789d7f4a8a`, split `train` in the test mirror, rows 0 through 19 of `data/train-00000-of-00002-6d235766a16b101a.parquet`. The supplied greyscale mouth crops were 96 by 96 pixels at 25 fps. The middle 88 by 88 pixels were taken in order. Each clip was embedded in synthetic moving frames with known landmarks. The app's alignment code then recovered the exact bytes, checked by assertion. This isolates the model and decoder from the accuracy of Vision's face detection. The scoring script lowercases, splits on whitespace and counts word substitutions, deletions and insertions. It scores the first candidate only.

## Context experiment

The comparison uses exactly the same rows, frame preparation and word scoring rules as the original run. Reference texts are read by a separate scoring process after inference. The original app's first-choice output was reproduced before adding the language model. The same error counts were obtained on repeat runs of the primary comparison. The [per-clip report](Evaluation/lrs3-20.csv) contains only numeric counts.

| Method | Word edits | WER | Exact clips | Improved | Worse | Same error count |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Original lip reading | 48 | 36.36% | 4 | | | |
| Qwen ranks alternatives | 49 | 37.12% | 5 | 2 | 3 | 15 |
| Qwen rewrites the text | 71 | 53.79% | 2 | 1 | 8 | 11 |
| Limited edits, exploratory | 47 | 35.61% | 5 | 2 | 1 | 17 |

**Limited edits** saved one word error, or 0.76 percentage points (2.08% fewer errors relative to baseline). The 95% paired interval for the reduction runs from a loss of 1.69 points to a gain of 3.23 points. We designed this follow-up after observing truncated replies in the rewrite arm. It is an exploratory result on the same material, with no independent test of the revised prompt. See [the follow-up counts](Evaluation/follow-up.csv).

The app uses this follow-up as an optional suggestion. Qwen receives the primary reading and up to two alternatives. The revised prompt requests the entire sentence. The adapter rejects proposals whose word edit distance from the primary reading exceeds the greater of one or the integer part of its word count divided by three. The limit is independent of the ground truth. Long inputs over 160 characters bypass correction. The draft starts with the original, so the 35.61% result assumes acceptance of every eligible suggestion. Human selection was not measured.

**Ranking** added one error overall despite one more exact sentence. The observed WER increase was 0.76 percentage points. The paired 95% bootstrap interval for the change in WER spanned a decrease of 2.44 points to an increase of 4.10 points. This sample is too small to establish a reliable benefit or penalty from ranking. The ranking method is available in the benchmark only.

For each clip the visual decoder returned up to six distinct candidates from the original beam. A candidate's ranking score is its visual log probability plus its mean Qwen log probability per token multiplied by half the original word count plus one half. Qwen saw a transcript prefix and the candidate followed by a full stop. It used the words in the same utterance as context. The clips do not form one conversation, so no earlier draft was supplied. Each scoring call cleared the model's attention cache. The optional previous-draft setting has not been evaluated on conversational data.

**Rewriting** added 23 errors. Qwen received the first three alternatives and an instruction to correct lip reading mistakes with minimal edits. Generation used greedy decoding with a 64-token limit. The prompt in `Core/ContextReader.swift` asked for only the corrected words. The model sometimes returned a single word, which scored as multiple deletions. The unrestricted prompt remains confined to the benchmark.

The intervals use 10,000 resamples of whole paired clips, with seed 20261218. Word error rate is total word edit distance divided by total reference words. The reports use positive gain for a reduction in error. Normalisation is the same for both sides, lowercasing and splitting on whitespace. The generative adapter also trims wrapping quotes and sentence-edge punctuation. None of the methods uses reference text for correction. The sample was examined in earlier development, so use an independent hold-out set before making population claims.

## Running the checks

On Apple silicon with Xcode, or x86_64 Linux with Swift 6 and Clang, from the project directory, run

```sh
bash Tools/test.sh
```

This restores the two runtimes if needed. The deterministic suite needs Python 3, Swift 6 and Clang. It requires no model weights or test media. On Linux it also needs libgomp, curl, unzip and shasum. The GitHub workflow uses this suite and builds the two Apple targets. It does not download restricted weights or research footage.

### Reproduce the paired comparison

Use authorised local copies of the Parquet shard above and both pinned models in [NOTICE.md](NOTICE.md). The model directory contains `lipread_ctc.int8.onnx` and `tokens.json`. The language model is a separate GGUF file. Preparing the clips requires Python 3.10 or later, NumPy and PyArrow. Run from the repository root. The output directory and CSV files must be new.

```sh
python3 Tools/prepare_clips.py /path/to/first.parquet /tmp/quiet-eval
SK_REPORT=/tmp/paired.csv bash Tools/test.sh --benchmark /path/to/visual /path/to/qwen.gguf /tmp/quiet-eval
SK_REPORT=/tmp/exploratory.csv bash Tools/test.sh --followup /path/to/visual /path/to/qwen.gguf /tmp/quiet-eval
```

The preparation script verifies both aggregate digests. Each run separately verifies the model digests and the clip bytes. The evaluator rejects duplicate, missing or extra predictions and checks the original 48 errors, four exact clips and 132 reference words. Per-clip text exists in a private temporary directory for scoring and is removed by the test runner. Only the aggregate results and optional numeric CSV are retained.

### Test other prepared clips

For the optional research benchmark, use local copies of the two files identified in [NOTICE.md](NOTICE.md) and appropriately licensed mouth crops. Each `.bin` is a contiguous sequence of 12 to 250 unnormalised greyscale frames with 7,744 bytes per frame, row-major, no header. Put a matching plain text reference beside each as `.txt`. Run from the same working directory for both commands.

```sh
bash Tools/test.sh /path/to/model evaluation/*.bin > readings.log
python3 Tools/score.py < readings.log
```

The test inputs and transcripts are intentionally absent from the repository. Avoid committing personal data, logs and model assets.

## Apple device acceptance checklist

1. Build both schemes. Check for a camera purpose string and confirm there is no microphone permission. Deny camera access, retry and check cancellation before and after granting access.
2. Face the camera in good light. The preview should be upright and mirrored. Look away and bring a second person into view with their consent. Check the tracking guidance. Cover the lens and check the error path.
3. Record two examples each of two visually distinct phrases. Restart the app and try to recognise both. Check deletion. Try an unrelated phrase and check for false matches.
4. If eligible, download the model, disconnect from the network and try a few short sentences. Confirm that alternatives replace only the latest segment. Check Cancel, Clear and Copy. Remove the model and verify that My phrases still works.
5. On Mac, hold Option + Space in TextEdit. Check that the draft updates on release and the camera stops. With direct insertion explicitly enabled, test a plain text field and then change focus before the result. A changed field must be left alone. Test a password field with no real password. Never use high-stakes text for testing.
6. On iPhone, put the app in the background during capture. Check that the camera stops. Start from Shortcuts while unlocked, finish, copy and paste into Notes. Test in portrait on the actual device.
7. Check that local suggestions and previous-draft context both start off. With Qwen installed, compare the original and alternative, switch back, cancel a check and disable the model. Test a model removal and a failed verification. Check that the shortcut never inserts an unchecked suggestion.
8. Measure first-run and warm inference time, sustained frame rate, thermal behaviour and peak memory on the oldest device you plan to support. Compare spoken and actually silent examples separately. Inspect the privacy manifest and third-party dependency obligations before distributing a build.
