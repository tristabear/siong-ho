import Foundation

/// The Python pipeline and the web editor both treat text as a sequence of
/// Unicode code points (Python `str` iteration, JavaScript `Array.from`).
/// Swift's `Character` is a grapheme cluster instead, which would disagree
/// on emoji and combining marks, so everything here works on code points to
/// stay in step with the original implementation.
public extension String {
    /// The string split into one-code-point strings.
    var codePoints: [String] {
        unicodeScalars.map { String($0) }
    }

    /// Length in code points, matching Python's `len()`.
    var codePointCount: Int {
        unicodeScalars.count
    }
}

/// Python's `str.isspace()` for a single code point.
func isPythonSpace(_ s: String) -> Bool {
    guard let scalar = s.unicodeScalars.first, s.unicodeScalars.count == 1 else { return false }
    switch scalar.value {
    case 0x09...0x0D, 0x1C...0x1F, 0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A,
         0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
        return true
    default:
        return false
    }
}

/// Python's `round()` on a float: round half to even.
func pythonRound(_ value: Double) -> Int {
    Int(value.rounded(.toNearestOrEven))
}

/// Python's default string ordering: by code point.
func codePointLess(_ a: String, _ b: String) -> Bool {
    a.unicodeScalars.map(\.value).lexicographicallyPrecedes(b.unicodeScalars.map(\.value))
}
