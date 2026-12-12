import Testing

@testable import CloudGCP

struct DurationTests {
    @Test("Protobuf duration strings use the canonical 3, 6, or 9 fractional digits")
    func fractionalSeconds() {
        #expect(Duration.seconds(5).protobufString == "5s")
        #expect(Duration.milliseconds(500).protobufString == "0.500s")
        #expect(Duration.microseconds(500).protobufString == "0.000500s")
        #expect(Duration.nanoseconds(500).protobufString == "0.000000500s")
        #expect((Duration.seconds(1) + .milliseconds(250)).protobufString == "1.250s")
        #expect((Duration.seconds(1) + .microseconds(250_100)).protobufString == "1.250100s")
    }

    @Test(
        "Floating-point duration factories round representation noise to nanoseconds",
        arguments: [1.1, 2.7, 100.1]
    )
    func floatingPointFactories(value: Double) {
        let duration = value == 100.1 ? Duration.milliseconds(value) : .seconds(value)
        let expected = value == 100.1 ? "0.100100s" : "\(value)00s"
        #expect(duration.protobufString == expected)
    }

    @Test("Computed fractional durations do not trap")
    func computedFraction() {
        #expect((Duration.seconds(10) / 3).protobufString == "3.333333333s")
    }
}
