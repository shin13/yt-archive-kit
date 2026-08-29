// Path: apps/macos/Sources/YTArchiveKitDemo/ArchiveClient.swift
// Brief: Call the local ytak bridge for inspection and archive previews.

import Foundation

struct InspectionMetadata: Codable {
    let title: String
    let channel: String
    let playlist: String?
    let playlistItemCount: Int?

    enum CodingKeys: String, CodingKey {
        case title
        case channel
        case playlist
        case playlistItemCount = "playlist_item_count"
    }
}

struct InspectionPayload: Codable {
    let url: String
    let status: String
    let metadata: InspectionMetadata?
    let errorCode: String?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case url
        case status
        case metadata
        case errorCode = "error_code"
        case message
    }
}

struct PreviewVariantRequest: Codable, Sendable {
    let variantID: UUID
    let mode: String
    let preset: String

    enum CodingKeys: String, CodingKey {
        case variantID = "variant_id"
        case mode
        case preset
    }
}

struct PreviewPlanRequest: Codable, Sendable {
    let itemID: UUID
    let url: String
    let variants: [PreviewVariantRequest]

    enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case url
        case variants
    }
}

struct PreviewItem: Codable, Sendable {
    let url: String
    let mode: String
    let preset: String
    let status: String
    let message: String?
    let itemID: UUID
    let variantID: UUID?

    enum CodingKeys: String, CodingKey {
        case url
        case mode
        case preset
        case status
        case message
        case itemID = "item_id"
        case variantID = "variant_id"
    }
}

struct PreviewParent: Codable, Sendable {
    let itemID: UUID
    let status: String
    let variantIDs: [UUID]

    enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case status
        case variantIDs = "variant_ids"
    }
}

struct PreviewPayload: Codable, Sendable {
    let jobID: UUID
    let status: String
    let items: [PreviewItem]
    let parents: [PreviewParent]

    enum CodingKeys: String, CodingKey {
        case jobID = "job_id"
        case status
        case items
        case parents
    }
}

struct PreflightDecision: Codable, Sendable {
    let variantID: UUID
    let disposition: String
    let message: String?

    enum CodingKeys: String, CodingKey {
        case variantID = "variant_id"
        case disposition
        case message
    }
}

struct PreflightPlan: Codable, Sendable {
    let itemID: UUID
    let decisions: [PreflightDecision]

    enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case decisions
    }
}

struct PreflightPayload: Codable, Sendable {
    let replace: Bool
    let plans: [PreflightPlan]
}

struct ArchiveFixtureResult: Codable, Sendable {
    let variantID: UUID
    let status: String

    enum CodingKeys: String, CodingKey {
        case variantID = "variant_id"
        case status
    }
}

private struct FixtureMetadata: Codable {
    let title: String
    let channel: String
}

private struct InspectRequestPayload: Codable {
    let url: String
    let fixtureMetadata: FixtureMetadata?

    enum CodingKeys: String, CodingKey {
        case url
        case fixtureMetadata = "fixture_metadata"
    }
}

private struct PreviewRequestPayload: Codable, Sendable {
    let plans: [PreviewPlanRequest]
}

private struct PreflightRequestPayload: Codable, Sendable {
    let plans: [PreviewPlanRequest]
    let replace: Bool
}

private struct ArchiveRequestPayload: Codable, Sendable {
    let plans: [PreviewPlanRequest]
    let fixtureArchive: Bool
    let outputRoots: [String: String]
    let archiveFile: String
    let fixtureResults: [ArchiveFixtureResult]

    enum CodingKeys: String, CodingKey {
        case plans
        case fixtureArchive = "fixture_archive"
        case outputRoots = "output_roots"
        case archiveFile = "archive_file"
        case fixtureResults = "fixture_results"
    }
}

private struct BridgeRequest: Codable {
    let protocolVersion: Int
    let requestID: UUID
    let operation: String
    let payload: InspectRequestPayload

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case requestID = "request_id"
        case operation
        case payload
    }
}

private struct PreviewBridgeRequest: Codable, Sendable {
    let protocolVersion: Int
    let requestID: UUID
    let operation: String
    let payload: PreviewRequestPayload

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case requestID = "request_id"
        case operation
        case payload
    }
}

private struct PreflightBridgeRequest: Codable, Sendable {
    let protocolVersion: Int
    let requestID: UUID
    let operation: String
    let payload: PreflightRequestPayload

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case requestID = "request_id"
        case operation
        case payload
    }
}

