// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: 2026 Nicholas Rodrigues Lordello <n@lordello.net>

import CryptoKit
import Foundation
import System
import Virtualization

func usage() -> Never {
  fputs("usage: vm [-a] [-c cpus] [-m memory] [-n | -s fd] [-p port] disk\n", stdout)
  exit(EXIT_SUCCESS)
}

func warn(_ message: String) {
  fputs("vm: \(message)\n", stderr)
}

func die(_ message: String, exit code: Int32 = EXIT_FAILURE) -> Never {
  warn(message)
  exit(code)
}

// MARK: - Options

enum Network {
  case none
  case nat
  case socket(Int32)
}

var attach = false
var cpuCount = 2
var memorySize: UInt64 = 2048 << 20
var network = Network.none
var sshPort: UInt16? = nil

while case let opt = getopt(CommandLine.argc, CommandLine.unsafeArgv, ":ac:hm:np:s:"), opt != -1 {
  let arg = optarg.map { String(cString: $0) } ?? ""
  switch UnicodeScalar(UInt8(opt)) {
  case "a":
    attach = true
  case "c":
    guard let n = Int(arg), n > 0 else {
      die("invalid cpu count: \(arg)", exit: EX_USAGE)
    }
    cpuCount = n
  case "h":
    usage()
  case "m":
    var digits = Substring(arg.uppercased())
    var shift: UInt64 = 20
    if digits.hasSuffix("G") {
      shift = 30
      digits = digits.dropLast()
    } else if digits.hasSuffix("M") {
      digits = digits.dropLast()
    }
    guard let n = UInt64(digits), n > 0 && n < UInt32.max else {
      die("invalid memory size: \(arg)", exit: EX_USAGE)
    }
    memorySize = n << shift
  case "n":
    if case .socket = network {
      die("-n and -s cannot be used together", exit: EX_USAGE)
    }
    network = .nat
  case "p":
    guard let port = UInt16(arg), port > 0 else {
      die("invalid port: \(arg)", exit: EX_USAGE)
    }
    sshPort = port
  case "s":
    if case .nat = network {
      die("-n and -s cannot be used together", exit: EX_USAGE)
    }
    guard let fd = Int32(arg), fd > STDERR_FILENO else {
      die("invalid file descriptor: \(arg)", exit: EX_USAGE)
    }
    // The file descriptor must be an inherited datagram socket with a
    // connected peer, otherwise creating the network device attachment will
    // throw an Objective-C exception which we cannot catch and handle.
    var type: Int32 = 0
    var typeLength = socklen_t(MemoryLayout<Int32>.size)
    guard getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &typeLength) == 0, type == SOCK_DGRAM else {
      die("-s requires a datagram socket", exit: EX_USAGE)
    }
    var peer = sockaddr()
    var peerLength = socklen_t(MemoryLayout<sockaddr>.size)
    guard getpeername(fd, &peer, &peerLength) == 0 else {
      die("-s requires a connected socket", exit: EX_USAGE)
    }
    network = .socket(fd)
  case ":":
    die("option '-\(UnicodeScalar(UInt8(optopt)))' requires an argument", exit: EX_USAGE)
  default:
    die("unknown option '-\(UnicodeScalar(UInt8(optopt)))'", exit: EX_USAGE)
  }
}

let operands = Array(CommandLine.arguments.dropFirst(Int(optind)))
guard operands.count == 1 else {
  die(operands.isEmpty ? "missing disk argument" : "too many arguments", exit: EX_USAGE)
}

// Virtualization.framework locks the disk image (and the NVRAM store), so a
// second VM on the same disk, by any path, fails to start.
let disk = URL(fileURLWithPath: operands[0]).standardizedFileURL

let consoleIsTerminal = attach && isatty(STDIN_FILENO) == 1
if consoleIsTerminal && tcgetpgrp(STDIN_FILENO) != getpgrp() {
  die("-a cannot run as a background job", exit: EX_USAGE)
}

// MARK: - Virtual Machine Configuration

let config = VZVirtualMachineConfiguration()
config.cpuCount = cpuCount
config.memorySize = memorySize
config.platform = VZGenericPlatformConfiguration()
config.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]

