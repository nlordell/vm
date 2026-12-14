vm(1)

# NAME

vm - lightweight virtual machine manager

# SYNOPSIS

*vm* [*-a*] [*-c* _cpus_] [*-m* _memory_] [*-n* | *-s* _fd_] _disk_

# DESCRIPTION

*vm* boots a virtual machine from _disk_. _disk_ is a raw disk image or an
Apple Sparse Image Format (ASIF) image.

With *-a* the virtual machine is started with a serial console (_hvc0_). By
default the virtual machine has no network interface, and can be given one
with either *-n* or *-s* _fd_. The virtual machine lives inside the *vm*
process and stops when that process exits.

# OPTIONS

*-a*
	Start the virtual machine with a serial console, and attach the terminal
	to it. Without *-a*, the VM has no console, and *vm* generates no output.
	See *CONSOLE*.

*-c* _cpus_
	Number of virtual CPUs, defaults to 2.

*-m* _memory_
	Memory size, defaults to 2 GiB. Accepts both *G* or *M* (default) suffixes.

*-n*
	Start the virtual machine with a network interface on the host's NAT.
	See *NETWORK*.

*-s* _fd_
	Start the virtual machine with a network interface that exchanges ethernet
	frames over _fd_, a datagram socket inherited from the process that started
	*vm*. See *NETWORK*.


# CONSOLE

With *-a*, the console is standard input and standard output, which Linux
guests see as _/dev/hvc0_. If standard input is a terminal, it is put in raw
mode, so every key, ^C included, goes to the guest. *-a* cannot be used with
a background job.

There is no way to detach from the console. To keep a console that you can
leave and come back to, run *vm -a* in a terminal multiplexer such as
*screen*(1). In this case, *vm* is the foreground job of a terminal of its own,
which stays open while nobody is attached and when the terminal you started it
from closes:

```
screen -dmS debian vm -a debian.raw     # start, detached
screen -r debian                        # attach
```

A Linux guest needs *console=hvc0* on its kernel command line, as the last
*console=* option. Without it, the virtual machine will have no output despite
the attached console. Some guests, such as Debian's cloud images, wait at first
boot for user input for its setup, which causes it to appear to hang without
customizing the image to include the required *console=hvc0* kernel argument.

# BACKGROUND

Without *-a*, *vm* can run in the background like any other command:

```
vm -n debian.raw &
```

Closing the terminal then shuts the VM down cleanly. To keep the VM running
after the terminal closes, start it with *nohup*(1):

```
nohup vm -n debian.raw &
```

# STOPPING

To stop a VM, power it off from inside the guest, or send SIGTERM to the *vm*
process. The first SIGTERM, SIGINT or SIGHUP asks the guest to shut down, like
pressing its power button; a second one forcefully stops the VM at once, which
can cause data loss. With *-a* and when standard output is a pipe and its
reader exits, or with *-s* _fd_ and its socket's peer closes, then the guest is
asked to shut down the same way.

# NETWORK

Without *-n* or *-s*, the VM has no network device with no way to reach the
host, its network or the internet.

With *-n*, the VM is on the host's NAT network. macOS hands out its address by
DHCP and acts as its gateway and DNS server. The host can reach the guest
directly, and other machines on the host's network cannot. The guest can also
reach everything the host can: the internet, every machine on the host's local
network, and other VMs on the NAT network. It can also reach the host itself:
any service on the host that listens on all interfaces, rather than only on
_localhost_, is open to the guest.

With *-s* _fd_, the virtual machine's ethernet frames go to the socket. This
can be used to implement custom networking entirely in userspace (for example,
to route all virtual machine network traffic over a virtual network). The _fd_
must be inherited from a parent process, which typically creates a connected
pair of Unix datagram sockets with *socketpair*(2), keeps one end, and starts
*vm* with the other. *vm* closes the socket when it exits.

The guest's MAC address is derived from the path of _disk_, so it usually gets
the same IP address every boot. Find the address with *ip address* on the
guest's console, or in _/var/db/dhcpd\_leases_ on the host, where each lease
also records the guest's host name. Moving or converting _disk_ gives the VM a
new MAC address, and so usually a new IP address. A converted disk also starts
with a new, empty _.nvram_ file.

# DISK FORMAT

*vm* supports both raw and Apple Sparse Image Format (ASIF) disks. Other
formats, such as qcow2, must be converted to raw first with *qemu-img*(1).

ASIF is a sparse format which can be helpful to save space on the host. To
convert a raw disk to ASIF, then grow it to 40G:

```
killall vm      # make sure the VM is stopped
diskutil image create from --format ASIF debian.raw debian.asif
diskutil image resize -size 40G -image-only debian.asif
```

After growing the disk, boot the VM and grow the root partition and filesystem
into the new space from inside the guest:

```
apt install cloud-guest-utils
growpart /dev/vda 1
resize2fs /dev/vda1
```

Pair with *clonefile*(2) to make space-efficient snapshots of the virtual
machine, for example using *cp*(1) *-c*. This makes APFS clones which is
instant and only writes new data to modified blocks:

```
cp -c debian.asif snapshot.asif
```

# FILES

_disk_._nvram_
	The UEFI variable store, created next to _disk_ on first boot.

_/var/db/dhcpd\_leases_
	DHCP leases for the NAT network on the host.

# EXIT STATUS

*vm* exits 0 when the guest powers off or is stopped, 1 if the VM cannot
start or stops with an error, and 64 on a usage error.

# SEE ALSO

*cp*(1), *nohup*(1), *qemu-img*(1), *screen*(1), *clonefile*(2),
*socketpair*(2), *diskutil*(8)
