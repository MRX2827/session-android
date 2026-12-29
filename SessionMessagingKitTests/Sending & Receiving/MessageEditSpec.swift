// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.

import Foundation
import Quick
import Nimble
import SessionUtilitiesKit

@testable import SessionMessagingKit

class MessageEditSpec: QuickSpec {
    override class func spec() {
        let author: String = "05\(String(repeating: "11", count: 32))"
        let recipient: String = "05\(String(repeating: "22", count: 32))"
        
        func edit(_ timestampMs: UInt64, _ body: String, syncTarget: String? = nil) -> MessageEdit {
            let result: MessageEdit = MessageEdit(
                originalTimestampMs: timestampMs,
                body: body,
                syncTarget: syncTarget,
                sentTimestampMs: 200,
                sender: author
            )
            result.receivedTimestampMs = 201
            
            return result
        }
        
        // MARK: - a MessageEdit
        describe("a MessageEdit") {
            // MARK: -- matches the bytes Xsession for Android produces
            it("matches the bytes Xsession for Android produces") {
                /// Field 55001 (length-delimited) containing 1: 100, 2: "Hi"
                expect(edit(100, "Hi").serializedExtension())
                    .to(equal(Data([0xCA, 0xED, 0x1A, 0x06, 0x08, 0x64, 0x12, 0x02, 0x48, 0x69])))
            }
            
            // MARK: -- survives being serialized within a Content
            it("survives being serialized within a Content") {
                let data: Data? = try edit(100, "Скоро буду 👋", syncTarget: recipient).toProto()?.serializedData()
                let proto: SNProtoContent = try SNProtoContent.parseData(data ?? Data())
                let result: MessageEdit? = MessageEdit.fromProto(proto, sender: author, using: Dependencies.createEmpty())
                
                expect(result?.originalTimestampMs).to(equal(100))
                expect(result?.body).to(equal("Скоро буду 👋"))
                expect(result?.syncTarget).to(equal(recipient))
                expect(proto.dataMessage).to(beNil())
            }
            
            // MARK: -- rejects invalid edits
            it("rejects invalid edits") {
                expect { try edit(100, "Edited").validateMessage(isSending: false) }.toNot(throwError())
                expect { try edit(100, "  ").validateMessage(isSending: false) }.to(throwError())
                expect { try edit(200, "Edited").validateMessage(isSending: false) }.to(throwError())
                expect { try edit(100, "Edited", syncTarget: "https://example.com").validateMessage(isSending: false) }
                    .to(throwError())
            }
        }
    }
}
