# VirtualBox setup

This lab runs on three VirtualBox VMs on a single **Windows** host (VirtualBox
7.2.22), all bridged to the host's wired NIC (*Intel(R) Ethernet Controller I226-V*):

| VM | Role | vCPU | RAM | Disk | Firmware | MAC | IP |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `DEVELOPMENT` | Workstation: Ansible, OpenTofu, kubectl, PXE server | 8 | 4500 MB | 40 GB | BIOS | `08:00:27:29:b0:38` | `192.168.0.4` |
| `NODE01` | k3s control plane | 6 | 8000 MB | 150 GB | EFI | `08:00:27:c0:96:6f` | `192.168.0.5` |
| `NODE02` | k3s worker | 6 | 8000 MB | 150 GB | EFI | `08:00:27:64:b6:f9` | `192.168.0.6` |

The host needs about 21 GB of RAM for the three VMs, plus what Windows itself
uses. That is why a third node was removed.

## How the pieces depend on each other

- **The nodes are installed over the network.** They boot EFI with **Network first**.
  While `make metal` runs, the workstation serves a proxy-DHCP and TFTP server
  (dnsmasq, `dhcp_proxy: true`) that hands out GRUB (`grubx64.efi`), plus an HTTP
  server with the Fedora 44 Server ISO contents and a per-node Kickstart file, and the nodes install Fedora with the static IP, disk and
  interface from `metal/inventories/prod.yml`. The MAC address of each VM must
  match its inventory entry, because that's how the PXE server knows which node is which.
- **Everything is bridged to a wired NIC.** PXE needs DHCP broadcasts between the
  workstation and the nodes, and Cilium/kube-vip announce extra IPs (`.100`,
  `.224`, `.225`) with ARP on the LAN. Bridging to Wi-Fi breaks both, because most
  Wi-Fi drivers rewrite or drop frames from other MAC addresses.
- **Your router stays the DHCP server.** dnsmasq runs in proxy mode, so it only adds
  the boot information. Keep `.4`–`.6`, `.100` and `.224/27` out of the router's DHCP pool.

## Create the node VMs

Run on the Windows host, in PowerShell, from the folder that should hold the VMs.
`VBoxManage` is in `C:\Program Files\Oracle\VirtualBox\`. The values reproduce
`NODE01.vbox`; for node02 change the name, the MAC (`08002764B6F9`) and the disk file.

```powershell
$vbm  = "C:\Program Files\Oracle\VirtualBox\VBoxManage.exe"
$name = "NODE01"
$mac  = "080027C0966F"           # no colons; must match metal/inventories/prod.yml
$nic  = "Intel(R) Ethernet Controller I226-V"   # see: & $vbm list bridgedifs

& $vbm createvm --name $name --ostype Fedora_64 --register
& $vbm modifyvm $name `
    --cpus 6 --memory 8000 `
    --firmware efi `
    --boot1 net --boot2 floppy --boot3 dvd --boot4 disk `
    --nic1 bridged --bridgeadapter1 $nic --nictype1 virtio --macaddress1 $mac `
    --ioapic on --pae off --long-mode on --x2apic on --large-pages on `
    --graphicscontroller vmsvga --vram 16 `
    --mouse usbtablet --rtc-use-utc on `
    --audio-enabled off

# 150 GB dynamically allocated disk on a SATA (AHCI) controller -> /dev/sda
& $vbm createmedium disk --filename "$name\$name.vdi" --size 153600 --format VDI
& $vbm storagectl $name --name SATA --add sata --controller IntelAhci --portcount 1 --hostiocache off --bootable on
& $vbm storageattach $name --storagectl SATA --port 0 --device 0 --type hdd --medium "$name\$name.vdi"

# Optional: an empty DVD drive on IDE, as the existing VMs have
& $vbm storagectl $name --name IDE --add ide --controller PIIX4 --hostiocache on --bootable on
& $vbm storageattach $name --storagectl IDE --port 0 --device 0 --type dvddrive --medium emptydrive
```

Or in the VirtualBox Manager GUI:

| Page | Setting |
| --- | --- |
| General | Type *Linux*, version *Fedora (64-bit)*. The existing VMs say *Ubuntu (64-bit)*, but it's only a label. |
| System → Motherboard | Base memory **8000 MB**; boot order **Network** first, Hard Disk after; chipset PIIX3; I/O APIC on; **Enable EFI** on; hardware clock in UTC; pointing device USB tablet |
| System → Processor | **6** CPUs; PAE/NX off. X2APIC and large pages are on by default. |
| Display | VMSVGA, 16 MB |
| Storage | SATA (AHCI) controller with a **150 GB** dynamically allocated VDI (shows up as `sda`); optionally an empty IDE DVD drive |
| Network → Adapter 1 | Attached to **Bridged Adapter** on the wired NIC; Advanced → adapter type **Paravirtualized Network (virtio-net)**; MAC address as in the inventory |
| Audio, USB | Not needed (the existing VMs have them enabled; they do no harm) |

Notes:

- **Secure Boot is off** in VirtualBox's EFI by default (no keys enrolled, *Setup
  Mode*), which is what the Kickstart install expects. Leave it that way.
- The disk can be on any SATA port: node01 uses port 1, node02 port 0, and both
  appear as `sda`, which is what the inventory says (`disk: sda`).
- The guest's network interface is `enp0s3` with this adapter, also in the inventory.
- `nbd*` and `rbd*` block devices inside the nodes come from Ceph and the kernel,
  not from VirtualBox. Don't attach a second disk unless you also add it to Ceph.

## Create the workstation VM

The workstation is an ordinary desktop VM, from `DEVELOPMENT.vbox`:

```powershell
$name = "DEVELOPMENT"
& $vbm createvm --name $name --ostype Ubuntu_64 --register
& $vbm modifyvm $name `
    --cpus 8 --memory 4500 `
    --firmware bios `
    --nic1 bridged --bridgeadapter1 $nic --nictype1 virtio --macaddress1 08002729B038 `
    --ioapic on --pae off --long-mode on --x2apic on --large-pages on `
    --graphicscontroller vmsvga --vram 128 `
    --mouse usbtablet --rtc-use-utc on `
    --clipboard-mode bidirectional --drag-and-drop bidirectional
& $vbm createmedium disk --filename "$name\$name.vdi" --size 40960 --format VDI
& $vbm storagectl $name --name SATA --add sata --controller IntelAhci --portcount 1 --bootable on
& $vbm storageattach $name --storagectl SATA --port 0 --device 0 --type hdd --medium "$name\$name.vdi"
& $vbm storagectl $name --name IDE --add ide --controller PIIX4 --bootable on
& $vbm storageattach $name --storagectl IDE --port 0 --device 0 --type dvddrive --medium "C:\path\to\linuxmint-22.3-cinnamon-64bit.iso"
```

