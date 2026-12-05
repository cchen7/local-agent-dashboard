import Foundation

try? notify(home: FileManager.default.homeDirectoryForCurrentUser, arguments: Array(CommandLine.arguments.dropFirst()))
