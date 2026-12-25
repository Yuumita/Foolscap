import Foundation

/// Maths the way people type it: `2x sin x`, `sin^2 x`, `|x| - 1`, `e^(-x²)`, `√(1 - x^2)`.
/// Reading it once gives a function that is quick to work out for thousands of points.
public struct Formula {
    public struct Variables: OptionSet {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let x = Variables(rawValue: 1), y = Variables(rawValue: 2), t = Variables(rawValue: 4)
    }

    /// Something that can't be read, said in a way that helps to fix it.
    public struct Problem: Error, Equatable {
        public let text: String
    }

    typealias Function = (_ x: Double, _ y: Double, _ t: Double) -> Double

    public let variables: Variables
    let function: Function

    public init(_ text: String) throws {
        guard text.count <= 300 else { throw Problem(text: "This is too long.") }
        var reader = try Reader(text)
        function = try reader.readAll()
        variables = reader.variables
    }

    public func value(x: Double = 0, y: Double = 0, t: Double = 0) -> Double { function(x, y, t) }

    /// A plain number, which may be written as `2pi` or `1/3`.
    public static func number(_ text: String) -> Double? {
        guard let formula = try? Formula(text), formula.variables.isEmpty else { return nil }
        let value = formula.value()
        return value.isFinite ? value : nil
    }

    // MARK: Reading

    private enum Token: Equatable {
        case number(Double), variable(Variables), function(String), symbol(Character)
    }

    static let functions: [String: (Double) -> Double] = [
        "sin": sin, "cos": cos, "tan": tan, "sec": { 1 / cos($0) }, "csc": { 1 / sin($0) }, "cot": { 1 / tan($0) },
        "asin": asin, "acos": acos, "atan": atan, "arcsin": asin, "arccos": acos, "arctan": atan,
        "sinh": sinh, "cosh": cosh, "tanh": tanh, "exp": exp, "ln": log, "log": log10, "sqrt": { $0.squareRoot() }, "cbrt": cbrt,
        "abs": { Swift.abs($0) }, "floor": { $0.rounded(.down) }, "ceil": { $0.rounded(.up) }, "round": { $0.rounded() },
        "sign": { $0 > 0 ? 1 : $0 < 0 ? -1 : 0 }, "sgn": { $0 > 0 ? 1 : $0 < 0 ? -1 : 0 },
    ]
    private static let names = functions.keys.sorted { $0.count > $1.count }

    private struct Reader {
        private var tokens: [Token] = []
        private var i = 0
        private var bars = 0
        private(set) var variables: Variables = []

        init(_ text: String) throws {
            var rest = Substring(text.lowercased())
            for (sign, plain) in [("²", "^2"), ("³", "^3"), ("⁴", "^4"), ("−", "-"), ("–", "-"), ("·", "*"), ("×", "*"), ("÷", "/"), ("**", "^"), ("[", "("), ("]", ")")] {
                rest = Substring(rest.replacingOccurrences(of: sign, with: plain))
            }
            // The whole word goes into the message if a part of it can't be read.
            var word = "", inWord = false
            while let c = rest.first {
                if !c.isLetter { inWord = false }
                if c.isWhitespace { rest.removeFirst(); continue }
                if c.isASCII, c.isNumber || c == "." {
                    let digits = rest.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
                    guard let value = Double(digits) else { throw Problem(text: "“\(digits)” isn’t a number.") }
                    tokens.append(.number(value))
                    rest = rest.dropFirst(digits.count)
                    continue
                }
                if c.isLetter {
                    if !inWord { word = String(rest.prefix { $0.isLetter }) }
                    inWord = true
                    if let name = Formula.names.first(where: { rest.hasPrefix($0) }) {
                        tokens.append(.function(name))
                        rest = rest.dropFirst(name.count)
                        continue
                    }
                    let sign: (Int, Token)?
                    switch c {
                    case "p" where rest.hasPrefix("pi"): sign = (2, .number(.pi))
                    case "t" where rest.hasPrefix("theta"): sign = (5, .variable(.t))
                    case "π": sign = (1, .number(.pi))
                    case "e": sign = (1, .number(M_E))
                    case "x": sign = (1, .variable(.x))
                    case "y": sign = (1, .variable(.y))
                    case "t", "θ": sign = (1, .variable(.t))
                    default: sign = nil
                    }
                    guard let (length, token) = sign else { throw Problem(text: "I don’t know “\(word)”.") }
                    tokens.append(token)
                    rest = rest.dropFirst(length)
                    continue
                }
                guard "+-*/^()|√".contains(c) else { throw Problem(text: "I can’t read “\(c)” here.") }
                tokens.append(.symbol(c))
                rest.removeFirst()
            }
        }

        private var next: Token? { i < tokens.count ? tokens[i] : nil }
        private mutating func take(_ c: Character) -> Bool {
            guard next == .symbol(c) else { return false }
            i += 1
            return true
        }

        mutating func readAll() throws -> Function {
            guard !tokens.isEmpty else { throw Problem(text: "Type a formula, such as sin x.") }
            let all = try sum()
            guard next == nil else { throw Problem(text: next == .symbol(")") ? "There is a “)” too many." : "Something is missing here.") }
            return all
        }

