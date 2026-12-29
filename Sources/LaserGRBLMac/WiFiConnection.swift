import Foundation
import Network

@MainActor
final class WiFiConnection {
    var onReady: (() -> Void)?
    var onText: ((String) -> Void)?
    var onDisconnect: ((String) -> Void)?

    private var connection: NWConnection?
    private var ready = false

    func open(host: String, port: UInt16) {
        close()
        let parameters = NWParameters.tcp
        if let tcp = parameters.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcp.noDelay = true
        }
        let socket = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: parameters)
        connection = socket
        socket.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, self.connection === socket else { return }
                switch state {
                case .ready:
                    self.ready = true
                    self.read(socket)
                    self.onReady?()
                case .failed(let error):
                    self.fail("Wi-Fi connection failed: \(error.localizedDescription)")
                case .waiting(let error) where self.ready:
                    self.fail("Wi-Fi connection lost: \(error.localizedDescription)")
                case .cancelled:
                    self.fail("Wi-Fi connection closed.")
                default:
                    break
                }
            }
        }
        socket.start(queue: .main)
    }

    func write(_ text: String, completion: (@MainActor (Int?, String?) -> Void)? = nil) {
        guard let socket = connection, ready else {
            completion?(nil, "Wi-Fi connection is closed.")
            return
        }
        let data = Data(text.utf8)
        socket.send(content: data, completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated {
                guard let self, self.connection === socket else { return }
                completion?(error == nil ? data.count : nil, error?.localizedDescription)
                if let error { self.fail("Wi-Fi write failed: \(error.localizedDescription)") }
            }
        })
    }

    func close() {
        let socket = connection
        connection = nil
        ready = false
        socket?.stateUpdateHandler = nil
        socket?.cancel()
    }

    private func read(_ socket: NWConnection) {
        socket.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, self.connection === socket else { return }
                if let data, !data.isEmpty {
                    self.onText?(String(decoding: data, as: UTF8.self))
                }
                if let error {
                    self.fail("Wi-Fi receive failed: \(error.localizedDescription)")
                } else if complete {
                    self.fail("The controller closed the Wi-Fi connection.")
                } else if self.connection === socket {
                    self.read(socket)
                }
            }
        }
    }

    private func fail(_ message: String) {
        close()
        onDisconnect?(message)
    }
}

enum T1UploadError: LocalizedError {
    case invalidAddress
    case rejected

    var errorDescription: String? {
        switch self {
        case .invalidAddress: "Invalid T1 upload address."
        case .rejected: "The T1 did not confirm that the file was saved to its SD card."
        }
    }
}

enum T1SDUpload {
    static func request(host: String, filename: String, gcode: Data, boundary: String = UUID().uuidString) throws -> URLRequest {
        var url = URLComponents()
        url.scheme = "http"
        url.host = host
        url.port = 80
        url.path = "/upload"
        guard let uploadURL = url.url else { throw T1UploadError.invalidAddress }

        var body = Data()
        func append(_ text: String) { body.append(Data(text.utf8)) }
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"path\"\r\n\r\n/\r\n")
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"/\(filename)S\"\r\n\r\n\(gcode.count)\r\n")
        append("--\(boundary)\r\nContent-Disposition: form-data; name=\"myfile[]\"; filename=\"\(filename)\"\r\nContent-Type: application/octet-stream\r\n\r\n")
        body.append(gcode)
        append("\r\n--\(boundary)--\r\n")

        var request = URLRequest(url: uploadURL, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    static func upload(host: String, filename: String, gcode: Data) async throws {
        let request = try request(host: host, filename: filename, gcode: gcode)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let listing = try? JSONDecoder().decode(UploadListing.self, from: data),
              listing.status == "Ok", listing.files.contains(where: { $0.name == filename }) else {
            throw T1UploadError.rejected
        }
    }

    private struct UploadListing: Decodable {
        struct File: Decodable { let name: String }
        let status: String
        let files: [File]
    }
}
