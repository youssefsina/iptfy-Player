import Foundation
import Observation

/// Drives the "Test Connection" sheet. The URL stays in memory; only the
/// sanitized report is shown or copied.
@MainActor
@Observable
final class ConnectionTestViewModel: Identifiable {
    enum State: Equatable {
        case running
        case finished(ConnectionReport)
    }

    let id = UUID()
    /// "http://host:8080", safe to display.
    let serverDescription: String
    private(set) var state: State = .running

    @ObservationIgnored private let url: URL
    @ObservationIgnored private let tester: ConnectionTesting

    init(url: URL, tester: ConnectionTesting) {
        self.url = url
        self.tester = tester
        serverDescription = Redactor.describe(url)
    }

    var report: ConnectionReport? {
        if case .finished(let report) = state { report } else { nil }
    }

    func run() async {
        state = .running
        let report = await tester.testConnection(to: url)
        state = .finished(report)
    }
}
