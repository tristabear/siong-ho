import CoreML
import Foundation

public enum ModelError: Error {
    case missingOutput(String)
    case badShape([Int])
}

/// Reads a float32 MLMultiArray of shape [1, rows, cols] into rows,
/// honouring its strides.
func rows(of array: MLMultiArray) throws -> [[Float]] {
    let shape = array.shape.map(\.intValue)
    guard shape.count == 3, shape[0] == 1 else { throw ModelError.badShape(shape) }
    let (r, c) = (shape[1], shape[2])
    let strides = array.strides.map(\.intValue)
    var out = [[Float]](repeating: [Float](repeating: 0, count: c), count: r)
    switch array.dataType {
    case .float32:
        array.withUnsafeBufferPointer(ofType: Float.self) { p in
            for i in 0..<r {
                for j in 0..<c { out[i][j] = p[i * strides[1] + j * strides[2]] }
            }
        }
    #if !arch(x86_64)  // Float16 does not exist on Intel Macs
    case .float16:
        array.withUnsafeBufferPointer(ofType: Float16.self) { p in
            for i in 0..<r {
                for j in 0..<c { out[i][j] = Float(p[i * strides[1] + j * strides[2]]) }
            }
        }
    #endif
    default:
        for i in 0..<r {
            for j in 0..<c { out[i][j] = array[[0, i, j] as [NSNumber]].floatValue }
        }
    }
    return out
}

/// The converted wav2vec2 alignment model.
public final class CoreMLCTCModel: CTCModel {
    let model: MLModel

    public init(compiledModelURL: URL, computeUnits: MLComputeUnits = .all) throws {
        let config = MLModelConfiguration()
        config.computeUnits = computeUnits
        model = try MLModel(contentsOf: compiledModelURL, configuration: config)
    }

    public func logits(waveform: [Float]) throws -> [[Float]] {
        let input = try MLMultiArray(shape: [1, NSNumber(value: waveform.count)], dataType: .float32)
        input.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in
            for i in waveform.indices { p[i] = waveform[i] }
        }
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["waveform": input]))
        guard let logits = out.featureValue(for: "logits")?.multiArrayValue else {
            throw ModelError.missingOutput("logits")
        }
        return try rows(of: logits)
    }
}

/// A converted CKIP BERT token classifier (word segmentation or POS).
public final class CoreMLTokenClassifier: TokenClassifier {
    let model: MLModel

    public init(compiledModelURL: URL, computeUnits: MLComputeUnits = .all) throws {
        let config = MLModelConfiguration()
        config.computeUnits = computeUnits
        model = try MLModel(contentsOf: compiledModelURL, configuration: config)
    }

    public func logits(ids: [Int32]) throws -> [[Float]] {
        let n = NSNumber(value: ids.count)
        let idArray = try MLMultiArray(shape: [1, n], dataType: .int32)
        let mask = try MLMultiArray(shape: [1, n], dataType: .int32)
        idArray.withUnsafeMutableBufferPointer(ofType: Int32.self) { p, _ in
            for i in ids.indices { p[i] = ids[i] }
        }
        mask.withUnsafeMutableBufferPointer(ofType: Int32.self) { p, _ in
            for i in ids.indices { p[i] = 1 }
        }
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "input_ids": idArray, "attention_mask": mask,
        ]))
        guard let logits = out.featureValue(for: "logits")?.multiArrayValue else {
            throw ModelError.missingOutput("logits")
        }
        return try rows(of: logits)
    }
}

/// Everything the on-device pipeline needs from disk: the three compiled
/// models and the vocabulary files written by tools/parity/convert_models.py.
public struct ModelBundle {
    public let aligner: ForcedAligner
    public let segmenter: CkipWordSegmenter
    public let tagger: CkipPosTagger

    /// `directory` holds align.mlmodelc, ws.mlmodelc, pos.mlmodelc,
    /// align-vocab.json, ckip-vocab.txt, ws-meta.json and pos-meta.json.
    ///
    /// Both default to the CPU, measured on an iPhone 17 Pro Max (iOS 27):
    /// - CPU: a 2-minute recording aligned in 7 s, every timestamp and line
    ///   break identical to the Python pipeline (tools/parity/compare.py).
    /// - GPU: the first 50-second alignment window had not finished after
    ///   7 minutes (variable-length input is recompiled for each shape).
    /// - Neural Engine: iOS killed the app as the CKIP models ran, and it
    ///   only computes in 16-bit, which moved alignment timestamps.
    public init(directory: URL, computeUnits: MLComputeUnits = .cpuOnly,
                alignComputeUnits: MLComputeUnits = .cpuOnly) throws {
        struct Meta: Decodable {
            let cls_token_id: Int32
            let sep_token_id: Int32
            let unk_token_id: Int32
            let model_max_length: Int
            let id2label: [String: String]
        }
        let alignVocab = try JSONDecoder().decode(
            [String: Int].self, from: Data(contentsOf: directory.appendingPathComponent("align-vocab.json")))
        let ckipTokens = try String(contentsOf: directory.appendingPathComponent("ckip-vocab.txt"), encoding: .utf8)
            .components(separatedBy: "\n").dropLast()
        let wsMeta = try JSONDecoder().decode(Meta.self, from: Data(contentsOf: directory.appendingPathComponent("ws-meta.json")))
        let posMeta = try JSONDecoder().decode(Meta.self, from: Data(contentsOf: directory.appendingPathComponent("pos-meta.json")))

        func vocab(_ m: Meta) -> CkipVocabulary {
            CkipVocabulary(tokens: Array(ckipTokens), clsID: m.cls_token_id, sepID: m.sep_token_id,
                           unkID: m.unk_token_id, modelMaxLength: m.model_max_length)
        }

        aligner = ForcedAligner(
            model: try CoreMLCTCModel(compiledModelURL: directory.appendingPathComponent("align.mlmodelc"),
                                      computeUnits: computeUnits == .cpuOnly ? .cpuOnly : alignComputeUnits),
            vocabulary: alignVocab)
        segmenter = CkipWordSegmenter(
            vocab: vocab(wsMeta),
            model: try CoreMLTokenClassifier(compiledModelURL: directory.appendingPathComponent("ws.mlmodelc"),
                                             computeUnits: computeUnits))
        tagger = CkipPosTagger(
            vocab: vocab(posMeta),
            model: try CoreMLTokenClassifier(compiledModelURL: directory.appendingPathComponent("pos.mlmodelc"),
                                             computeUnits: computeUnits),
            labels: Dictionary(uniqueKeysWithValues: posMeta.id2label.map { (Int($0.key)!, $0.value) }))
    }
}
