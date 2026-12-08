// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: 2026 Nicholas Rodrigues Lordello <n@lordello.net>

import CryptoKit
import Foundation
import Virtualization

private func usage() {
  fputs("usage: vm create [-a] [-c cpus] [-m memory] [-n | -s fd] disk\n", stdout)
  exit(EXIT_SUCCESS)
}

private func die(_ message: String, exit code: Int32 = EXIT_FAILURE) -> Never {
  fputs("vm: \(message)\n", stderr)
  exit(code)
}

struct Options {
  enum Network {
    case none
    case nat
    case socket(Int32)
  }

  var attach: Bool
  var cpus: Int
  var memory: UInt64
  var network: Network
  var disk: URL

  static func parseOrExit() -> Options {
    var attach = false
    var cpus = 2
    var memory: UInt64 = 2048
    var network = Network.none

    let c = { (o: Int32) in Unicode.Scalar(UInt8(o)) }
    while case let opt = getopt(CommandLine.argc, CommandLine.unsafeArgv, ":ac:hm:ns:"), opt != -1 {
      let arg = optarg.map { String(cString: $0) } ?? ""
      switch c(opt) {
      case "a":
        attach = true
      case "c":
        guard let n = Int(arg), n > 0 else {
          die("invalid cpu count: \(arg)", exit: EX_USAGE)
        }
        cpus = n
      case "h":
        usage()
      case "m":
        guard let m = parseMemorySize(arg) else {
          die("invalid memory size: \(arg)")
        }
        memory = m
      case "n":
        if case .socket = network {
          die("-n and -s cannot be used together", exit: EX_USAGE)
        }
        network = .nat
      case "s":
        if case .nat = network {
          die("-n and -s cannot be used together", exit: EX_USAGE)
        }
        guard let fd = parseSocketFd(arg) else {
          die("invalid socket file descriptor: \(arg)", exit: EX_USAGE)
        }
        network = .socket(fd)
      case ":":
        die("option '-\(c(optopt))' requires an argument", exit: EX_USAGE)
      default:
        die("unknown option '-\(c(optopt))'", exit: EX_USAGE)
      }
    }

    let operands = Array(CommandLine.arguments.dropFirst(Int(optind)))
    if operands.count < 1 {
      die("missing disk argument", exit: EX_USAGE)
    } else if operands.count > 1 {
      die("unexpected argument '\(operands[1])'", exit: EX_USAGE)
    }
    let disk = URL(fileURLWithPath: operands[0]).standardizedFileURL

    return Options(attach: attach, cpus: cpus, memory: memory, network: network, disk: disk)
  }

  private static func parseMemorySize(_ arg: String) -> UInt64? {
    var digits = Substring(arg.uppercased())
    var shift: UInt64 = 0
    if digits.hasSuffix("G") {
      shift = 10
      digits = digits.dropLast()
    } else if digits.hasSuffix("M") {
      digits = digits.dropLast()
    }
    guard let n = UInt64(digits), n > 0 && n < UInt32.max else { return nil }
    return n << shift
  }

  private static func parseSocketFd(_ arg: String) -> Int32? {
    guard let fd = Int32(arg), fd > STDERR_FILENO else {
      return nil
    }
    // The file descriptor must be an inherited datagram socket.
    // TODO: try a closed fd and a regular file without this check, see how
    // VZ reports them, and drop the check if its errors are clear enough:
    //   vm -s 7 debian.raw              (fd 7 is closed)
    //   vm -s 5 debian.raw 5>/tmp/x     (fd 5 is a regular file)
    var type: Int32 = 0
    var length = socklen_t(MemoryLayout<Int32>.size)
    guard getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &length) == 0, type == SOCK_DGRAM else {
      return nil
    }

    return fd
  }
}

func macAddress(for path: String) -> VZMACAddress {
  let digest = Array(SHA256.hash(data: Data(path.utf8)))
  let text = String(format: "52:54:00:%02x:%02x:%02x", digest[0], digest[1], digest[2])
  return VZMACAddress(string: text)!
}

private func main() {
  let options = Options.parseOrExit()

  print("attach:  \(options.attach)")
  print("cpus:    \(options.cpus)")
  print("memory:  \(options.memory)M")
  switch options.network {
  case .none:
    print("network: none")
  case .nat:
    print("network: NAT")
  case .socket(let fd):
    print("network: socket(\(fd))")
  }
  print("disk:    \(options.disk)")
  print("mac:     \(macAddress(for: options.disk.path))")
}

main()
