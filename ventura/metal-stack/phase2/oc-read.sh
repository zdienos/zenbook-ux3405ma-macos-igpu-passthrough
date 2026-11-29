#!/bin/bash
# oc-read.sh -- read-only: mounts the OpenCore disk's EFI partition (the VM attaches OpenCore-ventura.qcow2 with
# snapshot=on, so nothing can reach the image anyway) and prints what a passthrough session depends on.
D=$(diskutil list | awk '/EFI/ && /disk[0-9]+s1/ {print $NF}' | while read -r p; do
      sudo diskutil mount readOnly "$p" >/dev/null 2>&1; m=$(diskutil info "$p" | awk -F': *' '/Mount Point/ {print $2}')
      [ -f "$m/EFI/OC/config.plist" ] && { echo "$p $m"; break; }; sudo diskutil unmount "$p" >/dev/null 2>&1; done)
set -- $D; [ -n "${2:-}" ] || { echo "no OpenCore EFI found"; exit 1; }
C="$2/EFI/OC/config.plist"; echo "OpenCore config: $1 $C"
pb() { /usr/libexec/PlistBuddy -c "$1" "$C" 2>/dev/null; }
echo "boot-args: $(pb 'Print :NVRAM:Add:7C436110-AB2A-4BBB-A880-FE41995C9F82:boot-args')"
echo "csr-active-config: $(pb 'Print :NVRAM:Add:7C436110-AB2A-4BBB-A880-FE41995C9F82:csr-active-config' | xxd -p)"
echo "SecureBootModel: $(pb 'Print :Misc:Security:SecureBootModel')  Vault: $(pb 'Print :Misc:Security:Vault')  ScanPolicy: $(pb 'Print :Misc:Security:ScanPolicy')  Timeout: $(pb 'Print :Misc:Boot:Timeout')"
echo "SMBIOS: $(pb 'Print :PlatformInfo:Generic:SystemProductName')   Resolution: $(pb 'Print :UEFI:Output:Resolution')"
echo "Kernel Add:"; i=0; while pb "Print :Kernel:Add:$i:BundlePath" >/dev/null; do echo "   $(pb "Print :Kernel:Add:$i:BundlePath") enabled=$(pb "Print :Kernel:Add:$i:Enabled") min=$(pb "Print :Kernel:Add:$i:MinKernel") max=$(pb "Print :Kernel:Add:$i:MaxKernel")"; i=$((i+1)); done
echo "Kernel Patch:"; i=0; while pb "Print :Kernel:Patch:$i:Comment" >/dev/null; do echo "   $(pb "Print :Kernel:Patch:$i:Comment") enabled=$(pb "Print :Kernel:Patch:$i:Enabled") min=$(pb "Print :Kernel:Patch:$i:MinKernel")"; i=$((i+1)); done
echo "ACPI Add:"; i=0; while pb "Print :ACPI:Add:$i:Path" >/dev/null; do echo "   $(pb "Print :ACPI:Add:$i:Path") enabled=$(pb "Print :ACPI:Add:$i:Enabled")"; i=$((i+1)); done
echo "Kernel Quirks on: $(pb 'Print :Kernel:Quirks' | awk '/= true/ {print $1}' | tr '\n' ' ')"
echo "Kexts on disk: $(ls "$2/EFI/OC/Kexts" | tr '\n' ' ')"; echo "ACPI on disk: $(ls "$2/EFI/OC/ACPI" | tr '\n' ' ')"
sudo diskutil unmount "$1" >/dev/null 2>&1
echo "running system: boot-args [$(sysctl -n kern.bootargs)]  csr $(nvram csr-active-config 2>/dev/null | awk '{print $2}')"