private struct ArchiveBridgeRequest: Codable, Sendable {
    let protocolVersion: Int
    let requestID: UUID
    let operation: String
    let payload: ArchiveRequestPayload

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case requestID = "request_id"
        case operation
        case payload
    }
}

private struct BridgeError: Codable {
    let code: String
    let message: String
}

private struct BridgeResponse: Codable {
    let protocolVersion: Int
    let requestID: UUID
    let ok: Bool
    let payload: InspectionPayload?
    let error: BridgeError?

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case requestID = "request_id"
        case ok
        case payload
        case error
    }
}

private struct PreviewBridgeResponse: Codable, Sendable {
    let protocolVersion: Int
    let requestID: UUID
    let ok: Bool
    let payload: PreviewPayload?
    let error: BridgeError?

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case requestID = "request_id"
        case ok
        case payload
        case error
    }
}

private struct PreflightBridgeResponse: Codable, Sendable {
    let protocolVersion: Int
    let requestID: UUID
    let ok: Bool
    let payload: PreflightPayload?
    let error: BridgeError?

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol_version"
        case requestID = "request_id"
        case ok
        case payload
        case error
    }
}

enum ArchiveClientError: LocalizedError {
    case bridgeUnavailable(String)
    case invalidResponse
    case inspectionFailed(String, String)
    case operationFailed(String)
    case timedOut(String)

    var errorDescription: String? {
        switch self {
        case .bridgeUnavailable(let message): return message
        case .invalidResponse: return "The archive bridge returned an invalid response."
        case .inspectionFailed(_, let message): return message
        case .operationFailed(let message): return message
        case .timedOut(let message): return message
        }
    }
}

protocol ArchiveClient {
    func inspect(url: String) async throws -> InspectionMetadata
    func preflight(plans: [PreviewPlanRequest], replace: Bool) async throws -> PreflightPayload
    func preview(plans: [PreviewPlanRequest]) async throws -> PreviewPayload
    func archive(
        plans: [PreviewPlanRequest], replace: Bool, outputRoots: [String: String]
    ) async throws -> PreviewPayload
}

struct BridgeArchiveClient: ArchiveClient {
    var timeout: TimeInterval = 30

    func inspect(url: String) async throws -> InspectionMetadata {
        try await Task.detached {
            try inspectSynchronously(url: url)
        }.value
    }

    func preflight(plans: [PreviewPlanRequest], replace: Bool) async throws -> PreflightPayload {
        try await Task.detached {
            try preflightSynchronously(plans: plans, replace: replace)
        }.value
    }

    func preview(plans: [PreviewPlanRequest]) async throws -> PreviewPayload {
        try await Task.detached {
            try previewSynchronously(plans: plans)
        }.value
    }

    func archive(
        plans: [PreviewPlanRequest], replace: Bool, outputRoots: [String: String]
    ) async throws -> PreviewPayload {
        try await Task.detached {
            try archiveSynchronously(plans: plans, replace: replace, outputRoots: outputRoots)
        }.value
    }

    private func inspectSynchronously(url: String) throws -> InspectionMetadata {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["ytak-bridge"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.standardError

        let request = BridgeRequest(
            protocolVersion: 1,
            requestID: UUID(),
            operation: "inspect",
            payload: InspectRequestPayload(
                url: url,
                fixtureMetadata: ProcessInfo.processInfo.environment["YTAK_BRIDGE_FIXTURE"] == "1"
                    ? FixtureMetadata(title: "Fixture Video", channel: "Fixture Channel")
                    : nil
            )
        )
        do {
            try process.run()
        } catch {
            throw ArchiveClientError.bridgeUnavailable("Unable to start ytak-bridge: \(error.localizedDescription)")
        }
        let requestData = try JSONEncoder().encode(request)
        input.fileHandleForWriting.write(requestData)
        input.fileHandleForWriting.write(Data([10]))
        try input.fileHandleForWriting.close()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            throw ArchiveClientError.timedOut("Metadata inspection timed out.")
        }

        let responseData = output.fileHandleForReading.readDataToEndOfFile()
        guard let response = try? JSONDecoder().decode(BridgeResponse.self, from: responseData), response.ok else {
            throw ArchiveClientError.invalidResponse
        }
        guard let payload = response.payload else {
            throw ArchiveClientError.invalidResponse
        }
        guard payload.status == "succeeded", let metadata = payload.metadata else {
            throw ArchiveClientError.inspectionFailed(payload.errorCode ?? "inspection_failed", payload.message ?? "Metadata inspection failed.")
        }
        return metadata
    }

