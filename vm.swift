import Foundation

private func log(_ message: String) {
	try? FileHandle.standardError.write(contentsOf: Data("vm: \(message)\n".utf8))
}

private func die(_ message: String) -> Never {
	log(message)
	exit(EXIT_FAILURE)
}

private func main() throws {
	print("Hello, Swift!")
}

do {
	try main()
} catch {
	die(error.localizedDescription)
}
