// Copyright © 2026 Xsession contributors. Licensed under the GNU General Public License v3.0.

import Foundation
import GRDB
import SessionUtilitiesKit

/// Adds the state needed to apply message edits: when a message was last edited, and any edits which arrived before the message
/// they belong to
enum _056_AddXsessionMessageEdits: Migration {
    static let identifier: String = "xsession.AddMessageEdits"
    static let minExpectedRunDuration: TimeInterval = 0.1
    static var createdTables: [(FetchableRecord & TableRecord).Type] = []

    static func migrate(_ db: ObservingDatabase, using dependencies: Dependencies) throws {
        try db.alter(table: "interaction") { t in
            t.add(column: "xsessionEditedAtMs", .integer)
        }
        
        try db.execute(sql: """
            CREATE TABLE xsession_pending_edits (
                thread_id TEXT NOT NULL,
                author TEXT NOT NULL,
                original_timestamp_ms INTEGER NOT NULL,
                revision_ms INTEGER NOT NULL,
                body TEXT NOT NULL,
                received_at_ms INTEGER NOT NULL,
                PRIMARY KEY (thread_id, author, original_timestamp_ms)
            ) WITHOUT ROWID;
            
            CREATE INDEX xsession_pending_edits_by_age ON xsession_pending_edits(received_at_ms);
            
            CREATE TRIGGER xsession_delete_pending_edits AFTER DELETE ON thread BEGIN
                DELETE FROM xsession_pending_edits WHERE thread_id = OLD.id;
            END;
        """)

        MigrationExecution.updateProgress(1)
    }
}
