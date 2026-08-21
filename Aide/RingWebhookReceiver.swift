//
//  RingWebhookReceiver.swift
//  Lighthouse
//
//  Catches voice notes from a Pebble Index 01 ring and hands them to the vault.
//
//  ─── WHY THE MAC AND NOT THE PHONE ───────────────────────────────────────────
//  The ring is Bluetooth only. It has no network stack — a microphone, a button,
//  and five minutes of storage. The PHONE does the work: it transcribes, runs the
//  agent, and only then POSTs to a webhook. So the request arrives from a device
//  already on the local network.
//
//  It has to be caught on the Mac, and that is not a preference:
//    • An iOS app cannot legally hold a socket open in the background. iOS
//      suspends it. A listener on the phone would only receive while Lighthouse
//      was on screen, which defeats pressing a ring and walking away.
//    • Index has **no persistent retry queue**. A failed upload is retried on the
//      NEXT recording and never again. A receiver that is not listening does not
//      get a second chance at that note.
//  A Mac is awake and plugged in. A note caught here reaches the phone through the
//  vault's existing CloudKit sync — the phone never has to listen at all.
//
//  ─── WHAT ARRIVES ────────────────────────────────────────────────────────────
//  Read out of Core Devices' own repo (`coredevices/mobileapp`,
//  `INDEX_WEBHOOK_API.md`), not from a blog post. Full notes:
//  `Library/Reference-Docs/Pebble-Index-01/webhook-api.md`.
//
//      POST <url>
//      Content-Type: multipart/form-data; boundary=<uuid>
//      X-Index-Trigger: single-click-hold | double-click-hold | test-event
//      X-Index-Test: true            (test events only)
//      X-Audio-Size: <bytes>         (when audio is included)
//      <any headers the user configured — this is where the secret goes>
//
//      audio          audio/mp4, "<recordingId>.m4a", AAC-LC, MONO, 16 kHz
//      transcription  plain text
//      recordedAt     unix milliseconds
//      client         always "ring"
//      test           "true" on test events
//
//  🎯 The audio is already **mono 16 kHz** — exactly what FluidAudio's diarizer
//  wants, and what `DiarizationService.readMono16k` exists to produce. From the
//  ring, no conversion is needed at all. That is luck, not design.
//
//  ─── SECURITY ────────────────────────────────────────────────────────────────
//  Michael asked about "sandboxing" the entry point — meaning narrowly scoped, not
//  the macOS App Sandbox (which cannot filter callers; the network-server
//  entitlement is all-or-nothing). The filtering is here, or it does not exist:
//
//    1. A shared secret header, compared in CONSTANT TIME. This is the only real
//       authentication; everything else is depth.
//    2. A long random path, so a scanner hitting "/" finds nothing to probe.
//    3. Shape checks — `client=ring`, a known trigger value.
//    4. **404 on every rejection, never 401.** A 404 tells a scanner nothing is
//       there. A 401 tells it something is.
//    5. A hard body cap, enforced before reading, so a hostile POST cannot
//       exhaust memory.
//
//  His LAN is not only computers — 26 Eve switches, SONOFF plugs, HomePods, Home
//  Assistant. IoT is the soft spot. Being behind NAT stops the internet; the
//  secret stops the neighbours.
//

#if os(macOS)
import Foundation
import Network
import CryptoKit

/// One note that arrived from the ring.
struct RingNote: Sendable {
    let transcription: String
    let audio: Data?
    /// When it was SPOKEN, not when it arrived — a note that syncs late still
    /// files under the moment it was recorded.
    let recordedAt: Date
    /// `single-click-hold`, `double-click-hold`, or `test-event`.
    let trigger: String
    /// True for payloads from the app's "Send test event" button. They carry no
    /// audio and a fixed transcription, and must never be filed as a real note.
    let isTest: Bool
}

@MainActor
@Observable
final class RingWebhookReceiver {

    /// Largest request we will read. The ring sends short notes as 16 kHz mono
    /// AAC; anything bigger is not the ring.
    static let maxBodyBytes = 32 * 1024 * 1024

    private(set) var isRunning = false
    private(set) var lastEvent: String = "Not listening"
    private var listener: NWListener?
    private var connections: Set<ObjectIdentifier> = []

    /// Called on the main actor with each accepted note.
    var onNote: ((RingNote) -> Void)?

    // MARK: - Lifecycle

