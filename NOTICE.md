# Sources and terms

SilentKey is an independent implementation. The original code and icon here are MIT licensed. Mime and Voiceless informed the workflow. This repository contains no code, branding or model files from either product.

## Components

* [Microsoft ONNX Runtime 1.24.2](https://www.nuget.org/packages/Microsoft.ML.OnnxRuntime/1.24.2) supplies native libraries and headers. Microsoft publishes the runtime under MIT. Its licence and third party notices are in `Vendor/LICENSE.txt` and `Vendor/ThirdPartyNotices.txt` after bootstrap, and copied into the app resources. Bootstrap checks the NuGet package and extracted Apple files by SHA-256. Source-only clones regenerate this ignored directory.
* [Auto-AVSR](https://github.com/mpc001/auto_avsr) by Pingchuan Ma and colleagues, ICASSP 2023, describes the visual model. The upstream project code is Apache 2.0. The four numerical face reference points in `Core/Alignment.swift` are the means of landmark ranges [36,42), [42,48), [31,36) and [48,68) in [20words_mean_face.npy](https://github.com/mpc001/auto_avsr/tree/main/preparation/detectors/mediapipe). The file's Git blob is b659613a07eedaccccaf1c29d8ff65e4636aebb6. Credit to Imperial College London, Pingchuan Ma and the upstream authors. The Swift implementation uses Apple Vision landmarks, a least-squares similarity fit and direct bilinear sampling. The upstream [Apache licence](Licences/Apache-2.0.txt) is included for reference.
* The optional [English model and vocabulary](https://huggingface.co/eschmechel/auto-avsr-lrs3-vsr-int8-onnx) are a separate download. The model publisher credits Auto-AVSR, the Amanvir mirror of LRS3_V_WER19.1 and Chaplin. The quantised export is by eschmechel. The model card limits the checkpoint to **non-commercial research** under its LRS3 terms. The app's MIT licence does not grant any rights to the model. No weights, vocabulary, recordings or dataset are bundled. Obtain separate rights or use a separately licensed replacement for other purposes. This applies even when a third party has put a permissive licence on its own conversion code.
* The templates in My phrases are learned from the user. They are independent of the English model. The camera, Vision, SwiftUI, Shortcuts and other Apple system APIs are platform dependencies.

## Optional model fingerprints

The installer uses revision `9359b251b8d9b8e2d63bada99013bb92eee3b087`. It validates both files after download and before opening a fresh inference session.

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| lipread_ctc.int8.onnx | 203357712 | `da02d72ee472eb3d7d50f7dd309bfe81973acb4cac8bb770dd86aa97872f195b` |
| tokens.json | 78452 | `97f0f20cfebadaf51f7cdb9e7a26835fa0fbd6a956701434e899a4f9934d979c` |

## Changing the model

The reader expects a float32 tensor named `video` with shape [1, 1, T, 88, 88] at 25 fps. It normalises each greyscale byte with (byte / 255 − 0.421) / 0.165. The `log_probs` output is float32 [T, 5049]. The vocabulary is a JSON array of 5,049 strings. Index zero is blank and the last index is end of sequence. The boundary symbol is U+2581. The decoder keeps twelve prefixes and up to eight new tokens per frame. No remote language model is involved.

To supply a compatible, independently licensed model, change the host, revision and checksums in `App/Storage.swift` and `Tools/test.sh`. Update the download text and this notice to match. For a different contract, adapt `Core/Reader.c`, `Core/English.swift`, `Core/Decoder.swift` and the geometry tests together.

## Local language model

* [llama.cpp b6500](https://github.com/ggml-org/llama.cpp/releases/tag/b6500) by the ggml authors is used through its C interface. The app embeds the dynamic Apple framework. Its MIT licence is restored as `Vendor/llama-LICENSE.txt`. The bootstrap verifies the release archives and the installed files. Linux tests use its CPU libraries.
* [Qwen2.5 1.5B Instruct](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/tree/91cad51170dc346986eccefdc2dd33a9da36ead9) is a separate optional download from Qwen under [Apache 2.0](Licences/Apache-2.0.txt). The pinned Q4_K_M file is `qwen2.5-1.5b-instruct-q4_k_m.gguf` (1,117,320,736 bytes). SHA-256 is `6a1a2eb6d15622bf3c96857206351ba97e1af16c30d7a74ee38970e434e9407e`. These terms do not change the separate restrictions on the visual model.
* The Linux run uses a 512 token window, four inference threads, greedy decoding for the rewrite comparison and no sampling for ranking. The Apple build requests Metal offload. Different hardware and kernels may change near ties.
