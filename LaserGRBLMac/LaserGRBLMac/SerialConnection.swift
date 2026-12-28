import Foundation
import ORSSerial
import Darwin

final class SerialConnection: NSObject, ORSSerialPortDelegate {
    var onText: ((String) -> Void)?
    var onDisconnect: ((String) -> Void)?
    private var port: ORSSerialPort?

    static func availablePorts() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: "/dev"))?.filter {
            $0.hasPrefix("cu.") && !$0.contains("Bluetooth")
        }.map { "/dev/" + $0 }.sorted() ?? []
    }

    func open(path: String) throws {
        close()
        guard let newPort = ORSSerialPort(path: path) else { throw POSIXError(.ENOENT) }
        newPort.baudRate = 115200
        newPort.numberOfStopBits = 1
        newPort.usesRTSCTSFlowControl = false
        newPort.usesDTRDSRFlowControl = false
        newPort.delegate = self
        port = newPort
        newPort.open()
        guard newPort.isOpen else {
            port = nil
            throw POSIXError(.EIO)
        }
        // LaserModel sends GRBL's soft-reset byte after opening. Avoid also
        // pulsing DTR here: many USB adapters wire DTR to reset, which can
        // reboot the T1 twice and interleave multiple startup banners.
    }

    func write(_ text: String, completion: ((Int?, String?) -> Void)? = nil) {
        guard let port, port.isOpen else { completion?(nil, "Serial port is closed."); return }
        let data = Data(text.utf8)
        let succeeded = port.send(data)
        completion?(succeeded ? data.count : nil, succeeded ? nil : "ORSSerialPort rejected the write.")
    }

    func close() {
        port?.close()
        port = nil
    }

    func serialPort(_ serialPort: ORSSerialPort, didReceive data: Data) {
        onText?(String(decoding: data, as: UTF8.self))
    }

    func serialPortWasRemovedFromSystem(_ serialPort: ORSSerialPort) {
        port = nil
        onDisconnect?("Serial device was removed.")
    }

    func serialPort(_ serialPort: ORSSerialPort, didEncounterError error: Error) {
        onDisconnect?("Serial error: \(error.localizedDescription)")
    }
}
