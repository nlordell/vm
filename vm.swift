// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: 2026 Nicholas Rodrigues Lordello <n@lordello.net>

import Foundation

private func usage() {
  fputs(
    """
    usage:
        vm create [-c cpus] [-m memory] disk

    """, stdout)
  exit(EXIT_SUCCESS)
}

private func die(_ message: String, exit code: Int32 = EXIT_FAILURE) -> Never {
  fputs("vm: \(message)\n", stderr)
  exit(code)
}

private func parseOptions(
  _ spec: String, args count: Int = 0, _ handle: (Unicode.Scalar, String?) -> Void
) -> [String] {
  let fullSpec = ":h" + spec
  let c = { (o: Int32) in Unicode.Scalar(UInt8(o)) }
  optind = 2
  while case let opt = getopt(CommandLine.argc, CommandLine.unsafeArgv, fullSpec), opt != -1 {
    switch c(opt) {
    case "?":
      die("unknown option '-\(c(optopt))'", exit: EX_USAGE)
    case ":":
      die("option '-\(c(optopt))' requires an argument", exit: EX_USAGE)
    case "h":
      usage()
    default:
      handle(c(opt), optarg.map { String(cString: $0) })
    }
  }
  let operands = Array(CommandLine.arguments.dropFirst(Int(optind)))
  if count < operands.count {
    die("unexpected argument '\(operands[count])'")
  } else if count > operands.count {
    die("missing argument(s)")
  }
  return operands
}

private func main() {
  switch CommandLine.arguments.dropFirst().first {
  case "create"?: die("TODO(create)")
  case "-h"?, nil: usage()
  default: die("invalid or missing command")
  }
}

main()
