// Path: apps/macos/Sources/YTArchiveKitDemo/ArchiveClient.swift
// Brief: Call the local ytak bridge for metadata inspection.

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
}

struct BridgeArchiveClient: ArchiveClient {
    var timeout: TimeInterval = 30

    func inspect(url: String) async throws -> InspectionMetadata {
        try await Task.detached {
            try inspectSynchronously(url: url)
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
        let requestData = try JSONEncoder().encode(request)
        requestData.withUnsafeBytes { buffer in
            input.fileHandleForWriting.write(Data(buffer))
        }
        input.fileHandleForWriting.write(Data([10]))
        try input.fileHandleForWriting.close()

        do {
            try process.run()
        } catch {
            throw ArchiveClientError.bridgeUnavailable("Unable to start ytak-bridge: \(error.localizedDescription)")
        }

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
}