    func start(port: UInt16, path: String, secretHeader: String, secretValue: String) {
        stop()
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            lastEvent = "Port \(port) is not valid"
            return
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        // Local network only. There is no reason for this to be reachable from
        // anywhere else, and Michael reaches home over Twingate when he is out.
        params.requiredInterfaceType = .other
        params.prohibitedInterfaceTypes = [.cellular]

        do {
            let l = try NWListener(using: params, on: nwPort)
            l.newConnectionHandler = { [weak self] conn in
                Task { @MainActor in
                    self?.accept(conn, path: path,
                                 secretHeader: secretHeader, secretValue: secretValue)
                }
            }
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    switch state {
                    case .ready:  self?.isRunning = true;  self?.lastEvent = "Listening on port \(port)"
                    case .failed(let e): self?.isRunning = false; self?.lastEvent = "Failed: \(e.localizedDescription)"
                    case .cancelled: self?.isRunning = false; self?.lastEvent = "Stopped"
                    default: break
                    }
                }
            }
            listener = l
            l.start(queue: .main)
        } catch {
            lastEvent = "Could not listen: \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    // MARK: - One request

    private func accept(_ conn: NWConnection, path: String,
                        secretHeader: String, secretValue: String) {
        conn.start(queue: .main)
        readRequest(conn, buffer: Data()) { [weak self] request in
            guard let self else { return }
            let response = self.handle(request, path: path,
                                       secretHeader: secretHeader, secretValue: secretValue)
            conn.send(content: response, completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    /// Read until the headers are complete, then until Content-Length is satisfied.
    private func readRequest(_ conn: NWConnection, buffer: Data,
                             done: @escaping (Data) -> Void) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { chunk, _, isComplete, _ in
            var buf = buffer
            if let chunk { buf.append(chunk) }

            if buf.count > Self.maxBodyBytes {
                done(buf)          // over the cap: stop reading, handle() will reject
                return
            }
            if let headerEnd = Self.range(of: "\r\n\r\n", in: buf) {
                let head = String(decoding: buf[..<headerEnd.lowerBound], as: UTF8.self)
                let length = Self.headerValue("content-length", in: head).flatMap { Int($0) } ?? 0
                let bodySoFar = buf.count - headerEnd.upperBound
                if bodySoFar >= length || isComplete {
                    done(buf)
                    return
                }
            } else if isComplete {
                done(buf)
                return
            }
            Task { @MainActor in self.readRequest(conn, buffer: buf, done: done) }
        }
    }

    /// Every rejection returns the SAME 404. A scanner learns nothing about
    /// whether the path, the secret or the shape was wrong.
    private let notFound = Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
    private let ok = Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nOK".utf8)

    private func handle(_ raw: Data, path: String,
                        secretHeader: String, secretValue: String) -> Data {
        guard raw.count <= Self.maxBodyBytes,
              let headerEnd = Self.range(of: "\r\n\r\n", in: raw) else { return notFound }
        let head = String(decoding: raw[..<headerEnd.lowerBound], as: UTF8.self)
        let body = raw[headerEnd.upperBound...]

        // 1. Method and path.
        guard let requestLine = head.split(separator: "\r\n").first else { return notFound }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "POST", String(parts[1]) == path else { return notFound }

        // 2. The secret, in constant time.
        guard !secretValue.isEmpty,
              let offered = Self.headerValue(secretHeader.lowercased(), in: head),
              Self.constantTimeEquals(offered, secretValue) else { return notFound }

        // 3. Shape.
        guard let contentType = Self.headerValue("content-type", in: head),
              let boundary = Self.boundary(in: contentType) else { return notFound }
        let trigger = Self.headerValue("x-index-trigger", in: head) ?? ""
        guard ["single-click-hold", "double-click-hold", "test-event"].contains(trigger) else { return notFound }

        let fields = Self.multipart(Data(body), boundary: boundary)
        guard String(decoding: fields["client"] ?? Data(), as: UTF8.self) == "ring" else { return notFound }

        // 4. Accepted.
        let ms = Double(String(decoding: fields["recordedAt"] ?? Data(), as: UTF8.self)) ?? 0
        let note = RingNote(
            transcription: String(decoding: fields["transcription"] ?? Data(), as: UTF8.self),
            audio: fields["audio"],
            recordedAt: ms > 0 ? Date(timeIntervalSince1970: ms / 1000) : Date(),
            trigger: trigger,
            isTest: Self.headerValue("x-index-test", in: head) == "true"
                 || String(decoding: fields["test"] ?? Data(), as: UTF8.self) == "true"
        )
        lastEvent = note.isTest
            ? "Test event received \(Date().formatted(date: .omitted, time: .standard))"
            : "Note received \(Date().formatted(date: .omitted, time: .standard))"
        onNote?(note)
        return ok
    }

    // MARK: - Parsing helpers

    private static func range(of needle: String, in data: Data) -> Range<Data.Index>? {
        data.range(of: Data(needle.utf8))
    }

    private static func headerValue(_ name: String, in head: String) -> String? {
        for line in head.split(separator: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            if line[..<colon].lowercased() == name {
                return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func boundary(in contentType: String) -> String? {
        guard contentType.lowercased().contains("multipart/form-data"),
              let r = contentType.range(of: "boundary=") else { return nil }
        var b = String(contentType[r.upperBound...])
        if b.hasPrefix("\"") { b = String(b.dropFirst().prefix(while: { $0 != "\"" })) }
        return b.trimmingCharacters(in: .whitespaces)
    }

    /// Length-independent comparison, so a wrong secret cannot be found one byte
    /// at a time by timing the response.
    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(SHA256.hash(data: Data(a.utf8)))
        let y = Array(SHA256.hash(data: Data(b.utf8)))
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }

    /// Split a multipart body into `name: bytes`. Deliberately small — it handles
    /// exactly the shape Index sends and nothing more.
    private static func multipart(_ body: Data, boundary: String) -> [String: Data] {
        var out: [String: Data] = [:]
        let sep = Data("--\(boundary)".utf8)
        var chunks: [Data] = []
        var searchFrom = body.startIndex
        var previous: Data.Index?
        while let hit = body.range(of: sep, in: searchFrom..<body.endIndex) {
            if let prev = previous { chunks.append(body[prev..<hit.lowerBound]) }
            previous = hit.upperBound
            searchFrom = hit.upperBound
        }
        for chunk in chunks {
            guard let headEnd = chunk.range(of: Data("\r\n\r\n".utf8)) else { continue }
            let head = String(decoding: chunk[..<headEnd.lowerBound], as: UTF8.self)
            guard let nameRange = head.range(of: "name=\"") else { continue }
            let name = String(head[nameRange.upperBound...].prefix(while: { $0 != "\"" }))
            var value = chunk[headEnd.upperBound...]
            // Trim the CRLF that precedes the next boundary.
            while value.last == 0x0A || value.last == 0x0D { value = value.dropLast() }
            out[name] = Data(value)
        }
        return out
    }
}
#endif
