// Checks which folders of a Hugging Face repo the model list offers, against the file layouts the real
// repos had on Jan 2 2027, and that models saved before kinds existed still read as Whisper.
// Run on a Mac from the repo root:
//   xcrun swiftc -swift-version 5 -O App/SpeechModelFiles.swift App/HuggingFaceHub.swift App/HubCatalog.swift \
//     Shared/SpeechModelPrefs.swift Tests/ModelList/Stubs.swift Tests/ModelList/main.swift -o /tmp/modellist && /tmp/modellist
// (On Linux, HuggingFaceHub.swift also needs `import FoundationNetworking`.)
import Foundation
typealias E = HuggingFaceHub.TreeEntry
func tree(_ parts: [String], files: [String], prefix: String = "") -> [E] {
    var out: [E] = []
    for p in parts {
        out.append(E(type: "directory", path: prefix + p, size: 0))
        out.append(E(type: "file", path: prefix + p + "/coremldata.bin", size: 1000))
        out.append(E(type: "file", path: prefix + p + "/weights/weight.bin", size: 100_000_000))
        out.append(E(type: "file", path: prefix + p + "/model.mil", size: 5000))
    }
    for f in files { out.append(E(type: "file", path: prefix + f, size: 151122)) }
    return out
}
var failed = 0
func expect(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAIL: " + what) } }

// Parakeet Ultra, as its repo root lists today.
let ultra = HubModelVariant.find(in: "FluidInference/parakeet-ultra-coreml",
    entries: tree(["Decoder.mlmodelc", "Encoder.mlmodelc", "JointDecisionv3.mlmodelc", "Preprocessor.mlmodelc"],
                  files: [".gitattributes", "README.md", "config.json", "parakeet_v3_vocab.json", "parakeet_vocab.json"]))
expect(ultra.count == 1 && ultra[0].kind == .parakeet && ultra[0].flavor == "ultra" && ultra[0].folder == "", "ultra found")
let ultraPaths = Set(ultra.first?.files.map { $0.path } ?? [])
expect(ultraPaths.contains("parakeet_vocab.json") && ultraPaths.contains("config.json") && !ultraPaths.contains("README.md")
       && !ultraPaths.contains("parakeet_v3_vocab.json") && ultraPaths.contains("Encoder.mlmodelc/weights/weight.bin")
       && ultraPaths.count == 4 * 3 + 2, "ultra files \(ultraPaths.count)")
expect(ultra.first.map { $0.relativePath($0.files[0]) == $0.files[0].path } ?? false, "ultra relative path")

// The built-in v3 repo is never offered.
let v3 = HubModelVariant.find(in: "FluidInference/parakeet-tdt-0.6b-v3-coreml",
    entries: tree(["Decoder.mlmodelc", "Encoder.mlmodelc", "EncoderInt4.mlmodelc", "Encoder_v2.mlmodelc", "JointDecision.mlmodelc",
                   "JointDecisionv3.mlmodelc", "MelEncoder.mlmodelc", "Preprocessor.mlmodelc"], files: ["parakeet_vocab.json", "config.json"]))
expect(v3.isEmpty, "built-in v3 left out")

// An unknown repo in the v3 layout loads as v3 and takes only the four parts.
let other = HubModelVariant.find(in: "someone/orukeet-coreml",
    entries: tree(["Decoder.mlmodelc", "Encoder.mlmodelc", "Encoder_v2.mlmodelc", "JointDecisionv3.mlmodelc", "Preprocessor.mlmodelc"], files: ["parakeet_vocab.json"]))
expect(other.count == 1 && other[0].flavor == "v3" && other[0].files.count == 4 * 3 + 1, "unknown v3 layout")

// v2, fused 110m, Japanese.
let v2 = HubModelVariant.find(in: "FluidInference/parakeet-tdt-0.6b-v2-coreml",
    entries: tree(["Decoder.mlmodelc", "Encoder.mlmodelc", "JointDecision.mlmodelc", "Preprocessor.mlmodelc"], files: ["parakeet_vocab.json"]))
expect(v2.count == 1 && v2[0].flavor == "v2", "v2")
let fused = HubModelVariant.find(in: "FluidInference/parakeet-tdt-ctc-110m-coreml",
    entries: tree(["Decoder.mlmodelc", "JointDecision.mlmodelc", "Preprocessor.mlmodelc", "CtcHead.mlmodelc"], files: ["parakeet_vocab.json"]))
expect(fused.count == 1 && fused[0].flavor == "tdtCtc110m" && fused[0].files.count == 3 * 3 + 1, "fused 110m")
let ja = HubModelVariant.find(in: "FluidInference/parakeet-0.6b-ja-coreml",
    entries: tree(["Decoderv2.mlmodelc", "Encoder.mlmodelc", "Jointerv2.mlmodelc", "Preprocessor.mlmodelc"], files: ["vocab.json"]))
expect(ja.count == 1 && ja[0].flavor == "tdtJa" && ja[0].files.contains { $0.path == "vocab.json" }, "japanese")

// Bark: one repo, a folder per model.
let bark = HubModelVariant.find(in: "FluidInference/bark-3.0-coreml",
    entries: tree(["Decoder.mlmodelc", "Encoder.mlmodelc", "JointDecisionv3.mlmodelc", "Preprocessor.mlmodelc"], files: ["parakeet_vocab.json"], prefix: "bark-3.0/")
           + tree(["Decoder.mlmodelc", "Encoder.mlmodelc", "JointDecisionv3.mlmodelc", "Preprocessor.mlmodelc"], files: ["parakeet_vocab.json"], prefix: "bark-3.0-clean/"))
expect(bark.count == 2 && Set(bark.map { $0.flavor ?? "" }) == ["bark3", "bark3Clean"], "bark folders")
expect(bark.first.map { $0.relativePath($0.files[0]).hasPrefix("bark") == false } ?? false, "bark relative path")

// No vocabulary, or Phonon-2.5, or a diarizer: nothing.
expect(HubModelVariant.find(in: "a/b", entries: tree(["Decoder.mlmodelc", "Encoder.mlmodelc", "JointDecisionv3.mlmodelc", "Preprocessor.mlmodelc"], files: ["config.json"])).isEmpty, "no vocabulary")
expect(HubModelVariant.find(in: "Muesli-HQ/phonon-2.5-coreml", entries: tree(["Decoder.mlmodelc", "Encoder.mlmodelc", "JointDecisionv3.mlmodelc", "Preprocessor.mlmodelc"], files: ["parakeet_vocab.json"])).isEmpty, "phonon 2.5 left out")
expect(HubModelVariant.find(in: "aufklarer/Qwen3-ASR-CoreML", entries: tree(["decoder_part1.mlmodelc", "decoder_part2.mlmodelc", "embedding.mlmodelc", "encoder.mlmodelc"], files: ["config.json"])).isEmpty, "qwen not yet")
expect(HubModelVariant.find(in: "x/sortformer", entries: tree(["Sortformer.mlmodelc"], files: ["config.json"])).isEmpty, "diarizer")

// Whisper as before: folders per model, JSON beside the parts, nothing from other folders.
let whisper = HubModelVariant.find(in: "argmaxinc/whisperkit-coreml",
    entries: tree(["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc", "MelSpectrogram.mlmodelc"], files: ["config.json", "generation_config.json", "notes.txt"], prefix: "openai_whisper-base/")
           + tree(["AudioEncoder.mlmodelc", "TextDecoder.mlmodelc"], files: ["config.json"], prefix: "broken/")
           + [E(type: "file", path: "config.json", size: 10)])
expect(whisper.count == 1 && whisper[0].kind == .whisper && whisper[0].folder == "openai_whisper-base" && whisper[0].files.count == 3 * 3 + 2, "whisper \(whisper.count)")

// Saved models from before kinds existed read as Whisper; new ones round-trip.
let old = #"{"id":"a/b/c","repo":"a/b","variant":"c","license":"mit","bytes":5,"downloadedAt":"2026-12-07T10:00:00Z"}"#
let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
let oldModel = try? dec.decode(DownloadedSpeechModel.self, from: Data(old.utf8))
expect(oldModel?.kind == .whisper && oldModel?.flavor == nil && oldModel?.displayName == "c", "old info.json")
let fresh = DownloadedSpeechModel(id: "x/y", repo: "x/y", variant: "", license: nil, bytes: 9, downloadedAt: Date(timeIntervalSince1970: 1_800_000_000), kind: .parakeet, flavor: "ultra")
let back = (try? enc.encode(fresh)).flatMap { try? dec.decode(DownloadedSpeechModel.self, from: $0) }
expect(back == fresh, "round trip")
expect(ParakeetLayout.spec(for: "ultra").parts.contains("JointDecisionv3.mlmodelc") && ParakeetLayout.spec(for: nil).flavor == "v3"
       && ParakeetLayout.spec(for: "tdtJa").vocabulary == "vocab.json" && ParakeetLayout.spec(for: "tdtCtc110m").parts.count == 3, "specs")

print(failed == 0 ? "All model list checks passed" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)