do {
  let diskAttachment = try VZDiskImageStorageDeviceAttachment(
    url: disk, readOnly: false, cachingMode: .cached, synchronizationMode: .full)
  config.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: diskAttachment)]
} catch {
  die("cannot open \(disk.path): \(error.localizedDescription)")
}

let nvram = disk.appendingPathExtension("nvram")
let bootLoader = VZEFIBootLoader()
if FileManager.default.fileExists(atPath: nvram.path) {
  bootLoader.variableStore = VZEFIVariableStore(url: nvram)
} else {
  do {
    bootLoader.variableStore = try VZEFIVariableStore(creatingVariableStoreAt: nvram)
  } catch {
    die("failed to create \(nvram.path): \(error.localizedDescription)")
  }
}
config.bootLoader = bootLoader

let networkAttachment: VZNetworkDeviceAttachment? =
  switch network {
  case .none: nil
  case .nat: VZNATNetworkDeviceAttachment()
  case .socket(let fd):
    VZFileHandleNetworkDeviceAttachment(
      fileHandle: FileHandle(fileDescriptor: fd, closeOnDealloc: true))
  }
if let networkAttachment {
  let digest = Array(SHA256.hash(data: Data(disk.path.utf8)))
  let mac = String(format: "52:54:00:%02x:%02x:%02x", digest[0], digest[1], digest[2])
  let nic = VZVirtioNetworkDeviceConfiguration()
  nic.attachment = networkAttachment
  nic.macAddress = VZMACAddress(string: mac)!
  config.networkDevices = [nic]
}

if attach {
  let console = VZVirtioConsoleDeviceSerialPortConfiguration()
  console.attachment = VZFileHandleSerialPortAttachment(
    fileHandleForReading: FileHandle.standardInput,
    fileHandleForWriting: FileHandle.standardOutput)
  config.serialPorts = [console]
}

if sshPort != nil {
  config.socketDevices = [VZVirtioSocketDeviceConfiguration()]
}

do {
  try config.validate()
} catch {
  die("invalid VM configuration: \(error.localizedDescription)")
}

let vm = VZVirtualMachine(configuration: config)

final class Delegate: NSObject, VZVirtualMachineDelegate {
  func guestDidStop(_ vm: VZVirtualMachine) {
    exit(EXIT_SUCCESS)
  }

  func virtualMachine(_ vm: VZVirtualMachine, didStopWithError error: Error) {
    die("the VM stopped with an error: \(error.localizedDescription)")
  }
}

let delegate = Delegate()
vm.delegate = delegate

// MARK: - Signals

var stopRequested = false
var stopForced = false
var signalSources: [DispatchSourceSignal] = []

func stop() {
  if !stopRequested {
    stopRequested = true
    if vm.state == .starting {
      return
    }
    do {
      try vm.requestStop()
    } catch {
      warn("failed to request stop: \(error.localizedDescription)")
    }
    return
  }
  if stopForced {
    return
  }

  stopForced = true
  vm.stop { error in
    guard let error else {
      exit(EXIT_SUCCESS)
    }
    stopForced = false
    warn("failed to stop: \(error.localizedDescription)")
  }
}

func handle(_ sig: Int32, keepIgnored: Bool = false, _ handler: @escaping () -> Void) {
  let previous = signal(sig, SIG_IGN)
  let wasIgnored = unsafeBitCast(previous, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self)
  if keepIgnored && wasIgnored {
    return
  }

  let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
  // Signals may be coalesced. This works in our favour, as we prefer
  // requiring another signal over accidentally forcing a shutdown.
  source.setEventHandler(handler: handler)
  source.resume()
  signalSources.append(source)
}

handle(SIGTERM) { stop() }

// SIGINT and SIGHUP handlers are only installed in case they weren't already
// ignored:
// - SIGINT may be ignored for background jobs, so Ctrl-C does not stop them
// - SIGHUP is ignored for programs started with `nohup` so that they outlive
//   their shell as intended
handle(SIGINT, keepIgnored: true) { stop() }
handle(SIGHUP, keepIgnored: true) { stop() }

