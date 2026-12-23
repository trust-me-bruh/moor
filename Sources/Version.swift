import Foundation

/// Which build of Moor this is. build.sh adds the commit and the build time to the app's Info.plist.
enum Version {
    /// Such as "Moor 0.1 (fccedbf), built Dec 22 at 3:54 PM". Leaves out whatever is not known.
    static let label: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        var text = "Moor"
        if let number = info["CFBundleShortVersionString"] as? String { text += " \(number)" }
        if let commit = info["MoorCommit"] as? String { text += " (\(commit))" }
        if let date = info["MoorBuildDate"] as? Date {
            let day = date.formatted(.dateTime.month(.abbreviated).day())
            text += ", built \(day) at \(date.formatted(date: .omitted, time: .shortened))"
        }
        return text
    }()
}
