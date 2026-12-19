import Foundation

// Test helper, Windows only. Windows runs only .exe files as programs, and the app looks for adb.exe, so the
// tests' throwaway adb scripts are batch files with a copy of this program next to them: adb.exe runs adb.cmd
// from its own folder with the same arguments, and passes its output and exit status through.
guard let me = Bundle.main.executableURL else { exit(127) }
let script = me.deletingPathExtension().appendingPathExtension("cmd")
let p = Process()
p.executableURL = script
p.arguments = Array(CommandLine.arguments.dropFirst())
do {
    try p.run()
} catch {
    FileHandle.standardError.write(Data("cmd-shim: can't run \(script.path): \(error)\n".utf8))
    exit(127)
}
p.waitUntilExit()
exit(p.terminationStatus)
