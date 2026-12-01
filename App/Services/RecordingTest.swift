import Foundation

/// DEBUG only: an unattended recording test, run from the Mac with
/// `devicectl device process launch --console … -recTest speak|live -recTestSeconds 45 -testChunkSeconds 30`.
/// It records for the given time and prints what the server heard to the console,
/// so cuts between files can be checked without anyone tapping the phone.
enum RecordingTest {
    #if DEBUG
    static let mode: String? = UserDefaults.standard.string(forKey: "recTest")
    static var seconds: Double { max(5, UserDefaults.standard.double(forKey: "recTestSeconds")) }
    static func log(_ s: @autoclosure () -> String) { if mode != nil { print("[taos-test] \(s())") } }
    #else
    static let mode: String? = nil
    static let seconds: Double = 0
    static func log(_ s: @autoclosure () -> String) {}
    #endif
}