    private func preflightSynchronously(plans: [PreviewPlanRequest], replace: Bool) throws -> PreflightPayload {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["ytak-bridge"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.standardError

        let request = PreflightBridgeRequest(
            protocolVersion: 1,
            requestID: UUID(),
            operation: "preflight",
            payload: PreflightRequestPayload(plans: plans, replace: replace)
        )
        do {
            try process.run()
        } catch {
            throw ArchiveClientError.bridgeUnavailable("Unable to start ytak-bridge: \(error.localizedDescription)")
        }
        let requestData = try JSONEncoder().encode(request)
        input.fileHandleForWriting.write(requestData)
        input.fileHandleForWriting.write(Data([10]))
        try input.fileHandleForWriting.close()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            throw ArchiveClientError.timedOut("Preflight request timed out.")
        }

        let responseData = output.fileHandleForReading.readDataToEndOfFile()
        guard let response = try? JSONDecoder().decode(PreflightBridgeResponse.self, from: responseData), response.ok else {
            throw ArchiveClientError.invalidResponse
        }
        guard let payload = response.payload else {
            throw ArchiveClientError.invalidResponse
        }
        return payload
    }

    private func previewSynchronously(plans: [PreviewPlanRequest]) throws -> PreviewPayload {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["ytak-bridge"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.standardError

        let request = PreviewBridgeRequest(
            protocolVersion: 1,
            requestID: UUID(),
            operation: "preview",
            payload: PreviewRequestPayload(plans: plans)
        )
        do {
            try process.run()
        } catch {
            throw ArchiveClientError.bridgeUnavailable("Unable to start ytak-bridge: \(error.localizedDescription)")
        }
        let requestData = try JSONEncoder().encode(request)
        input.fileHandleForWriting.write(requestData)
        input.fileHandleForWriting.write(Data([10]))
        try input.fileHandleForWriting.close()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            throw ArchiveClientError.timedOut("Preview request timed out.")
        }

        let responseData = output.fileHandleForReading.readDataToEndOfFile()
        guard let response = try? JSONDecoder().decode(PreviewBridgeResponse.self, from: responseData), response.ok else {
            throw ArchiveClientError.invalidResponse
        }
        guard let payload = response.payload else {
            throw ArchiveClientError.invalidResponse
        }
        return payload
    }

    private func archiveSynchronously(
        plans: [PreviewPlanRequest], replace: Bool, outputRoots: [String: String]
    ) throws -> PreviewPayload {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["ytak-bridge"]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.standardError

        let fixtureMode = ProcessInfo.processInfo.environment["YTAK_BRIDGE_FIXTURE"] == "1"
        let fixtureRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("ytak-archive-\(UUID().uuidString)", isDirectory: true)
        let archiveRoots = fixtureMode
            ? ["video": fixtureRoot.path, "audio": fixtureRoot.path]
            : outputRoots
        let archiveFile = fixtureMode
            ? fixtureRoot.appendingPathComponent("archive.txt").path
            : URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent(".ytak/archive.txt").path
        let fixtureResults = plans.flatMap { plan in
            plan.variants.map { variant in
                ArchiveFixtureResult(variantID: variant.variantID, status: "succeeded")
            }
        }
        let request = ArchiveBridgeRequest(
            protocolVersion: 1,
            requestID: UUID(),
            operation: "archive",
            payload: ArchiveRequestPayload(
                plans: plans,
                fixtureArchive: fixtureMode,
                outputRoots: archiveRoots,
                archiveFile: archiveFile,
                fixtureResults: fixtureResults
            )
        )
        do {
            try process.run()
        } catch {
            throw ArchiveClientError.bridgeUnavailable("Unable to start ytak-bridge: \(error.localizedDescription)")
        }
        let requestData = try JSONEncoder().encode(request)
        input.fileHandleForWriting.write(requestData)
        input.fileHandleForWriting.write(Data([10]))
        try input.fileHandleForWriting.close()

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            throw ArchiveClientError.timedOut("Archive request timed out.")
        }

        let responseData = output.fileHandleForReading.readDataToEndOfFile()
        guard let response = try? JSONDecoder().decode(PreviewBridgeResponse.self, from: responseData) else {
            throw ArchiveClientError.invalidResponse
        }
        guard response.ok else {
            throw ArchiveClientError.operationFailed(response.error?.message ?? "Archive request failed.")
        }
        guard let payload = response.payload else {
            throw ArchiveClientError.invalidResponse
        }
        return payload
    }
}
