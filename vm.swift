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

  static func parse() -> Options {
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

    // The file descriptor must be an inherited datagram socket, otherwise
    // creating the network device attachment will throw an Objective-C
    // exception which we cannot catch and handle.
    var type: Int32 = 0
    var length = socklen_t(MemoryLayout<Int32>.size)
    guard getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &length) == 0, type == SOCK_DGRAM else {
      return nil
    }

    return fd
  }
}

private final class Terminal {
  var previous: termios? = nil

  func attach() -> Bool {
    if isatty(STDIN_FILENO) != 1 {
      return true
    }
    if tcgetpgrp(STDIN_FILENO) != getpgrp() {
      return false
    }
    var t = termios()
    tcgetattr(STDIN_FILENO, &t)
    self.previous = t
    cfmakeraw(&t)
    tcsetattr(STDIN_FILENO, TCSANOW, &t)
    return true
  }

  func detach() {
    if var t = self.previous {
      tcsetattr(STDIN_FILENO, TCSANOW, &t)
      self.previous = nil
    }
  }
}

private final class Delegate: NSObject, VZVirtualMachineDelegate {
  let terminal: Terminal

  init(_ terminal: Terminal) {
    self.terminal = terminal
  }

  func guestDidStop(_ vm: VZVirtualMachine) {
    self.terminal.detach()
    exit(EXIT_SUCCESS)
  }

  func virtualMachine(_ vm: VZVirtualMachine, didStopWithError error: Error) {
    self.terminal.detach()
    die("the VM stopped with an error: \(error.localizedDescription)")
  }
}

private final class Signals {
  let terminal: Terminal
  let vm: VZVirtualMachine
  var stopRequested: Bool
  var sources: [DispatchSourceSignal]

  init(_ terminal: Terminal, _ vm: VZVirtualMachine) {
    self.terminal = terminal
    self.vm = vm
    self.stopRequested = false
    self.sources = []
  }

  func register(_ attach: Bool) {
    // SIGINT and SIGHUP handlers are only installed in case they weren't
    // already ignored:
    // - SIGINT is ignored for background jobs, so Ctrl-C does not stop them
    // - SIGHUP is ignored for programs started with `nohup` so that they
    //   outlive their shell as intended
    for sig in [SIGINT, SIGHUP] {
      self.setHandler(sig) { wasIgnored in
        if wasIgnored { return nil } else { return self.stop }
      }
    }

    self.setHandler(SIGTERM) { _ in self.stop }

    // When attached, add an additional SIGPIPE handlers, so that if we run
    // `vm | thing` and `thing` closes the pipe, we request a graceful shutdown
    // of the guest. Note that, unlike our other handlers, we do not force
    // shutdown on multiple SIGPIPE signals as every write will trigger one.
    // That does imply that if the pipe closes and the VM does not shutdown an
    // additional SIGKILL is needed to forcefully stop the VM.
    if attach {
      self.setHandler(SIGPIPE) { _ in
        return { let _ = self.requestStop() }
      }
    }
  }

  private func setHandler(_ sig: Int32, selectHandler: (Bool) -> (() -> Void)?) {
    let previous = signal(sig, SIG_IGN)
    let wasIgnored = unsafeBitCast(previous, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self)

    if let handler = selectHandler(wasIgnored) {
      let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
      source.setEventHandler(handler: handler)
      source.resume()
      self.sources.append(source)
    }
  }

  private func requestStop() -> Bool {
    if !self.stopRequested && self.vm.canRequestStop {
      stopRequested = true
      let ok: Void? = try? vm.requestStop()
      return ok != nil
    } else {
      return false
    }
  }

  private func stop() {
    if !self.requestStop() {
      vm.stop { _ in
        self.terminal.detach()
        exit(EXIT_SUCCESS)
      }
    }
  }
}

private func makeConfiguration(_ options: Options) -> VZVirtualMachineConfiguration {
  let config = VZVirtualMachineConfiguration()

  config.cpuCount = options.cpus
  config.memorySize = options.memory << 20
  config.platform = VZGenericPlatformConfiguration()

  do {
    let disk = try VZDiskImageStorageDeviceAttachment(
      url: options.disk, readOnly: false, cachingMode: .cached, synchronizationMode: .full)
    config.storageDevices = [VZVirtioBlockDeviceConfiguration(attachment: disk)]
  } catch {
    die("failed to attach disk: \(error.localizedDescription)")
  }

  let nvram = options.disk.appendingPathExtension("nvram")
  let bootLoader = VZEFIBootLoader()
  if FileManager.default.fileExists(atPath: nvram.path) {
    bootLoader.variableStore = VZEFIVariableStore(url: nvram)
  } else {
    do {
      bootLoader.variableStore = try VZEFIVariableStore(creatingVariableStoreAt: nvram)
    } catch {
      die("failed to create NVRAM store: \(error.localizedDescription)")
    }
  }
  config.bootLoader = bootLoader

  let attachment: VZNetworkDeviceAttachment?
  switch options.network {
  case .none:
    attachment = nil
  case .nat:
    attachment = VZNATNetworkDeviceAttachment()
  case .socket(let fd):
    attachment = VZFileHandleNetworkDeviceAttachment(
      fileHandle: FileHandle(fileDescriptor: fd, closeOnDealloc: true))
  }
  if let attachment {
    let digest = Array(SHA256.hash(data: Data(options.disk.path.utf8)))
    let text = String(format: "52:54:00:%02x:%02x:%02x", digest[0], digest[1], digest[2])
    let macAddress = VZMACAddress(string: text)!

    let nic = VZVirtioNetworkDeviceConfiguration()
    nic.attachment = attachment
    nic.macAddress = macAddress
    config.networkDevices = [nic]
  }

  if options.attach {
    let console = VZVirtioConsoleDeviceSerialPortConfiguration()
    console.attachment = VZFileHandleSerialPortAttachment(
      fileHandleForReading: FileHandle.standardInput,
      fileHandleForWriting: FileHandle.standardOutput)
    config.serialPorts = [console]
  }

  config.entropyDevices = [VZVirtioEntropyDeviceConfiguration()]

  do {
    try config.validate()
  } catch {
    die("invalid VM configuration: \(error.localizedDescription)")
  }
  return config
}

func main(_ options: Options) {
  let config = makeConfiguration(options)

  let terminal = Terminal()
  let delegate = Delegate(terminal)

  let vm = VZVirtualMachine(configuration: config)
  vm.delegate = delegate

  let signals = Signals(terminal, vm)
  signals.register(options.attach)

  if options.attach && !terminal.attach() {
    die("-a cannot run as a background job")
  }

  vm.start { result in
    if case .failure(let error) = result {
      terminal.detach()
      die("failed to start VM: \(error.localizedDescription)")
    }
  }

  withExtendedLifetime((vm, delegate, signals)) {
    dispatchMain()
  }
}

let options = Options.parse()
main(options)