// SIGPIPE means the other end of something we write to is gone: the console's
// reader, the -s socket's peer, a -p SSH client. Ignore them, so they do not
// stop the virtual machine.
signal(SIGPIPE, SIG_IGN)

// MARK: - SSH Forwarding

func copy(_ fromFd: Int32, _ toFd: Int32) {
  let (from, to) = (FileDescriptor(rawValue: fromFd), FileDescriptor(rawValue: toFd))
  var buffer = [UInt8](repeating: 0, count: 64 * 1024)
  do {
    while true {
      let n = try buffer.withUnsafeMutableBytes { try from.read(into: $0) }
      if n == 0 {
        break
      }
      try to.writeAll(buffer[..<n])
    }
    shutdown(toFd, SHUT_WR)
  } catch {
    shutdown(fromFd, SHUT_RDWR)
    shutdown(toFd, SHUT_RDWR)
  }
}

func forward(_ client: Int32, to device: VZVirtioSocketDevice) {
  device.connect(toPort: 22) { result in
    guard case .success(let connection) = result else {
      close(client)
      return
    }

    let guest = connection.fileDescriptor
    let flags = fcntl(guest, F_GETFL)
    guard flags != -1 && fcntl(guest, F_SETFL, flags & ~O_NONBLOCK) != -1 else {
      close(client)
      connection.close()
      return
    }

    let group = DispatchGroup()
    DispatchQueue.global().async(group: group) { copy(client, guest) }
    DispatchQueue.global().async(group: group) { copy(guest, client) }
    group.notify(queue: .main) {
      close(client)
      connection.close()
    }
  }
}

var sshSource: DispatchSourceRead?
if let sshPort {
  guard let device = vm.socketDevices.first as? VZVirtioSocketDevice else {
    die("the VM has no virtio socket device")
  }

  let listener = socket(AF_INET, SOCK_STREAM, 0)
  guard listener >= 0 && fcntl(listener, F_SETFL, O_NONBLOCK) != -1 else {
    die("failed to create non-blocking listener: \(String(cString: strerror(errno)))")
  }

  // Allow listening without waiting for an old port's TIME_WAIT.
  var on: Int32 = 1
  _ = setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))

  // Listen on 127.0.0.1 only to prevent the VM's SSH server from being
  // reachable from outside the local machine.
  var address = sockaddr_in()
  address.sin_family = sa_family_t(AF_INET)
  address.sin_port = sshPort.bigEndian
  address.sin_addr.s_addr = in_addr_t(INADDR_LOOPBACK).bigEndian

  let bound = withUnsafePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
      bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
    }
  }
  guard bound == 0, listen(listener, 8) == 0 else {
    die("cannot listen on 127.0.0.1:\(sshPort): \(String(cString: strerror(errno)))")
  }

  let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .main)
  source.setEventHandler {
    let client = accept(listener, nil, nil)
    guard client >= 0 else {
      return
    }

    // The client file descriptor inherits the non-blocking flag from the
    // listener, which we don't want; make sure to clear it.
    let flags = fcntl(client, F_GETFL)
    guard flags != -1 && fcntl(client, F_SETFL, flags & ~O_NONBLOCK) != -1 else {
      close(client)
      return
    }

    // Disable nagle for local connections, it doesn't add any value and just
    // slows things down.
    var on: Int32 = 1
    _ = setsockopt(client, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))

    forward(client, to: device)
  }
  source.resume()
  sshSource = source
}

// MARK: - Console

var savedTermios: termios?
if consoleIsTerminal {
  var t = termios()
  _ = tcgetattr(STDIN_FILENO, &t)
  savedTermios = t
  atexit {
    if var t = savedTermios {
      _ = tcsetattr(STDIN_FILENO, TCSANOW, &t)
    }
  }
  cfmakeraw(&t)
  _ = tcsetattr(STDIN_FILENO, TCSANOW, &t)
}

// MARK: - Start

vm.start { result in
  if case .failure(let error) = result {
    die("failed to start VM: \(error.localizedDescription)")
  }

  // Replay any shutdown request deferred during startup.
  if stopRequested {
    stopRequested = false
    stop()
  }
}

dispatchMain()
