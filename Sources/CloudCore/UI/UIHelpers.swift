import ConsoleKitTerminal
import Foundation
import Synchronization

extension UI {
    public static func newLine() {
        cli.output("", newLine: true)
    }
}

extension UI {
    public static func clear(_ type: ConsoleClear) {
        cli.clear(type)
    }

    public static func clearScreen() {
        cli.clear(.screen)
    }

    public static func clearLine() {
        cli.clear(.line)
    }
}

extension UI {
    public enum ColumnSize: Int {
        case small = 3
        case medium = 12
        case large = 32
    }

    public static func write(
        _ text: String,
        width: ColumnSize? = nil,
        color: ConsoleColor? = nil,
        bold: Bool = false,
        newLine: Bool = false
    ) {
        var text = text
        if let width, text.count < width.rawValue {
            text = text.padding(toLength: width.rawValue, withPad: " ", startingAt: 0)
        }
        cli.output(
            "\(text)",
            style: .init(color: color, isBold: bold),
            newLine: newLine
        )
    }
}

extension UI {
    public static func writeBlock(_ text: String, color: ConsoleColor = .yellow, bold: Bool = false) {
        let lines = text.split(separator: .newlineSequence)
        for line in lines {
            UI.write("|", width: .small, color: color, bold: true)
            UI.write("\(line)", bold: bold)
            UI.newLine()
        }
    }

    public static func writeBlock(key: String, value: String) {
        UI.write("|", width: .small, color: .yellow, bold: true)
        UI.write("\(key) ", width: .medium, bold: true)
        UI.write("\(value)")
        UI.newLine()
    }
}

extension UI {
    public static func writeOutputs(_ outputs: [String: AnyCodable]) {
        guard !outputs.isEmpty else {
            UI.writeBlock("No outputs")
            return
        }
        for key in outputs.keys.sorted() {
            guard !Outputs.isInternalKey(key) else {
                continue
            }
            let value = outputs[key]!
            UI.writeBlock(key: key, value: "\(value)")
        }
    }
}

extension UI {
    public static func writeWarnings(_ warnings: [String]) {
        for warning in warnings {
            writeBlock(warning, color: .yellow)
        }
    }
}

extension UI {
    public static func error(_ error: Error) {
        Self.error("\(error)")
    }

    public static func error(_ error: String) {
        writeBlock(error, color: .red, bold: false)
    }
}

extension UI {
    public final class Spinner: Sendable {
        /// Only one indicator can own the terminal. An enclosing command can
        /// finish while a concurrent download is still displaying its progress.
        private struct Display: Sendable {
            var active: [Spinner] = []
            var indicator: ActivityIndicator<CustomActivity>?

            mutating func redraw(lines: [Substring] = []) {
                if let indicator {
                    indicator.succeed()
                    cli.clear(lines: 1)
                    self.indicator = nil
                }
                guard let label = active.last?.label else { return }

                let frames = Spinner.frames.map { frame in
                    var fragments: [ConsoleTextFragment] = [
                        .init(string: "\(frame) \(label)\n", style: .init(color: .cyan, isBold: false))
                    ]
                    for line in lines {
                        fragments.append(.init(string: "  └─  ", style: .init(color: .yellow, isBold: false)))
                        fragments.append(.init(string: "\(line)\n", style: .init(color: nil, isBold: false)))
                    }
                    return ConsoleText(fragments: fragments)
                }
                indicator = cli.customActivity(frames: frames, success: "", failure: "")
                indicator?.start()
            }
        }

        private static let display = Mutex(Display())
        private static let frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]
        private let label: String
        private let messages = Mutex([String]())

        public var warnings: [String] { messages.withLock { $0 } }

        fileprivate init(label: String) {
            self.label = label
            Self.display.withLock {
                $0.active.append(self)
                $0.redraw()
            }
        }

        public func push(_ line: String?) {
            guard let line, line != "." else { return }
            Self.display.withLock { display in
                guard display.active.contains(where: { $0 === self }) else { return }
                if line.isWarning { messages.withLock { $0.append(line) } }
                guard display.active.last === self else { return }
                let width = max(0, cli.size.width - 10)
                let lines = line.split(separator: .newlineSequence)
                    .map { sanitizeLine(String($0)).prefix(width) }
                    .filter { !$0.isEmpty }
                    .suffix(3)
                if !lines.isEmpty { display.redraw(lines: Array(lines)) }
            }
        }

        public func stop() {
            Self.display.withLock { display in
                guard let index = display.active.firstIndex(where: { $0 === self }) else { return }
                display.active.remove(at: index)
                if index == display.active.count { display.redraw() }
            }
        }

        private func sanitizeLine(_ input: String) -> String {
            let regex = try! Regex("[^0-9A-Za-z+-_.,:;!? ]")
            return input.replacing(regex, with: "").trimmingCharacters(in: .whitespaces)
        }
    }

    public static func spinner(label: String) -> Spinner {
        Spinner(label: label)
    }
}