Then install the OS and tools inside it:

1. Install **Linux Mint 22.3** (Ubuntu 24.04 base) from the ISO and give it the
   static address **`192.168.0.4/24`** (Network settings → IPv4 → Manual, gateway
   and DNS = your router). The PXE server binds to this interface.
2. Install the **Guest Additions** (Devices → Insert Guest Additions CD image) for
   clipboard sharing, drag and drop and screen resizing.
3. Install **Docker** and add your user to the `docker` group. The PXE server is a
   Docker Compose project that needs host networking, which only works on Linux,
   and is the reason the workstation is a Linux VM rather than the Windows host.
4. Install **Nix** with flakes enabled, and optionally direnv; see
   [Development shell](../../concepts/development-shell.md). `nix develop`
   provides Ansible, kubectl, Helm, OpenTofu and the rest.
5. Make sure the workstation's firewall allows the PXE traffic: UDP 67, 68, 69 and
   4011, and TCP 80. Mint's `ufw` is off by default.
6. Clone this repository. `make metal` creates `~/.ssh/id_ed25519` if it's missing,
   and the Kickstart installs its public key for `root` (`sshkey`; the root password is
   locked), so keep that key: it's how Ansible and you reach the nodes.
   The timezone (`Africa/Johannesburg`) and the ISO mirror are set in
   `metal/roles/pxe_server/defaults/main.yml`.

## Installing (or reinstalling) the nodes

1. Create the node VMs as above, with empty disks, but **don't start them yet**.
2. On the workstation: `nix develop`, then `make metal` (or `make -C metal boot`).
   It starts the PXE server, then tries to wake the machines.
3. **Start the node VMs yourself** once the play reaches *Wait for the machines to
   come online*, for example `& $vbm startvm NODE01 --type headless` on the host.
   VirtualBox VMs don't respond to Wake-on-LAN, so the `wake` role's packets do
   nothing here. The play waits up to **10 minutes** (600 s) for SSH on each node.
4. Each VM PXE-boots, Kickstart installs Fedora on `sda`, and the VM reboots into
   the installed system. `make -C metal cluster` then installs k3s and Cilium.
5. **Stop the PXE server when you're done:** `make clean` (`docker compose down`).

!!! danger "Network-first boot can reinstall a node"

    The nodes always try PXE before their disk. That's harmless while the PXE
    server is stopped (the network boot times out after a few seconds and the
    disk boots), but **any node that reboots while the PXE server is running
    gets reinstalled and its disk wiped**, including kured's automatic reboots.
    Always run `make clean` after provisioning.

To reinstall a single node, remove it from the cluster first (see
[Add or remove nodes](../../how-to-guides/add-or-remove-nodes.md)). Then either
attach a fresh empty disk, or keep the disk and start the PXE server before
rebooting the node.

## Day-to-day on the host

- Start the nodes headless after a host reboot: `VBoxManage startvm NODE01 --type headless`,
  then `NODE02`. Follow [Operations → Full shutdown and start-up](../../how-to-guides/operations.md#full-shutdown-and-start-up)
  for the Ceph flags.
- Shut down from inside (Ansible `systemctl poweroff`), not with VirtualBox's
  *Power off*, which is like pulling the plug and can corrupt etcd or Ceph.
  `VBoxManage controlvm NODE01 acpipowerbutton` also shuts down cleanly.
- **Changing RAM or CPUs**: shut the VM down, then `VBoxManage modifyvm NODE02 --memory 10000`,
  and start it again. Kubernetes picks up the new capacity on start.
- **Growing a disk**: `VBoxManage modifymedium disk NODE02.vdi --resize <MB>` while the
  VM is off, then grow the partition and filesystem inside Fedora. Ceph's OSD is on
  the same disk, so plan for it.
- **Snapshots** of a running cluster aren't a backup: restoring one node's snapshot
  rolls back its etcd member and Ceph OSD, and the other node won't agree.
  Use database dumps and volume backups instead.