        private mutating func sum() throws -> Function {
            var left = try product()
            while true {
                let a = left
                if take("+") { let b = try product(); left = { a($0, $1, $2) + b($0, $1, $2) } }
                else if take("-") { let b = try product(); left = { a($0, $1, $2) - b($0, $1, $2) } }
                else { return left }
            }
        }

        /// Whether something follows that is multiplied without a sign, as in `2x` or `x(x+1)`.
        private var hasFactor: Bool {
            switch next {
            case .number, .variable, .function, .symbol("("), .symbol("√"): true
            case .symbol("|"): bars == 0
            default: false
            }
        }

        private mutating func product() throws -> Function {
            var left = try signed()
            while true {
                let a = left
                if take("*") { let b = try signed(); left = { a($0, $1, $2) * b($0, $1, $2) } }
                else if take("/") { let b = try signed(); left = { a($0, $1, $2) / b($0, $1, $2) } }
                else if hasFactor { let b = try power(); left = { a($0, $1, $2) * b($0, $1, $2) } }
                else { return left }
            }
        }

        private mutating func signed() throws -> Function {
            var isNegative = false
            while next == .symbol("-") || next == .symbol("+") {
                if next == .symbol("-") { isNegative.toggle() }
                i += 1
            }
            let a = try power()
            return isNegative ? { -a($0, $1, $2) } : a
        }

        private mutating func power() throws -> Function { try raised(try single()) }

        /// Brackets in brackets in brackets. Nobody needs many, and too many would be more than the computer can follow.
        private var depth = 0
        private mutating func goDeeper() throws {
            depth += 1
            guard depth <= 40 else { throw Problem(text: "There are too many brackets inside each other.") }
        }

        private mutating func raised(_ base: @escaping Function) throws -> Function {
            guard take("^") else { return base }
            try goDeeper()
            defer { depth -= 1 }
            let start = i, exponent = try signed()
            // x^(1/3) of a negative number has a real answer, which `pow` doesn't know.
            if let root = oddRoot(tokens[start..<i]) {
                return { x, y, t in
                    let b = base(x, y, t)
                    return b < 0 ? (root.top % 2 == 0 ? 1 : -1) * pow(-b, Double(root.top) / Double(root.bottom)) : pow(b, Double(root.top) / Double(root.bottom))
                }
            }
            return { pow(base($0, $1, $2), exponent($0, $1, $2)) }
        }

        private func oddRoot(_ tokens: ArraySlice<Token>) -> (top: Int, bottom: Int)? {
            let t = Array(tokens)
            guard t.count == 5, t[0] == .symbol("("), case .number(let a) = t[1], t[2] == .symbol("/"), case .number(let b) = t[3],
                let top = Int(exactly: a), let bottom = Int(exactly: b), bottom % 2 == 1 else { return nil }
            return (top, bottom)
        }

        private mutating func inBrackets() throws -> Function {
            let outer = bars
            bars = 0
            defer { bars = outer }
            let inner = try sum()
            guard take(")") else { throw Problem(text: "A “)” is missing.") }
            return inner
        }

        private mutating func single() throws -> Function {
            guard let token = next else { throw Problem(text: "Something is missing at the end.") }
            i += 1
            try goDeeper()
            defer { depth -= 1 }
            switch token {
            case .number(let value): return { _, _, _ in value }
            case .variable(let v):
                variables.insert(v)
                return v == .x ? { x, _, _ in x } : v == .y ? { _, y, _ in y } : { _, _, t in t }
            case .symbol("("): return try inBrackets()
            case .symbol("|"):
                bars += 1
                let inner = try sum()
                bars -= 1
                guard take("|") else { throw Problem(text: "A “|” is missing.") }
                return { Swift.abs(inner($0, $1, $2)) }
            case .symbol("√"):
                let inner = try single()
                return { inner($0, $1, $2).squareRoot() }
            case .function(let name): return try applied(name)
            case .symbol(let c): throw Problem(text: "Something is missing before “\(c)”.")
            }
        }

        /// `sin x`, `sin 2x`, `sin(x)` and `sin² x`. Without brackets it goes on until a sign or the next function.
        private mutating func applied(_ name: String) throws -> Function {
            let f = Formula.functions[name]!
            var exponent: Function?
            if take("^") {
                let isInverse = next == .symbol("-")
                exponent = try signedNumber()
                if isInverse { throw Problem(text: "Write arc\(name) or 1/\(name) instead of \(name)^-1.") }
            }
            let argument: Function
            if take("(") {
                argument = try inBrackets()
            } else {
                let isNegative = take("-")
                guard hasFactor else { throw Problem(text: "“\(name)” of what?") }
                var inner = try power()
                while hasFactor, !isFunction {
                    let a = inner, b = try power()
                    inner = { a($0, $1, $2) * b($0, $1, $2) }
                }
                let all = inner
                argument = isNegative ? { -all($0, $1, $2) } : all
            }
            if let exponent { return { pow(f(argument($0, $1, $2)), exponent($0, $1, $2)) } }
            return { f(argument($0, $1, $2)) }
        }

        private var isFunction: Bool { if case .function = next { true } else { false } }

        private mutating func signedNumber() throws -> Function {
            let isNegative = take("-")
            let value = try single()
            return isNegative ? { -value($0, $1, $2) } : value
        }
    }
}
