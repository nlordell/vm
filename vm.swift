// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: 2026 Nicholas Rodrigues Lordello <n@lordello.net>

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
