import Foundation

func writeStderr(_ text: String) { FileHandle.standardError.write(Data(text.utf8)) }
func writeStdout(_ text: String) { FileHandle.standardOutput.write(Data(text.utf8)) }
