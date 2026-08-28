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

enum ArchiveClientError: LocalizedError {
    case bridgeUnavailable(String)
    case invalidResponse
    case inspectionFailed(String, String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .bridgeUnavailable(let message): return message
        case .invalidResponse: return "The archive bridge returned an invalid response."
        case .inspectionFailed(_, let message): return message
        case .timedOut: return "Metadata inspection timed out."
        }
    }
}

protocol ArchiveClient {
    func inspect(url: String) async throws -> InspectionMetadata
    func preview(plans: [PreviewPlanRequest]) async throws -> PreviewPayload
}

struct BridgeArchiveClient: ArchiveClient {
    var timeout: TimeInterval = 30

    func inspect(url: String) async throws -> InspectionMetadata {
        try await Task.detached {
            try inspectSynchronously(url: url)
        }.value
    }

    func preview(plans: [PreviewPlanRequest]) async throws -> PreviewPayload {
        try await Task.detached {
            try previewSynchronously(plans: plans)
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
            throw ArchiveClientError.timedOut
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
            throw ArchiveClientError.timedOut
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
}
