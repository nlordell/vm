vm(1)

# NAME

vm - lightweight virtual machine manager

# SYNOPSIS

*vm* [*-a*] [*-c* _cpus_] [*-m* _memory_] [*-n* | *-s* _fd_] [*-p* _port_] _disk_++
*vm* *-h*

# DESCRIPTION

*vm* boots a virtual machine from _disk_. _disk_ is a raw disk image or an
Apple Sparse Image Format (ASIF) image.

With *-a* the virtual machine is started with a serial console (_hvc0_). By
default the virtual machine has no network interface, and can be given one with
either *-n* or *-s* _fd_. Using *-p* _port_ allows reaching the guest's SSH
server over VSock, even without a network. The virtual machine lives inside the
*vm* process and stops when that process exits.

# OPTIONS

*-a*
	Attach a serial console to standard input and standard output. By default
	the VM has no console. See *CONSOLE*.

*-h*
	Print usage information and exit.

*-c* _cpus_
	Number of virtual CPUs, defaults to 2.

*-m* _memory_
	Set the memory size in MiB (*M*, the default unit) or GiB (*G*). The
	default is 2 GiB.

*-n*
	Start the virtual machine with a network interface on the host's NAT. See
	*NETWORK*.

*-p* _port_
	Listen on 127.0.0.1:_port_ and forward each TCP connection to port 22 of
	the guest over virtio-vsock. Works with or without networking. See *SSH*.

*-s* _fd_
	Exchange Ethernet frames over _fd_, an inherited, connected datagram
	socket. The descriptor must be greater than 2. See *NETWORK*.

# CONSOLE

With *-a*, *vm* connects standard input and standard output to the guest's
_/dev/hvc0_. If standard input is a terminal, *vm* must be in its foreground
process group. *vm* puts the terminal in raw mode, so even ^C goes to the
guest. With standard input redirected from a file or pipe, *vm -a* can run in
the background.

There is no way to detach from the console. To keep a console that you can
leave and come back to, run *vm -a* in a terminal multiplexer such as
*screen*(1). In this case, *vm* is the foreground job of a terminal of its own,
which stays open while nobody is attached and when the terminal you started it
from closes:

```
screen -dmS debian vm -a debian.raw     # start, detached
screen -r debian                        # attach
```

To direct Linux boot messages to the serial console, put *console=hvc0* last
among the *console=* options on the kernel command line. A guest waiting for
first-boot input on another console may appear to hang.

*vm* passes guest console output to standard output unchanged. If you display
it on a terminal, the guest can send escape sequences that change terminal
settings or, on some terminals, overwrite the clipboard. Before attaching to an
untrusted guest, disable any terminal features you do not want the guest to
use.

# BACKGROUND

Without *-a*, *vm* can run in the background like any other command:

```
vm -n debian.raw &
pid=$!
```

Closing the terminal may cause *vm* to receive SIGHUP (see *STOPPING*). To keep
the VM running after the terminal closes, use *nohup*(1).

```
nohup vm -n debian.raw &
```

# STOPPING

Shut down the guest from inside the VM or send SIGTERM to *vm*. The first
SIGTERM, SIGINT or SIGHUP that *vm* handles requests a graceful shutdown, like
pressing the guest's power button. The guest may ignore the request. A second
handled signal requests a forced stop, which can cause data loss. If SIGINT or
SIGHUP was ignored when *vm* started, *vm* continues to ignore it.

If you saved the process ID as shown in *BACKGROUND*, run these commands in the
same shell to request shutdown and wait for that VM to exit.

```
kill -TERM "$pid"
wait "$pid"
```

*vm* ignores SIGPIPE. Closing a console pipe, an SSH connection or the peer of
the *-s* socket does not request shutdown.

# NETWORK

Without *-n* or *-s*, the guest has no network interface. The *-p* option uses
a separate virtio-vsock device.

With *-n*, the guest joins the host's NAT network. macOS provides DHCP, DNS and
a gateway. The host can reach the guest directly. The guest can reach other
VMs, the local network, the internet and services on the host, subject to
routing and firewall rules.

With *-s* _fd_, *vm* exchanges Ethernet frames only over the supplied socket.
Typically the parent creates a pair of connected Unix datagram sockets with
*socketpair*(2), keeps one end and passes the other to *vm*. *vm* closes its
end on exit.

*vm* derives the MAC address from the path of _disk_. Changing the path can
change the MAC address and the address assigned by DHCP. To find the guest's IP
address, run *ip address* in the guest. With *-n*, you can also check
_/var/db/dhcpd\_leases_ on the host.

# SSH

With *-p*, *vm* listens on the host's IPv4 loopback address and connects each
client to port 22 in the guest over virtio-vsock. This works with or without a
network interface. *vm* opens no vsock listener for the guest.

The guest must accept SSH connections on vsock port 22. Listening on TCP port
22 alone is insufficient. Note that many modern distributions do this
automatically. Once the guest's SSH service is ready, connect from the host as
in this example.

```
vm -p 2222 disk.asif &
ssh -p 2222 root@127.0.0.1
```

sshd records vsock clients with the host name _UNKNOWN_. Older versions of the
audit library look that name up in DNS on interactive logins, delaying each one
by several seconds when the guest has a network. Adding this line to the
guest's _/etc/hosts_ avoids the delay:

```
127.0.0.1 UNKNOWN
```

# DISK FORMAT

*vm* supports both raw and Apple Sparse Image Format (ASIF) disks. Other
formats, such as qcow2, must be converted to raw first with *qemu-img*(1).

Before converting, resizing or cloning a disk, shut down the guest cleanly and
wait for its *vm* process to exit (see *STOPPING*). Keep the VM stopped
throughout the operation.

For example, to convert a raw disk to ASIF and grow the new image to 40G, run
the following commands on the host. Continue only if each command succeeds.

```
diskutil image create from --format ASIF debian.raw debian.asif
diskutil image resize -size 40G -image-only debian.asif
```

Moving or converting the disk alone leaves its UEFI variable store behind. To
keep the settings, copy the store to the new disk path with _.nvram_ appended
before the first boot.

After growing the disk, boot the VM. If the root filesystem is ext4 on
_/dev/vda1_ and free space follows that partition, a Debian guest can use these
commands as root to extend it into the new space.

```
apt install cloud-guest-utils
growpart /dev/vda 1
resize2fs /dev/vda1
```

With the VM stopped, use *cp*(1) *-c* on the same APFS volume to clone the disk
and its UEFI variable store. Use fresh destination names. The clones initially
share storage with the originals.

```
cp -c debian.asif snapshot.asif
cp -c debian.asif.nvram snapshot.asif.nvram
```

# FILES

_disk_._nvram_
	The UEFI variable store. *vm* creates it next to _disk_ if missing.

_/var/db/dhcpd\_leases_
	DHCP leases for the NAT network on the host.

# EXIT STATUS

*vm* exits 0 when the guest powers off or a forced stop succeeds, 1 if startup
fails or the VM stops with an error, and 64 on a usage error. Exit status 0
alone does not establish that the guest shut down cleanly.

# SEE ALSO

*builtin*(1), *cp*(1), *diskutil*(8), *kill*(1), *nohup*(1), *qemu-img*(1),
*screen*(1), *socketpair*(2), *ssh*(1)
