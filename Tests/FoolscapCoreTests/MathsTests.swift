import Foundation
import simd
import Testing

@testable import FoolscapCore

@Suite struct MathsTests {
    let white = InkColor(hex: 0xFFFFFF)

    func value(_ text: String, x: Double = 0, y: Double = 0, t: Double = 0) throws -> Double { try Formula(text).value(x: x, y: y, t: t) }
    func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a - b) < tolerance }

    // MARK: Formulas

    @Test func formulasReadLikeOnPaper() throws {
        let x = 0.7
        let expected: [(String, Double)] = [
            ("2x+1", 2 * x + 1), ("-x^2", -x * x), ("(-x)^2", x * x), ("2^-x", pow(2, -x)), ("2^3^2", 512), ("1/2x", x / 2), ("x/2/2", x / 4), ("1-2-3", -4),
            ("sin x", sin(x)), ("sin 2x", sin(2 * x)), ("sin 2x + 1", sin(2 * x) + 1), ("sin(x)cos(x)", sin(x) * cos(x)), ("2 sin x cos x", 2 * sin(x) * cos(x)),
            ("sin^2 x", sin(x) * sin(x)), ("sin² x + cos² x", 1), ("sin(x)^2", sin(x) * sin(x)), ("sin x^2", sin(x * x)), ("sin -x", sin(-x)), ("x sin x", x * sin(x)),
            ("xsinx", x * sin(x)), ("e^x", exp(x)), ("e^(-x^2)", exp(-x * x)), ("e^-x²", exp(-x * x)), ("ln x", log(x)), ("log 100", 2), ("|x-1|", 1 - x), ("|x-1| + |x|", 1),
            ("2|x|x", 2 * x * x), ("ln|x-1|", log(1 - x)), ("√x", x.squareRoot()), ("√2 x", 2.0.squareRoot() * x), ("sqrt(1-x^2)", (1 - x * x).squareRoot()), ("πx", .pi * x), ("2pi", 2 * .pi),
            ("arctan x", atan(x)), ("x(x+1)(x-1)", x * (x + 1) * (x - 1)), ("3·x − 1", 3 * x - 1), ("x**2", x * x), (".5x", 0.5 * x), ("tanh x", tanh(x)), ("|(|x|-1)|", 1 - x),
            ("  SIN X ", sin(x)), ("[x+1]/2", (x + 1) / 2),
        ]
        for (text, answer) in expected { #expect(near(try value(text, x: x), answer), "\(text)") }
        #expect(near(try value("x^(1/3)", x: -8), -2))
        #expect(near(try value("x^(2/3)", x: -8), 4))
        #expect(near(try value("cbrt x", x: -27), -3))
        #expect(Formula.number("2pi") == 2 * .pi && Formula.number("-1/4") == -0.25 && Formula.number("x") == nil && Formula.number("1/0") == nil && Formula.number("") == nil)
    }

    @Test func whatCantBeReadIsExplained() {
        for (text, part) in [("sinn x", "“sinn”"), ("q+1", "“q”"), ("(x+1", "missing"), ("x+1)", "too many"), ("|x", "missing"), ("x+", "missing at the end"), ("*x", "before"), ("sin", "of what"),
                             ("sin^-1 x", "arcsin"), ("1.2.3", "isn’t a number"), ("x $ 2", "can’t read"), ("", "Type a formula"), (String(repeating: "x", count: 400), "too long")] {
            #expect { try Formula(text) } throws: { error in
                guard let problem = error as? Formula.Problem else { return false }
                return problem.text.contains(part)
            }
        }
        for text in ["x^2 + y^2", "y = 2 = x", "r = x", "(x, t)", "1 = 1", "y = "] { #expect(Graph.problem(with: text) != nil, "\(text)") }
        for text in ["", "  ", "sin x", "y = x^2", "f(x) = x^3", "g(t) = t", "x = 2", "x = y^2", "r = 1 + cos θ", "r(t) = t", "(cos t, sin 2t)", "x^2 + y^2 = 1", "y^2 = x^3 - x", "y = x y"] {
            #expect(Graph.problem(with: text) == nil, "\(text)")
        }
    }

    @Test func nothingYouTypeCanBreakIt() {
        var random = SystemRandomNumberGenerator()
        let bits = ["x", "y", "t", "e", "pi", "sin", "ln", "√", "|", "(", ")", "^", "/", "*", "-", "+", "=", ",", "2", "0", ".5", " ", "r", "θ", "²", "é", "👨‍👩‍👧", "tan", "abs"]
        for _ in 0..<3000 {
            let text = (0..<Int.random(in: 1...14, using: &random)).map { _ in bits.randomElement(using: &random)! }.joined()
            guard let plot = try? Plot(text), Int.random(in: 0..<4) == 0 else { continue }
            for run in plot.curves(x: -5...5, y: -3...3, t: 0...6) {
                #expect(run.allSatisfy { $0.x >= -1e-6 && $0.x <= 1 + 1e-6 && $0.y >= -1e-6 && $0.y <= 1 + 1e-6 }, "\(text)")
            }
        }
        for bit in ["(", "√", "x^", "|", "sin ", "sin(", "2(", "-("] {
            let deep = String(repeating: bit, count: 290 / bit.count)
            _ = try? Formula(deep)
            _ = (try? Formula(deep + "x"))?.value(x: 1)
        }
        #expect((try? Formula(String(repeating: "(", count: 20) + "x" + String(repeating: ")", count: 20))) != nil)
        #expect((try? Formula(String(repeating: "+x", count: 150)))?.value(x: 1) == 150)
        #expect((try? Formula(String(repeating: "-", count: 290) + "x")) != nil)
    }

    // MARK: Curves

    func curves(_ text: String, x: ClosedRange<Double> = -5...5, y: ClosedRange<Double> = -3...3, t: ClosedRange<Double> = 0...(2 * .pi)) throws -> [[SIMD2<Double>]] {
        try Plot(text).curves(x: x, y: y, t: t).map { $0.map { SIMD2(x.lowerBound + $0.x * (x.upperBound - x.lowerBound), y.lowerBound + $0.y * (y.upperBound - y.lowerBound)) } }
    }

    @Test func curvesRunWhereTheyShould() throws {
        let wave = try curves("sin x")
        #expect(wave.count == 1 && wave[0].allSatisfy { near($0.y, sin($0.x), 1e-6) } && near(wave[0].first!.x, -5) && near(wave[0].last!.x, 5))
        // Half a circle: it begins and ends exactly on the axis.
        let arch = try curves("√(1 - x^2)")
        #expect(arch.count == 1 && near(arch[0].first!.x, -1, 1e-6) && near(arch[0].last!.x, 1, 1e-6) && near(arch[0].first!.y, 0, 1e-3))
        // Never joined across infinity.
        let hyperbola = try curves("1/x")
        #expect(hyperbola.count == 2 && hyperbola.allSatisfy { run in run.allSatisfy { ($0.x < 0) == (run[0].x < 0) } })
        #expect(near(hyperbola[0].last!.y, -3, 1e-6) && near(hyperbola[1].first!.y, 3, 1e-6), "and it reaches the edge")
        #expect(try curves("tan x").count == 3)
        #expect(try curves("floor x").count == 7, "steps stay apart")
        #expect(try curves("sin(x)/x").count == 1, "one missing point leaves no gap")
        #expect(try curves("x^2").allSatisfy { $0.allSatisfy { $0.y <= 3 + 1e-9 } })
        #expect(try curves("x + 100").isEmpty)
        #expect(try curves("√(-1 - x^2)").isEmpty)
    }

    @Test func otherKindsOfCurves() throws {
        let line = try curves("x = 2")
        #expect(line.count == 1 && line[0].allSatisfy { $0.x == 2 || near($0.x, 2) })
        for text in ["x^2 + y^2 = 4", "r = 2", "(2cos t, 2 sin t)"] {
            let circle = try curves(text)
            #expect(circle.count == 1, "\(text)")
            #expect(circle.joined().allSatisfy { near(simd_length($0), 2, 0.002) }, "\(text)")
            #expect(simd_distance(circle[0].first!, circle[0].last!) < 0.02, "\(text) closes")
        }
        let elliptic = try curves("y^2 = x^3 - x")
        #expect(elliptic.count == 2, "an oval and a branch")
        #expect(try curves("x y = 1").count == 2)
        #expect(try curves("y = 1/(x - 1) + y - y").count >= 1)
        #expect(try curves("x^2 + y^2 = -1").isEmpty)
        let rose = try curves("r = 2 sin 3t")
        #expect(rose.count == 1 && rose[0].count > 500)
    }

    @Test func curvesAreQuick() throws {
        for text in ["sin x", "sin(1/x)", "tan(x^2)", "x^2 + y^2 = 4", "sin(x y) = cos(x + y)", "r = t"] {
            let plot = try Plot(text)
            let time = work { _ = plot.curves(x: -5...5, y: -3...3, t: 0...100) }
            #expect(time < 1.5, "\(text) took \(time) s")
        }
    }

    // MARK: Graphs

    @Test func graphsFillTheirBox() {
        var graph = Graph()
        graph.formulas = ["sin x", "x^2 - 2", ""]
        let red = InkColor(hex: 0xFF0000), box = CGRect(x: 100, y: 50, width: 900, height: 540)
        let strokes = graph.strokes(graph.curves(), in: box, colors: [red, white], axis: white, width: 6, lineStyle: .dashed)
        #expect(strokes.count == 2 + 8 + 4 + 2, "axes, marks and curves (\(strokes.count))")
        #expect(strokes.filter { $0.color == red }.count == 1 && strokes.filter { $0.lineStyle == .dashed }.count == 2)
        #expect(strokes.allSatisfy { box.insetBy(dx: -12, dy: -12).contains($0.bounds) })
        #expect(strokes.allSatisfy { !$0.isFixed && $0.clock.totalHandTime > 0.02 })
        let wave = strokes.first { $0.color == red }!
        #expect(wave.points.allSatisfy { p in
            let x = (Double(p.x) - 100) / 90 - 5, y = 3 - (Double(p.y) - 50) / 90
            return near(y, sin(x), 0.02)
        })
        graph.fixesAxes = true
        graph.showsGrid = true
        let fixed = graph.strokes(graph.curves(), in: box, colors: [red], axis: white, width: 6, lineStyle: .solid)
        #expect(fixed.filter { !$0.isFixed }.count == 2 && fixed.count > 22)
        graph.left = "5"
        #expect(graph.x == nil && graph.curves().allSatisfy(\.isEmpty))
        #expect(graph.strokes(graph.curves(), in: box, colors: [red], axis: white, width: 6, lineStyle: .solid).isEmpty)
    }

    @Test func graphSettings() throws {
        var graph = Graph()
        graph.isEven = true
        let box = graph.box(from: SIMD2(500, 500), to: SIMD2(0, 0))
        #expect(near(box.width / box.height, 10 / 6) && box.maxX == 500 && box.maxY == 500)
        graph.formulas = ["x^2"]
        graph.fitHeight()
        #expect(graph.y!.lowerBound <= 0 && graph.y!.lowerBound > -4 && graph.y!.upperBound >= 25 && graph.y!.upperBound < 32, "\(graph.bottom) to \(graph.top)")
        graph.formulas = ["1/x"]
        graph.fitHeight()
        #expect(graph.y!.upperBound < 40, "infinity isn't fitted: \(graph.top)")
        graph.formulas = ["7"]
        graph.fitHeight()
        #expect(graph.y != nil && graph.y!.contains(7))
        (graph.left, graph.right) = ("-2pi", "2pi")
        #expect(Graph.marks(graph.x!, length: 900, inPi: true).contains { near($0, .pi) })
        #expect(Graph.marks(-5...5, length: 900, inPi: false).count == 11)
        #expect(Graph.marks(-500...500, length: 900, inPi: false).count == 11)
        #expect(try JSONDecoder().decode(Graph.self, from: JSONEncoder().encode(graph)) == graph)
        #expect(try JSONDecoder().decode(Graph.self, from: Data("{}".utf8)) == Graph())
        #expect(Graph.text(0.1 + 0.2) == "0.3" && Graph.text(-0.0) == "0" && Formula.number(Graph.text(1e-7)) != nil && Formula.number(Graph.text(12_345_678)) == 12_345_678)
    }

    // MARK: Shapes

    @Test func everyShapeStaysWithItsDrag() {
        var options = ShapeOptions()
        for brackets in ShapeOptions.Brackets.allCases {
            options.brackets = brackets
            for shape in ShapeKind.allCases where shape != .graph {
                for (a, b) in [(SIMD2<Float>(100, 100), SIMD2<Float>(500, 400)), (SIMD2(500, 400), SIMD2(100, 100)), (SIMD2(100, 100), SIMD2(100, 400)), (SIMD2(100, 100), SIMD2(101, 100)), (SIMD2(9, 9), SIMD2(9, 9))] {
                    for regular in [false, true] {
                        let strokes = shape.strokes(from: a, to: b, regular: regular, color: white, width: 6, lineStyle: .solid, options: options)
                        #expect(!strokes.isEmpty, "\(shape)")
                        #expect(strokes.allSatisfy { s in !s.points.isEmpty && s.points.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.t.isFinite } }, "\(shape)")
                        #expect(strokes.allSatisfy { s in zip(s.points, s.points.dropFirst()).allSatisfy { $1.t > $0.t } }, "\(shape) goes forward in time")
                        let reach = CGFloat(simd_distance(a, b)) * 1.5 + 60
                        #expect(strokes.allSatisfy { CGRect(x: CGFloat(a.x) - reach, y: CGFloat(a.y) - reach, width: reach * 2, height: reach * 2).contains($0.bounds) }, "\(shape)")
                    }
                }
            }
        }
        options.rows = 2
        options.columns = 4
        #expect(ShapeKind.grid.pieces(from: .zero, to: SIMD2(400, 200), regular: false, width: 6, options: options).count == 1 + 3 + 1)
        options.sides = 5
        let pentagon = ShapeKind.polygon.strokes(from: .zero, to: SIMD2(300, 300), regular: false, color: white, width: 4, lineStyle: .solid, options: options)[0]
        #expect(abs(pentagon.bounds.width - 304) < 4 && abs(pentagon.bounds.height - 304) < 4, "a polygon fills its box")
        // A right angle gets a square instead of an arc.
        #expect(ShapeKind.angle.pieces(from: SIMD2(0, 0), to: SIMD2(5, -300), regular: true, width: 6)[1].points.contains { near(Double($0.x), 43.4, 0.1) && near(Double($0.y), -43.4, 0.1) })
        #expect((try? JSONDecoder().decode(ShapeOptions.self, from: Data(#"{"sides":99,"rows":-4}"#.utf8)))?.sides == 12)
    }

    @Test func pointsSnapToTheGuidesOnScreen() {
        var project = Project()
        project.guideSpacing = 60
        project.guides = .grid
        // Measured from the middle of the frame, as they are drawn.
        #expect(project.snapped(SIMD2(970, 551)) == SIMD2(960, 540) && project.snapped(SIMD2(995, 575)) == SIMD2(1020, 600))
        project.guides = .graph
        #expect(project.snapped(SIMD2(970, 551)) == SIMD2(972, 552))
        project.guides = .lines
        #expect(project.snapped(SIMD2(971, 551)) == SIMD2(971, 540))
        project.guides = .none
        #expect(project.snapped(SIMD2(971, 551)) == SIMD2(971, 551))
        project.guides = .isometric
        let corner = project.snapped(SIMD2(1000, 580))
        #expect(simd_distance(corner, SIMD2(960 + 60 * 0.8660254, 570)) < 0.01)
        #expect(project.snapped(corner) == corner || simd_distance(project.snapped(corner), corner) < 0.01)
        var sketch = Project(kind: .sketch)
        sketch.paper = .a4
        sketch.guides = .dots
        sketch.guideSpacing = 60
        #expect(sketch.snapped(SIMD2(65, 1754 + 65)) == SIMD2<Float>(60, 1814), "every page starts afresh")
    }
}
