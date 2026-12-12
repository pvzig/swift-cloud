enum ServiceInventoryError: Error, Equatable, CustomStringConvertible {
    case incomplete([String])

    var description: String {
        switch self {
        case .incomplete(let locations):
            "Could not inspect Cloud Run services in: \(locations.joined(separator: ", "))."
        }
    }
}
