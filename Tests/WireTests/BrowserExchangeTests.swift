// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CryptoKit
import Foundation
import Testing
import Wire

/// The relay carries the extension's messages unchanged, so the JSON here is what the extension's
/// service worker writes and reads.
struct BrowserExchangeTests {
    @Test func aRelayRequestRoundTripsInItsEnvelope() throws {
        let request = RequestEnvelope(
            id: 3,
            request: .browser(
                BrowserRequest(
                    hello: BrowserHello(version: "1.0.0"),
                    answer: BrowserAnswer(id: 4, window: BrowserWindow(id: 9, left: 1, top: 2, width: 3, height: 4)))))
        let line = try WireCoding.encodeLine(request)
        #expect(try WireCoding.decode(RequestEnvelope.self, from: line) == request)
        #expect(String(decoding: line, as: UTF8.self).contains("\"method\":\"browser\""))
    }

    @Test func theExtensionsAnswerIsReadAsItWritesIt() throws {
        let fromChrome = Data(#"{"id":7,"window":{"id":12,"left":300,"top":200,"width":700,"height":500}}"#.utf8)
        let answer = try JSONDecoder().decode(BrowserAnswer.self, from: fromChrome)
        #expect(
            answer == BrowserAnswer(id: 7, window: BrowserWindow(id: 12, left: 300, top: 200, width: 700, height: 500)))
        let refused = try JSONDecoder().decode(BrowserAnswer.self, from: Data(#"{"id":8,"error":"Invalid url"}"#.utf8))
        #expect(refused.window == nil && refused.error == "Invalid url")
    }

    @Test func theOrderCarriesTheAddress() throws {
        let order = BrowserOrder(id: 1, open: OpenPage(url: "https://example.com/a?b=c"))
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(order)) as? [String: Any]
        #expect((object?["open"] as? [String: Any])?["url"] as? String == "https://example.com/a?b=c")
        #expect(object?["id"] as? Int == 1)
    }

    @Test func theOriginIsTheExtensionsID() {
        #expect(ChromeExtension.origin == "chrome-extension://\(ChromeExtension.id)/")
        #expect(ChromeExtension.id.count == 32 && ChromeExtension.id.allSatisfy { ("a"..."p").contains($0) })
    }
}

/// Chrome derives an extension's ID from the public key in its manifest; the host manifest allows
/// only that ID, so the two must agree.
struct ChromeExtensionKeyTests {
    @Test func theManifestsKeyGivesTheExtensionsID() throws {
        let manifest = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "resources/chrome-extension/manifest.json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any]
        let key = try #require((object?["key"] as? String).flatMap { Data(base64Encoded: $0) })
        let digest = SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined().prefix(32)
        let id = String(digest.map { Character(UnicodeScalar(UInt8(ascii: "a") + UInt8($0.hexDigitValue ?? 0))) })
        #expect(id == ChromeExtension.id)
    }
}
