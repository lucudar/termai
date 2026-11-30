import Foundation
import TermCore

@MainActor
extension AppModel {
    static let demoConfig = """
    import os

    def load():
        url = (os.environ.get('DATABASE_URL')
               or os.environ['DB_URL'])
        return Settings(db=url)
    """ + "\n"

    static var demoFileEntries: [FileEntry] {
        [FileEntry(name: "app", isDirectory: true), FileEntry(name: "tests", isDirectory: true),
         FileEntry(name: "config.py", isDirectory: false, size: 1230), FileEntry(name: ".env", isDirectory: false, size: 214),
         FileEntry(name: "requirements.txt", isDirectory: false, size: 380), FileEntry(name: "README.md", isDirectory: false, size: 2400), FileEntry(name: "Dockerfile", isDirectory: false)]
    }

    func loadFilesChangesDemo() {
        let environment = ChangeEnvironment(identity: "demo-only", directory: "/home/deploy/app", label: "web1")
        let turn = UUID()
        let old = "import os\n\ndef load():\n    url = os.environ['DATABASE_URL']\n    return Settings(db=url)\n"
        fileChanges = [
            FileChange(sessionID: session.id, turnID: turn, environment: environment, path: "config.py",
                       original: FileSnapshot(exists: true, text: old), updated: FileSnapshot(exists: true, text: Self.demoConfig)),
            FileChange(sessionID: session.id, turnID: turn, environment: environment, path: ".env",
                       original: FileSnapshot(exists: true, text: "PORT=8000\n"),
                       updated: FileSnapshot(exists: true, text: "PORT=8000\nDB_URL=sqlite:///app.db\n")),
        ]
    }
}
